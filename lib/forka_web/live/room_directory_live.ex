defmodule ForkaWeb.RoomDirectoryLive do
  use ForkaWeb, :live_view

  alias Forka.Games
  alias Forka.Games.RoomListItem
  alias Forka.Games.RoomLobby
  alias Forka.Scope
  alias ForkaWeb.SeatComponents
  alias ForkaWeb.SeatLoader

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Salas")
      |> assign(:directory_limit, Games.directory_limit())
      |> assign(:capped?, false)
      |> assign(:loading?, true)
      |> assign(:load_error, nil)
      |> assign(:rooms_count, 0)
      |> assign(:room_order, [])
      |> assign(:room_ids, MapSet.new())
      |> assign(:pending_events, [])
      |> stream(:rooms, [])
      |> assign(:confirm_leave_seat?, false)
      |> assign(:seat_topic_id, nil)
      |> assign_code_sheet(false)

    {:ok, socket |> SeatLoader.mount(&read_seat/1) |> maybe_load_rooms()}
  end

  defp maybe_load_rooms(socket) do
    if connected?(socket) do
      :ok = Games.subscribe_to_game_list()
      start_async(socket, :load_rooms, fn -> Games.list_directory_rooms_page() end)
    else
      socket
    end
  end

  @impl true
  def handle_async(:load_rooms, {:ok, %{rooms: rooms, has_more?: has_more?}}, socket) do
    finish_load_rooms(socket, rooms, has_more?)
  end

  def handle_async(:load_rooms, {:ok, rooms}, socket) when is_list(rooms) do
    {page_rooms, extra} = Enum.split(rooms, socket.assigns.directory_limit)
    finish_load_rooms(socket, page_rooms, extra != [])
  end

  def handle_async(:load_seat, result, socket),
    do: {:noreply, socket |> SeatLoader.apply_load(result) |> maybe_subscribe_seat()}

  def handle_async(:refresh_seat, {:ok, {:error, :timeout}}, socket), do: {:noreply, socket}

  def handle_async(:refresh_seat, {:ok, result}, socket) do
    {:noreply, socket |> SeatLoader.apply_result(result) |> maybe_subscribe_seat()}
  end

  def handle_async(:refresh_seat, _exit, socket), do: {:noreply, socket}

  def handle_async(:load_rooms, {:exit, _reason}, socket) do
    {:noreply,
     socket
     |> assign(:loading?, false)
     |> assign(:load_error, "Não foi possível carregar as salas agora.")
     |> assign(:pending_events, [])}
  end

  defp finish_load_rooms(socket, rooms, has_more?) do
    room_order = Enum.map(rooms, & &1.id)
    room_ids = MapSet.new(room_order)

    socket =
      socket
      |> assign(:loading?, false)
      |> assign(:load_error, nil)
      |> assign(:capped?, has_more?)
      |> assign(:room_order, room_order)
      |> assign(:room_ids, room_ids)
      |> assign(:rooms_count, MapSet.size(room_ids))
      |> stream(:rooms, rooms, reset: true)

    socket =
      socket.assigns.pending_events
      |> Enum.reverse()
      |> Enum.reduce(socket, &apply_room_event/2)
      |> assign(:pending_events, [])

    {:noreply, socket}
  end

  @impl true
  def handle_info({:game_list_updated, payload}, %{assigns: %{loading?: true}} = socket) do
    {:noreply, update(socket, :pending_events, &[payload | &1])}
  end

  def handle_info({:game_list_updated, _payload}, %{assigns: %{load_error: error}} = socket)
      when not is_nil(error) do
    {:noreply, socket}
  end

  def handle_info({:game_list_updated, payload}, socket) do
    {:noreply, apply_room_event(payload, socket)}
  end

  def handle_info(
        {:room_lobby_updated, %{id: id} = payload},
        %{assigns: %{seat: %RoomLobby{id: id}}} = socket
      ) do
    case Games.room_lobby_from_payload(socket.assigns.current_scope, payload) do
      {:ok, %RoomLobby{participant?: true, status: status} = seat}
      when status in [:lobby, :playing] ->
        {:noreply,
         socket
         |> assign(:seat, seat)
         |> update(:confirm_leave_seat?, &(&1 and status == :lobby))}

      _other ->
        {:noreply, socket |> assign(:seat, nil) |> assign(:confirm_leave_seat?, false)}
    end
  end

  def handle_info({:room_lobby_updated, _payload}, socket), do: {:noreply, socket}

  # An active seat is authoritative; without one, an ended room awaiting its restart is pinned.
  defp read_seat(scope) do
    case Games.current_seat(scope) do
      {:error, :not_seated} -> Games.pending_rematch(scope)
      result -> result
    end
  end

  defp assign_current_seat(socket),
    do: SeatLoader.apply_result(socket, read_seat(socket.assigns.current_scope))

  defp maybe_subscribe_seat(
         %{assigns: %{seat: %RoomLobby{id: id, status: status} = seat, seat_topic_id: topic_id}} =
           socket
       )
       when id != topic_id and status in [:lobby, :playing] do
    :ok = Games.subscribe_to_seat(socket.assigns.current_scope, seat)
    assign(socket, :seat_topic_id, id)
  end

  defp maybe_subscribe_seat(socket), do: socket

  defp apply_room_event(payload, socket) do
    item = Games.room_list_item_from_event(payload)

    %{room_ids: room_ids, room_order: room_order, capped?: capped?, directory_limit: limit} =
      socket.assigns

    socket =
      if RoomListItem.visible_status?(item.status) do
        apply_visible_room_event(socket, item, payload, room_ids, room_order, capped?, limit)
      else
        apply_hidden_room_event(socket, item, room_ids, room_order)
      end

    maybe_refresh_seat(socket, payload)
  end

  # Any update to a pinned ended room (rematch, archive, owner change) re-reads the pin from
  # the source of truth. Without a pin, a rematch from an ended room checks whether the viewer
  # returned with it. Updates for other rooms are ignored.
  defp maybe_refresh_seat(
         %{
           assigns: %{
             current_scope: %Scope{} = scope,
             seat: %RoomLobby{id: game_id, status: status}
           }
         } = socket,
         %{id: game_id}
       )
       when status in [:finished, :game_over],
       do: start_async(socket, :refresh_seat, fn -> read_seat(scope) end)

  defp maybe_refresh_seat(
         %{assigns: %{current_scope: %Scope{} = scope, seat: nil}} = socket,
         %{status: :lobby, previous_status: prev}
       )
       when prev in [:finished, :game_over],
       do: start_async(socket, :refresh_seat, fn -> read_seat(scope) end)

  defp maybe_refresh_seat(socket, _payload), do: socket

  defp apply_visible_room_event(socket, item, payload, room_ids, room_order, capped?, limit) do
    cond do
      MapSet.member?(room_ids, item.id) ->
        stream_insert(socket, :rooms, item)

      Map.get(payload, :action) == :created or not capped? ->
        insert_new_room(socket, item, room_order, capped?, limit)

      true ->
        socket
    end
  end

  defp insert_new_room(socket, item, room_order, capped?, limit) do
    {kept_order, evicted_ids} = Enum.split([item.id | room_order], limit)
    next_ids = MapSet.new(kept_order)

    socket =
      Enum.reduce(evicted_ids, socket, fn evicted_id, acc ->
        stream_delete_by_dom_id(acc, :rooms, "rooms-#{evicted_id}")
      end)

    socket
    |> assign(:room_order, kept_order)
    |> assign(:room_ids, next_ids)
    |> assign(:rooms_count, MapSet.size(next_ids))
    |> assign(:capped?, capped? or evicted_ids != [])
    |> stream_insert(:rooms, item, at: 0)
  end

  defp apply_hidden_room_event(socket, item, room_ids, room_order) do
    if MapSet.member?(room_ids, item.id) do
      next_order = List.delete(room_order, item.id)
      next_ids = MapSet.delete(room_ids, item.id)

      socket
      |> assign(:room_order, next_order)
      |> assign(:room_ids, next_ids)
      |> assign(:rooms_count, MapSet.size(next_ids))
      |> stream_delete_by_dom_id(:rooms, "rooms-#{item.id}")
    else
      socket
    end
  end

  @impl true
  def handle_event("retry_load", _params, socket) do
    {:noreply,
     socket
     |> assign(:loading?, true)
     |> assign(:load_error, nil)
     |> assign(:pending_events, [])
     |> start_async(:load_rooms, fn -> Games.list_directory_rooms_page() end)}
  end

  def handle_event("create_room", _params, %{assigns: %{current_player: nil}} = socket) do
    {:noreply, push_navigate(socket, to: ~p"/players/log_in")}
  end

  def handle_event("create_room", _params, socket) do
    {:noreply, push_navigate(socket, to: ~p"/rooms/new")}
  end

  def handle_event("join_room", %{"id" => game_id}, %{assigns: %{current_player: nil}} = socket)
      when is_binary(game_id) do
    case Ecto.UUID.cast(game_id) do
      {:ok, valid_id} ->
        return_to = ~p"/rooms/#{valid_id}/join"
        {:noreply, push_navigate(socket, to: ~p"/players/log_in?return_to=#{return_to}")}

      :error ->
        {:noreply, push_navigate(socket, to: ~p"/players/log_in")}
    end
  end

  def handle_event("join_room", _params, %{assigns: %{current_player: nil}} = socket) do
    {:noreply, push_navigate(socket, to: ~p"/players/log_in")}
  end

  def handle_event("join_room", %{"id" => game_id}, socket) when is_binary(game_id) do
    case Ecto.UUID.cast(game_id) do
      {:ok, valid_id} ->
        case Games.join_room(socket.assigns.current_scope, valid_id) do
          {:ok, _status} ->
            {:noreply, push_navigate(socket, to: ~p"/rooms/#{valid_id}")}

          {:error, :game_archived} ->
            {:noreply,
             socket
             |> apply_hidden_room_event(
               %RoomListItem{id: valid_id, status: :archived},
               socket.assigns.room_ids,
               socket.assigns.room_order
             )
             |> put_flash(:error, "Esta sala foi arquivada.")}

          {:error, :timeout} ->
            {:noreply,
             put_flash(
               socket,
               :error,
               gettext("The room took too long to respond. Try again.")
             )}

          {:error, _reason} ->
            {:noreply, push_navigate(socket, to: ~p"/rooms/#{valid_id}/join")}
        end

      :error ->
        {:noreply, put_flash(socket, :error, "Sala não encontrada.")}
    end
  end

  def handle_event("join_room", _params, socket) do
    {:noreply, put_flash(socket, :error, "Sala não encontrada.")}
  end

  def handle_event("open_code_sheet", _params, socket),
    do: {:noreply, assign_code_sheet(socket, true)}

  def handle_event("close_code_sheet", _params, socket),
    do: {:noreply, assign_code_sheet(socket, false)}

  # The one boundary for the typed code: an over-limit value is never kept in the form.
  def handle_event(event, %{"room_code" => %{"code" => raw}}, socket)
      when event in ["change_code", "join_by_code"] and is_binary(raw) do
    if byte_size(raw) > Games.room_code_max_input_bytes(),
      do: {:noreply, assign_code_input(socket, "", code_error(:invalid_code))},
      else: handle_code(event, raw, socket)
  end

  def handle_event("change_code", _params, socket),
    do: {:noreply, assign_code_input(socket, "", nil)}

  def handle_event("join_by_code", _params, socket),
    do: {:noreply, assign_code_input(socket, "", code_error(:invalid_code))}

  def handle_event(
        "ask_leave_seat",
        _params,
        %{assigns: %{seat: %RoomLobby{status: :lobby}}} = socket
      ),
      do: {:noreply, assign(socket, :confirm_leave_seat?, true)}

  def handle_event("retry_seat", _params, socket),
    do: {:noreply, SeatLoader.retry(socket, &read_seat/1)}

  def handle_event("ask_leave_seat", _params, socket), do: {:noreply, socket}

  def handle_event("cancel_leave_seat", _params, socket),
    do: {:noreply, assign(socket, :confirm_leave_seat?, false)}

  def handle_event(
        "confirm_leave_seat",
        params,
        %{
          assigns: %{
            seat: %RoomLobby{id: seat_id, status: :lobby},
            confirm_leave_seat?: true
          }
        } = socket
      ) do
    case Games.leave_game(
           socket.assigns.current_scope,
           seat_id,
           SeatComponents.leave_opts(params)
         ) do
      :ok ->
        {:noreply,
         socket
         |> assign(:seat, nil)
         |> assign(:confirm_leave_seat?, false)
         |> put_flash(:info, gettext("You left the room."))}

      {:error, {:confirmation_required, %RoomLobby{} = seat}} ->
        {:noreply, assign(socket, :seat, seat)}

      {:error, :timeout} ->
        {:noreply,
         socket
         |> assign(:confirm_leave_seat?, false)
         |> put_flash(
           :error,
           gettext("The room took too long to respond. Try again.")
         )}

      {:error, _reason} ->
        {:noreply, socket |> assign_current_seat() |> assign(:confirm_leave_seat?, false)}
    end
  end

  def handle_event("confirm_leave_seat", _params, socket),
    do: {:noreply, assign(socket, :confirm_leave_seat?, false)}

  defp assign_code_sheet(socket, open?) do
    socket
    |> assign(:code_sheet_open?, open?)
    |> assign_code_input("", nil)
  end

  # The field keeps what was typed; the tiles show it as it is read. `error` is an
  # `errors`-domain msgid, translated by the core input.
  defp assign_code_input(socket, raw, error) do
    chars = raw |> Games.clean_room_code() |> String.graphemes()
    code_length = Games.room_code_length()

    errors =
      case error || too_long_error(length(chars), code_length) do
        nil -> []
        msgid -> [code: {msgid, []}]
      end

    socket
    |> assign(:code_form, to_form(%{"code" => raw}, as: :room_code, errors: errors))
    |> assign(:code_chars, Enum.take(chars, code_length))
    |> assign(:code_complete?, length(chars) == code_length)
  end

  defp too_long_error(typed, code_length) when typed > code_length,
    do: dgettext_noop("errors", "The code has only 6 letters or numbers.")

  defp too_long_error(_typed, _code_length), do: nil

  defp handle_code("change_code", raw, socket),
    do: {:noreply, assign_code_input(socket, raw, nil)}

  # Signed out: log in and come back to the invite page, as the room cards do.
  defp handle_code("join_by_code", raw, %{assigns: %{current_player: nil}} = socket) do
    case Games.find_room_by_code(raw) do
      {:ok, game_id} ->
        return_to = ~p"/rooms/#{game_id}/join"
        {:noreply, push_navigate(socket, to: ~p"/players/log_in?return_to=#{return_to}")}

      {:error, reason} ->
        {:noreply, assign_code_input(socket, raw, code_error(reason))}
    end
  end

  # Seated elsewhere: the invite page offers "Sair e entrar". Any other refusal stays in
  # the sheet, as the code field's error.
  defp handle_code("join_by_code", raw, socket) do
    case Games.join_room_by_code(socket.assigns.current_scope, raw) do
      {:ok, game_id} ->
        {:noreply, push_navigate(socket, to: ~p"/rooms/#{game_id}")}

      {:error, {:seated_elsewhere, game_id}} ->
        {:noreply, push_navigate(socket, to: ~p"/rooms/#{game_id}/join")}

      {:error, reason} ->
        {:noreply, assign_code_input(socket, raw, code_error(reason))}
    end
  end

  # `errors`-domain msgids; the core input translates them.
  defp code_error(:invalid_code),
    do: dgettext_noop("errors", "The code has 6 letters or numbers.")

  defp code_error(:maximum_players), do: dgettext_noop("errors", "This room is full.")

  defp code_error(:game_already_started),
    do: dgettext_noop("errors", "This room's match has already started.")

  defp code_error(:game_ended),
    do: dgettext_noop("errors", "This room's match has already finished.")

  defp code_error(:game_archived), do: dgettext_noop("errors", "This room was closed.")

  defp code_error(reason) when reason in [:timeout, :game_server_unavailable],
    do: dgettext_noop("errors", "The room took too long to respond. Try again.")

  defp code_error(_reason),
    do: dgettext_noop("errors", "No room has this code. Check it with whoever created the room.")

  @impl true
  def render(assigns) do
    ~H"""
    <section class="flex flex-col gap-6 pb-24 sm:pb-0">
      <div class="flex flex-col gap-4 sm:flex-row sm:items-end sm:justify-between">
        <div class="flex flex-col gap-1">
          <h1 class="font-display text-3xl font-bold tracking-tight text-ink sm:text-4xl">
            Salas
          </h1>
          <p
            id="rooms-live-status"
            aria-live="polite"
            class="flex items-center gap-2 text-sm font-semibold text-ink-subtle"
          >
            <span
              aria-hidden="true"
              class={[
                "size-2 shrink-0 rounded-full",
                if(@load_error != nil, do: "bg-danger-ink", else: "bg-success-ink")
              ]}
            />
            <span>
              <%= cond do %>
                <% @loading? -> %>
                  Carregando salas...
                <% @load_error != nil -> %>
                  Sem conexão com a lista
                <% true -> %>
                  Ao vivo · {count_label(@rooms_count)}<span :if={@capped?}> · mostrando as {@directory_limit} mais recentes</span><span class="hidden sm:inline"> · a lista se atualiza sozinha</span>
              <% end %>
            </span>
          </p>
        </div>

        <div class="flex flex-wrap items-center gap-3">
          <.button
            id="join-by-code-button"
            type="button"
            variant="secondary"
            phx-click="open_code_sheet"
          >
            <.icon name="hero-hashtag-mini" class="size-5" /> {gettext("Join with a code")}
          </.button>
          <div class="hidden sm:block">
            <%= if @current_player do %>
              <.button id="create-room-desktop" phx-click="create_room">
                <.icon name="hero-plus-mini" class="size-5" /> Criar sala
              </.button>
            <% else %>
              <.button id="create-room-desktop" navigate={~p"/players/log_in"}>
                <.icon name="hero-plus-mini" class="size-5" /> Criar sala
              </.button>
            <% end %>
          </div>
        </div>
      </div>

      <.seat_card :if={@seat} seat={@seat} />
      <.seat_read_state :if={is_nil(@seat) and @seat_state != :loaded} state={@seat_state} />
      <.seat_leave_modal
        :if={@seat && @confirm_leave_seat?}
        id="seat-leave-confirm"
        seat={@seat}
        viewer_id={@current_scope.player.id}
        confirm_event="confirm_leave_seat"
        cancel_event="cancel_leave_seat"
        confirm_label={gettext("Leave the room")}
        focus_on_close="#seat-card-leave"
      />

      <.bottom_sheet
        :if={@code_sheet_open?}
        id="join-code-sheet"
        show
        variant="confirm"
        tone="light"
        aria_labelledby="join-code-heading"
        aria_describedby="join-code-description"
        focus_on_open="#join-code-input"
        focus_on_close="#join-by-code-button"
        on_cancel={JS.push("close_code_sheet")}
      >
        <div class="flex flex-col gap-4">
          <h2 id="join-code-heading" class="font-display text-2xl font-bold leading-tight text-ink">
            {gettext("Join with a code")}
          </h2>
          <p id="join-code-description" class="text-base text-ink-muted">
            {gettext("Ask whoever created the room for the code. It shows in the waiting room.")}
          </p>
          <.form
            for={@code_form}
            id="join-code-form"
            phx-change="change_code"
            phx-submit="join_by_code"
          >
            <.input
              field={@code_form[:code]}
              id="join-code-input"
              type="text"
              label={gettext("Room code")}
              hint={gettext("6 letters or numbers. Upper or lower case, either works.")}
              tiles={@code_chars}
              autocomplete="off"
              autocapitalize="characters"
              spellcheck="false"
              inputmode="text"
              enterkeyhint="go"
            />
          </.form>
        </div>
        <:actions>
          <.button
            id="join-code-submit"
            type="submit"
            form="join-code-form"
            size="lg"
            full
            disabled={not @code_complete?}
            phx-disable-with={gettext("Joining...")}
          >
            {gettext("Join the room")}
          </.button>
          <.button
            id="join-code-cancel"
            type="button"
            variant="secondary"
            size="lg"
            full
            phx-click="close_code_sheet"
          >
            {gettext("Cancel")}
          </.button>
        </:actions>
      </.bottom_sheet>

      <%= cond do %>
        <% @loading? -> %>
          <.rooms_loading_skeleton />
        <% @load_error != nil -> %>
          <.rooms_error_state message={@load_error} />
        <% true -> %>
          <div :if={@rooms_count == 0} id="rooms-empty">
            <.rooms_empty_state />
          </div>

          <div
            id="rooms-list"
            phx-update="stream"
            class={[
              "grid grid-cols-1 gap-4 md:grid-cols-2 lg:grid-cols-3 lg:gap-6",
              @rooms_count == 0 && "hidden"
            ]}
          >
            <.room_card
              :for={{dom_id, room} <- @streams.rooms}
              id={dom_id}
              room={room}
              current_player={@current_player}
            />
          </div>
      <% end %>

      <div class="fixed inset-x-0 bottom-0 z-20 border-t border-line bg-canvas px-4 py-3 sm:hidden">
        <%= if @current_player do %>
          <.button id="create-room-mobile" phx-click="create_room" full>
            <.icon name="hero-plus-mini" class="size-5" /> Criar sala
          </.button>
        <% else %>
          <.button id="create-room-mobile" navigate={~p"/players/log_in"} full>
            <.icon name="hero-plus-mini" class="size-5" /> Criar sala
          </.button>
        <% end %>
      </div>
    </section>
    """
  end

  defp count_label(0), do: "nenhuma sala"
  defp count_label(1), do: "1 sala"
  defp count_label(count), do: "#{count} salas"
end
