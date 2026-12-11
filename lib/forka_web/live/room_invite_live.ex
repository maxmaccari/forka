defmodule ForkaWeb.RoomInviteLive do
  use ForkaWeb, :live_view

  alias Forka.Games
  alias Forka.Games.RoomInvite
  alias Forka.Games.RoomLobby
  alias Forka.Scope
  alias ForkaWeb.Layouts
  alias ForkaWeb.SeatComponents
  alias ForkaWeb.SeatLoader

  @impl true
  def mount(%{"id" => game_id} = params, _session, socket) do
    socket =
      socket
      |> SeatLoader.init()
      |> assign(:confirm_switch?, false)
      |> assign(:guest_form?, params["guest"] == "1")
      |> assign(:guest_form, to_form(%{"name" => ""}, as: :guest))

    case socket.assigns.current_scope do
      nil -> mount_preview(game_id, socket)
      %Scope{guest: %{}} = scope -> mount_guest(scope, game_id, socket)
      scope -> mount_authenticated(scope, game_id, socket)
    end
  end

  # A guest who still holds a seat goes back to the room; a stale grant is a signed-out visitor.
  defp mount_guest(scope, game_id, socket) do
    if Games.room_participant?(scope, game_id),
      do: {:ok, push_navigate(socket, to: ~p"/rooms/#{game_id}")},
      else: mount_preview(game_id, assign(socket, :current_scope, nil))
  end

  defp mount_authenticated(scope, game_id, socket) do
    case Games.get_room_invite(game_id) do
      {:ok, %RoomInvite{} = invite} ->
        if Games.room_participant?(scope, invite.id) do
          {:ok, push_navigate(socket, to: ~p"/rooms/#{invite.id}")}
        else
          {:ok, socket |> assign_invite_state(invite) |> SeatLoader.mount(&Games.current_seat/1)}
        end

      {:error, :game_archived} ->
        {:ok,
         socket
         |> put_flash(:error, "Esta sala foi arquivada.")
         |> push_navigate(to: ~p"/")}

      {:error, :timeout} ->
        {:ok,
         socket
         |> put_flash(:error, timeout_message())
         |> push_navigate(to: ~p"/")}

      {:error, reason} ->
        {:ok, assign_error_state(socket, nil, reason)}
    end
  end

  defp mount_preview(game_id, socket) do
    case Games.get_room_invite(game_id) do
      {:ok, %RoomInvite{} = invite} ->
        {:ok, assign_invite_state(socket, invite)}

      {:error, :game_archived} ->
        {:ok,
         socket
         |> put_flash(:error, "Esta sala foi arquivada.")
         |> push_navigate(to: ~p"/")}

      {:error, :timeout} ->
        {:ok,
         socket
         |> put_flash(:error, timeout_message())
         |> push_navigate(to: ~p"/")}

      {:error, reason} ->
        {:ok, assign_error_state(socket, nil, reason)}
    end
  end

  defp timeout_message, do: gettext("The room took too long to respond. Try again.")

  defp assign_invite_state(socket, %RoomInvite{availability_state: :open} = invite) do
    socket
    |> assign(:page_title, invite.name)
    |> assign(:invite, invite)
    |> assign(:error_state, nil)
  end

  defp assign_invite_state(socket, %RoomInvite{availability_state: availability} = invite) do
    assign_error_state(socket, invite, availability_to_error(availability))
  end

  defp assign_error_state(socket, invite, reason) do
    socket
    |> assign(:page_title, (invite && invite.name) || "Convite inválido")
    |> assign(:invite, invite)
    |> assign(:error_state, reason)
  end

  defp assign_seat(socket, scope), do: SeatLoader.apply_result(socket, Games.current_seat(scope))

  @impl true
  def handle_async(:load_seat, result, socket) do
    socket = SeatLoader.apply_load(socket, result)

    case socket.assigns.seat do
      %RoomLobby{} = seat -> :ok = Games.subscribe_to_seat(socket.assigns.current_scope, seat)
      nil -> :ok
    end

    {:noreply, socket}
  end

  defp availability_to_error(:full), do: :maximum_players
  defp availability_to_error(:playing), do: :game_already_started
  defp availability_to_error(:ended), do: :game_ended

  @impl true
  def handle_event("retry_seat", _params, socket),
    do: {:noreply, SeatLoader.retry(socket, &Games.current_seat/1)}

  def handle_event(
        "join_room",
        _params,
        %{assigns: %{current_scope: nil, invite: %RoomInvite{id: id}}} = socket
      ) do
    return_to = ~p"/rooms/#{id}/join"
    {:noreply, push_navigate(socket, to: ~p"/players/log_in?return_to=#{return_to}")}
  end

  def handle_event(
        "join_room",
        _params,
        %{assigns: %{current_scope: scope, invite: %RoomInvite{id: game_id}}} = socket
      )
      when not is_nil(scope) do
    case Games.join_room(scope, game_id) do
      {:ok, _status} ->
        {:noreply, push_navigate(socket, to: ~p"/rooms/#{game_id}")}

      {:error, :game_archived} ->
        {:noreply,
         socket
         |> put_flash(:error, "Esta sala foi arquivada.")
         |> push_navigate(to: ~p"/")}

      {:error, {:already_seated, _seat_id}} ->
        {:noreply, assign_seat(socket, scope)}

      {:error, :timeout} ->
        {:noreply, put_flash(socket, :error, timeout_message())}

      {:error, reason} ->
        {:noreply, show_join_error(socket, game_id, reason)}
    end
  end

  def handle_event("join_room", _params, socket) do
    {:noreply, socket}
  end

  def handle_event(
        "ask_switch_seat",
        _params,
        %{assigns: %{current_scope: scope, error_state: nil}} = socket
      )
      when not is_nil(scope) do
    socket = assign_seat(socket, scope)

    case socket.assigns.seat do
      %RoomLobby{status: :lobby} -> {:noreply, assign(socket, :confirm_switch?, true)}
      _other -> {:noreply, assign(socket, :confirm_switch?, false)}
    end
  end

  def handle_event("ask_switch_seat", _params, socket), do: {:noreply, socket}

  def handle_event("cancel_switch_seat", _params, socket),
    do: {:noreply, assign(socket, :confirm_switch?, false)}

  def handle_event(
        "confirm_switch_seat",
        params,
        %{
          assigns: %{
            confirm_switch?: true,
            error_state: nil,
            current_scope: scope,
            seat: %RoomLobby{id: from_id, status: :lobby},
            invite: %RoomInvite{id: to_id}
          }
        } = socket
      ) do
    scope
    |> Games.leave_and_join_room(from_id, to_id, SeatComponents.leave_opts(params))
    |> handle_switch_seat_result(socket, scope, to_id)
  end

  # A confirm outside an open dialog on a lobby seat, or for a room that cannot be joined
  # (forged, or after Cancel), changes nothing.
  def handle_event("confirm_switch_seat", _params, socket),
    do: {:noreply, assign(socket, :confirm_switch?, false)}

  defp handle_switch_seat_result({:ok, _status}, socket, _scope, to_id) do
    {:noreply, push_navigate(socket, to: ~p"/rooms/#{to_id}")}
  end

  defp handle_switch_seat_result(
         {:error, {:confirmation_required, %RoomLobby{} = seat}},
         socket,
         _scope,
         _to_id
       ) do
    {:noreply, assign(socket, :seat, seat)}
  end

  # The leave failed: the error belongs to the room being left, not to this invite. Re-read the
  # seat: a room that ended leaves no seat, so the join button comes back. A timeout leaves the
  # seat as it is: the room that did not answer the leave would not answer a re-read either.
  defp handle_switch_seat_result({:error, {:leave_failed, :timeout}}, socket, _scope, _to_id) do
    {:noreply,
     socket
     |> assign(:confirm_switch?, false)
     |> put_flash(:error, timeout_message())}
  end

  defp handle_switch_seat_result({:error, {:leave_failed, _reason}}, socket, scope, _to_id) do
    {:noreply, socket |> assign(:confirm_switch?, false) |> assign_seat(scope)}
  end

  defp handle_switch_seat_result({:error, {:already_seated, _seat_id}}, socket, scope, _to_id) do
    {:noreply, socket |> assign(:confirm_switch?, false) |> assign_seat(scope)}
  end

  defp handle_switch_seat_result({:error, :timeout}, socket, scope, _to_id) do
    {:noreply,
     socket
     |> assign(:confirm_switch?, false)
     |> assign_seat(scope)
     |> put_flash(:error, timeout_message())}
  end

  # The target cannot be joined: the error belongs to this invite's room.
  defp handle_switch_seat_result({:error, reason}, socket, scope, to_id) do
    {:noreply,
     socket
     |> assign(:confirm_switch?, false)
     |> assign_seat(scope)
     |> show_join_error(to_id, reason)}
  end

  @impl true
  def handle_info(
        {:room_lobby_updated, %{id: id}},
        %{assigns: %{seat: %RoomLobby{id: id}, current_scope: scope}} = socket
      )
      when not is_nil(scope) do
    socket = assign_seat(socket, scope)

    case socket.assigns.seat do
      %RoomLobby{status: :lobby} -> {:noreply, socket}
      _other -> {:noreply, assign(socket, :confirm_switch?, false)}
    end
  end

  def handle_info({:room_lobby_updated, _payload}, socket), do: {:noreply, socket}

  defp show_join_error(socket, game_id, reason) do
    invite =
      case Games.get_room_invite(game_id) do
        {:ok, fresh_invite} -> fresh_invite
        {:error, _} -> nil
      end

    assign_error_state(socket, invite, reason)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="mx-auto max-w-2xl">
      <Layouts.subpage_header
        title={(@invite && @invite.name) || "Convite para sala"}
        back_to={~p"/"}
        back_label="Voltar para as salas"
      />

      <.card id="room-invite-card" padding="lg" bordered>
        <div class="space-y-6">
          <div
            :if={@invite}
            class={["space-y-4", stage?(assigns) && "rounded-lg bg-hero p-4"]}
          >
            <div class="flex flex-wrap items-center justify-between gap-3">
              <.badge tone={ForkaWeb.RoomComponents.room_status_tone(@invite.status)}>
                {ForkaWeb.RoomComponents.room_status_label(@invite.status)}
              </.badge>
              <span
                id="room-invite-occupancy"
                class={[
                  "text-sm font-semibold tabular-nums",
                  if(stage?(assigns), do: "text-hero-muted", else: "text-ink-muted")
                ]}
              >
                {@invite.player_count}/{@invite.max_players} jogadores
              </span>
            </div>

            <dl class="grid grid-cols-1 gap-4 sm:grid-cols-3">
              <div>
                <dt class={["text-xs font-extrabold uppercase tracking-wider", stage_muted(assigns)]}>
                  Idioma
                </dt>
                <dd
                  id="room-invite-language"
                  class={["mt-1 text-base font-semibold [overflow-wrap:anywhere]", stage_ink(assigns)]}
                >
                  {ForkaWeb.RoomComponents.room_language_label(@invite.language)}
                </dd>
              </div>
              <div>
                <dt class={["text-xs font-extrabold uppercase tracking-wider", stage_muted(assigns)]}>
                  Categorias
                </dt>
                <dd
                  id="room-invite-categories"
                  class={["mt-1 text-base font-semibold [overflow-wrap:anywhere]", stage_ink(assigns)]}
                >
                  {ForkaWeb.RoomComponents.room_categories_label(@invite.category_names)}
                </dd>
              </div>
              <div>
                <dt class={["text-xs font-extrabold uppercase tracking-wider", stage_muted(assigns)]}>
                  Anfitrião
                </dt>
                <dd
                  id="room-invite-owner"
                  class={["mt-1 text-base font-semibold [overflow-wrap:anywhere]", stage_ink(assigns)]}
                >
                  {@invite.owner_username}
                </dd>
              </div>
            </dl>
          </div>

          <%= cond do %>
            <% @error_state -> %>
              <div class="space-y-4">
                <div>
                  <h2 class="text-lg font-bold text-ink">{error_heading(@error_state)}</h2>
                  <p class="mt-1 text-sm text-ink-muted">{error_description(@error_state)}</p>
                </div>

                <.seat_notice :if={@seat} seat={@seat} switchable?={false} />
                <.seat_read_state :if={is_nil(@seat) and @seat_state == :failed} state={:failed} />

                <div class="flex flex-wrap items-center gap-3">
                  <.button
                    :if={is_nil(@current_scope) && @invite}
                    id="invite-login-link"
                    navigate={~p"/players/log_in?return_to=#{~p"/rooms/#{@invite.id}/join"}"}
                  >
                    Entrar para jogar
                  </.button>
                  <.button id="invite-directory-link" navigate={~p"/"} variant="secondary">
                    Voltar para as salas
                  </.button>
                </div>
              </div>
            <% @seat -> %>
              <.seat_notice seat={@seat} />
            <% @seat_state != :loaded -> %>
              <div class="flex flex-col gap-4">
                <.seat_read_state state={@seat_state} />
                <div class="flex flex-wrap items-center gap-3">
                  <.button id="invite-directory-link" navigate={~p"/"} variant="secondary">
                    {gettext("Back to rooms")}
                  </.button>
                </div>
              </div>
            <% @current_scope -> %>
              <div class="flex flex-wrap items-center gap-3">
                <.button id="invite-join-button" phx-click="join_room">
                  Entrar na sala
                </.button>
                <.button id="invite-directory-link" navigate={~p"/"} variant="secondary">
                  Voltar para as salas
                </.button>
              </div>
            <% @guest_form? -> %>
              <.guest_name_form form={@guest_form} invite={@invite} flash={@flash} />
            <% true -> %>
              <div class="flex flex-col gap-3">
                <.button id="invite-guest-link" href={~p"/rooms/#{@invite.id}/join/guest"} full>
                  {gettext("Play as a guest")}
                </.button>
                <.button
                  id="invite-login-link"
                  navigate={~p"/players/log_in?return_to=#{~p"/rooms/#{@invite.id}/join"}"}
                  variant="secondary"
                  full
                >
                  Entrar para jogar
                </.button>
                <.button
                  id="invite-register-link"
                  navigate={~p"/players/register?return_to=#{~p"/rooms/#{@invite.id}/join"}"}
                  variant="link"
                  full
                >
                  Criar conta
                </.button>
              </div>
          <% end %>
        </div>
      </.card>
      <.seat_leave_modal
        :if={@seat && @confirm_switch?}
        id="seat-switch-confirm"
        seat={@seat}
        viewer_id={@current_scope.player.id}
        confirm_event="confirm_switch_seat"
        cancel_event="cancel_switch_seat"
        confirm_label={gettext("Leave and join")}
        focus_on_close="#seat-notice-switch"
      />
    </div>
    """
  end

  # The dark room stage of the guest choice and name screens: an open invite seen signed out.
  defp stage?(%{current_scope: nil, error_state: nil, invite: %RoomInvite{}}), do: true
  defp stage?(_assigns), do: false

  defp stage_muted(assigns),
    do: if(stage?(assigns), do: "text-hero-muted", else: "text-ink-subtle")

  defp stage_ink(assigns), do: if(stage?(assigns), do: "text-hero-ink", else: "text-ink")

  attr :form, :any, required: true
  attr :invite, RoomInvite, required: true
  attr :flash, :map, required: true

  defp guest_name_form(assigns) do
    assigns = assign(assigns, :error, Phoenix.Flash.get(assigns.flash, :guest_name_error))

    ~H"""
    <.form
      for={@form}
      id="guest-join-form"
      action={~p"/rooms/#{@invite.id}/join/guest"}
      class="flex flex-col gap-4"
    >
      <h2 class="text-lg font-bold text-ink">{gettext("Play as a guest")}</h2>
      <.input
        id="guest-name"
        name="guest[name]"
        value=""
        label={gettext("What should everyone call you?")}
        hint={
          gettext(
            "Just your name, no account. You can play this match and the next ones in this room."
          )
        }
        errors={List.wrap(@error)}
        autocomplete="nickname"
        autofocus
      />
      <.button id="guest-join-submit" type="submit" full>{gettext("Enter the room")}</.button>
      <p id="guest-account-links" class="text-center text-sm text-ink-muted">
        {gettext("Want to keep your history?")}
        <.link
          id="invite-login-link"
          navigate={~p"/players/log_in?return_to=#{~p"/rooms/#{@invite.id}/join"}"}
          class="font-semibold text-brand-ink underline underline-offset-4"
        >
          {gettext("Sign in")}
        </.link>
        {gettext("or")}
        <.link
          id="invite-register-link"
          navigate={~p"/players/register?return_to=#{~p"/rooms/#{@invite.id}/join"}"}
          class="font-semibold text-brand-ink underline underline-offset-4"
        >
          {gettext("create an account")}
        </.link>
      </p>
    </.form>
    """
  end

  defp error_heading(state) when state in [:maximum_players, :full], do: "Sala cheia"

  defp error_heading(state) when state in [:game_already_started, :playing],
    do: gettext("Already playing")

  defp error_heading(state) when state in [:game_ended, :ended], do: gettext("Match finished")
  defp error_heading(_), do: "Sala não encontrada"

  defp error_description(state) when state in [:maximum_players, :full],
    do: "Esta sala já atingiu o limite de jogadores."

  defp error_description(state) when state in [:game_already_started, :playing],
    do: gettext("This match has already started and is not accepting new players.")

  defp error_description(state) when state in [:game_ended, :ended],
    do: gettext("This match has already finished.")

  defp error_description(_),
    do: "Não encontramos uma sala com este convite."
end
