defmodule ForkaWeb.SeatComponents do
  @moduledoc """
  Components for the room a player is seated in: the "Sua sala" card on the room list, the
  notice on another room's invite page, and the leave confirmation dialog.

  Maps `Forka.Games.RoomLobby` to Forka UI primitives and semantic tokens.
  """
  use Phoenix.Component
  use Gettext, backend: ForkaWeb.Gettext
  use ForkaWeb, :verified_routes

  import ForkaWeb.CoreComponents

  alias Forka.Games.RoomLobby
  alias ForkaWeb.RoomComponents
  alias Phoenix.LiveView.JS

  @doc "Renders the pinned card for the room the viewer is seated in, or waits on in results."
  attr :seat, RoomLobby, required: true

  def seat_card(assigns) do
    ~H"""
    <section id="seat-card" aria-labelledby="seat-card-heading" class="flex min-w-0 flex-col gap-2">
      <p
        id="seat-card-heading"
        class="text-xs font-extrabold uppercase tracking-wider text-ink-subtle"
      >
        {gettext("Your room")}
      </p>
      <.card id="seat-card-room" padding="responsive" layout="inline_header" bordered>
        <:title>{@seat.name}</:title>
        <:badge>
          <.badge tone={RoomComponents.room_status_tone(@seat.status)}>
            {RoomComponents.room_status_label(@seat.status)}
          </.badge>
        </:badge>
        <p id="seat-card-occupancy" class="text-sm text-ink-subtle tabular-nums">
          {gettext("%{count}/%{max} players", count: @seat.player_count, max: @seat.max_players)}
        </p>
        <p
          :if={@seat.status in [:finished, :game_over]}
          id="seat-card-waiting"
          role="status"
          class="text-sm font-extrabold text-ink-muted wrap-anywhere"
        >
          {seat_waiting_label(@seat.owner_username)}
        </p>
        <:actions :if={@seat.status not in [:finished, :game_over]}>
          <%= if @seat.status == :playing do %>
            <.button id="seat-card-return" navigate={~p"/rooms/#{@seat.id}/match"}>
              {gettext("Back to the match")}
            </.button>
          <% else %>
            <.button
              id="seat-card-leave"
              type="button"
              variant="danger-link"
              phx-click="ask_leave_seat"
            >
              {gettext("Leave the room")}
            </.button>
            <.button id="seat-card-return" navigate={~p"/rooms/#{@seat.id}"}>
              {gettext("Back to the room")}
            </.button>
          <% end %>
        </:actions>
      </.card>
    </section>
    """
  end

  defp seat_waiting_label(name) when is_binary(name) and name != "",
    do: gettext("Waiting for %{name} to restart the room", name: name)

  defp seat_waiting_label(_name), do: gettext("Waiting for the host to restart the room")

  @doc """
  Renders the seat while it is not known: a skeleton while the read runs, and a retry when the
  room did not answer. Never shown for a seat that has loaded.
  """
  attr :state, :atom, required: true, values: [:loading, :failed]

  def seat_read_state(%{state: :loading} = assigns) do
    ~H"""
    <div
      id="seat-loading"
      role="status"
      aria-busy="true"
      class="flex min-w-0 flex-col gap-2 rounded-lg bg-sunken p-4 motion-safe:animate-pulse"
    >
      <div class="h-5 w-48 rounded-sm bg-line" />
      <div class="h-4 w-32 rounded-sm bg-line" />
      <span class="sr-only">{gettext("Checking your room…")}</span>
    </div>
    """
  end

  def seat_read_state(%{state: :failed} = assigns) do
    ~H"""
    <div id="seat-read-failed">
      <.alert tone="warning" role="alert" title={gettext("Your room did not answer")}>
        {gettext("We could not check whether you are in a room. Try again.")}
        <:actions>
          <.button id="seat-retry" type="button" variant="secondary" size="sm" phx-click="retry_seat">
            {gettext("Try again")}
          </.button>
        </:actions>
      </.alert>
    </div>
    """
  end

  @doc """
  Tells a seated player, on another room's invite page, which room holds their seat.
  `switchable?` is false when that other room cannot be joined: only the way back is offered.
  """
  attr :seat, RoomLobby, required: true
  attr :switchable?, :boolean, default: true
  attr :hint, :string, default: nil, doc: "replaces the invite page's hint"

  def seat_notice(assigns) do
    ~H"""
    <div
      id="seat-notice"
      role="status"
      class="flex min-w-0 flex-col gap-4 rounded-lg bg-sunken p-4 ring-2 ring-inset ring-line"
    >
      <div class="min-w-0">
        <h2 class="text-lg font-bold text-ink">
          {gettext("You are already in the room")}
          <span class="wrap-anywhere">{@seat.name}</span>
        </h2>
        <p :if={@hint} class="mt-1 text-sm text-ink-muted">{@hint}</p>
        <p
          :if={is_nil(@hint) and (@switchable? or @seat.status == :playing)}
          class="mt-1 text-sm text-ink-muted"
        >
          {seat_notice_hint(@seat.status)}
        </p>
      </div>
      <div class="flex flex-wrap items-center gap-3">
        <%= if @seat.status == :playing do %>
          <.button id="seat-notice-return" navigate={~p"/rooms/#{@seat.id}/match"}>
            {gettext("Back to the match")}
          </.button>
        <% else %>
          <.button id="seat-notice-return" navigate={~p"/rooms/#{@seat.id}"}>
            {gettext("Back to the room")}
          </.button>
          <.button
            :if={@switchable?}
            id="seat-notice-switch"
            type="button"
            variant="danger-link"
            phx-click="ask_switch_seat"
          >
            {gettext("Leave and join")}
          </.button>
        <% end %>
      </div>
    </div>
    """
  end

  defp seat_notice_hint(:playing),
    do: gettext("You're already playing a match. You can join another room when it ends.")

  defp seat_notice_hint(_status), do: gettext("To join this room, leave yours first.")

  @doc """
  Renders the confirmation dialog for leaving the seated room. Cancel comes first so it
  takes focus, and the solid `danger` button appears only here.
  """
  attr :id, :string, required: true
  attr :seat, RoomLobby, required: true
  attr :viewer_id, :string, required: true
  attr :confirm_event, :string, required: true
  attr :cancel_event, :string, required: true
  attr :confirm_label, :string, required: true
  attr :focus_on_close, :string, default: nil

  def seat_leave_modal(assigns) do
    assigns = assign(assigns, :next_owner, RoomLobby.next_owner(assigns.seat, assigns.viewer_id))

    ~H"""
    <.modal
      id={@id}
      show
      role="alertdialog"
      focus_on_close={@focus_on_close}
      on_cancel={JS.push(@cancel_event)}
    >
      <:title>{gettext("Leave the room?")}</:title>
      <:description>
        {gettext("You will leave")} <strong class="wrap-anywhere text-ink">{@seat.name}</strong>.
        <span :if={@next_owner} id={"#{@id}-handoff"} class="mt-1 block">
          {gettext("Ownership passes to")} <strong class="wrap-anywhere text-ink">{@next_owner.username}</strong>.
        </span>
        <span
          :if={@seat.is_owner? and is_nil(@next_owner)}
          id={"#{@id}-archive"}
          class="mt-1 block"
        >
          {gettext("You are the last person in the room. When you leave, it will be archived.")}
        </span>
      </:description>
      <p
        :if={not (@seat.is_owner? and is_nil(@next_owner))}
        id={"#{@id}-return-hint"}
        class="text-sm text-ink-muted"
      >
        {gettext("You can come back through the invite link.")}
      </p>
      <:actions>
        <.button id={"#{@id}-cancel"} type="button" variant="secondary" phx-click={@cancel_event}>
          {gettext("Cancel")}
        </.button>
        <.button
          id={"#{@id}-confirm"}
          type="button"
          variant="danger"
          phx-click={@confirm_event}
          phx-value-consequence={consequence(@seat, @next_owner)}
          phx-value-target_id={@next_owner && @next_owner.id}
          phx-disable-with={gettext("Leaving...")}
        >
          {@confirm_label}
        </.button>
      </:actions>
    </.modal>
    """
  end

  defp consequence(%RoomLobby{is_owner?: true}, nil), do: "archive"
  defp consequence(%RoomLobby{is_owner?: true}, _next_owner), do: "handoff"
  defp consequence(_seat, _next_owner), do: "member"

  @doc "Turns the confirm button's `phx-value-*` params into `Forka.Games.leave_game/3` options."
  @spec leave_opts(map()) :: keyword()
  def leave_opts(%{"consequence" => "archive"}), do: [confirm: :archive]

  def leave_opts(%{"consequence" => "handoff", "target_id" => target_id})
      when is_binary(target_id) do
    case Ecto.UUID.cast(target_id) do
      {:ok, valid_id} -> [confirm: {:handoff, valid_id}]
      :error -> [confirm: false]
    end
  end

  def leave_opts(_params), do: [confirm: false]
end
