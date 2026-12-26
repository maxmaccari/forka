defmodule ForkaWeb.RoomDirectoryLive do
  use ForkaWeb, :live_view

  alias Forka.Games
  alias Forka.Games.RoomListItem
  alias Forka.Games.RoomLobby
  alias Forka.Scope
  alias ForkaWeb.RoomDirectoryWindow
  alias ForkaWeb.SeatComponents
  alias ForkaWeb.SeatLoader

  @impl true
  def mount(_params, _session, socket) do
    socket =
      socket
      |> assign(:page_title, "Salas")
      |> assign(:search, nil)
      |> assign(:load, :first)
      |> assign(:load_error, nil)
      |> assign(:more_error?, false)
      |> assign(:more_focused?, false)
      |> assign(:focus_more?, false)
      |> assign(:focus_room_id, nil)
      |> assign(:focus_end?, false)
      |> assign(:window, %RoomDirectoryWindow{limit: Games.directory_limit()})
      |> assign(:pending_events, [])
      |> stream(:rooms, [])
      |> assign(:confirm_leave_seat?, false)
      |> assign(:seat_topic_id, nil)
      |> assign_code_sheet(false)

    if connected?(socket), do: :ok = Games.subscribe_to_game_list()

    {:ok, SeatLoader.mount(socket, &read_seat/1)}
  end

  @impl true
  def handle_params(params, _uri, socket),
    do: {:noreply, show_search(socket, Games.normalize_room_search(params["q"]))}

  defp show_search(%{assigns: %{search: search}} = socket, search), do: socket

  # Runs once after mount too, where `:search` is nil: it starts the first load.
  defp show_search(socket, search) do
    %{load: load, load_error: load_error} = socket.assigns
    socket = assign(socket, :search, search)

    cond do
      not connected?(socket) -> socket
      load == :first or load_error != nil -> start_load(socket, :first)
      true -> start_load(socket, :search)
    end
  end

  # `:load` is the read in flight: `:first` (shows the skeleton), `:search` (the old list stays
  # until the new one is there), `:more` or nil. Cancels any running read before starting its
  # replacement so superseded queries stop executing. Live events wait in `:pending_events`
  # meanwhile, so a page never overwrites a newer event.
  defp start_load(socket, load, focus_more? \\ false) do
    opts = page_opts(load, socket.assigns)

    socket
    |> assign(:load, load)
    |> assign(:load_error, nil)
    |> assign(:more_error?, false)
    |> assign(:more_focused?, if(load == :more, do: socket.assigns.more_focused?, else: false))
    |> assign(:focus_more?, focus_more?)
    |> assign(:focus_room_id, nil)
    |> assign(:focus_end?, false)
    |> cancel_async(:load_rooms)
    |> start_async(:load_rooms, fn -> Games.list_directory_rooms_page(opts) end)
  end

  defp page_opts(:more, %{window: window}), do: [search: window.search, after: window.cursor]
  defp page_opts(_load, %{search: search}), do: [search: search]

  @impl true
  def handle_async(:load_rooms, {:ok, page}, %{assigns: %{load: :more}} = socket) do
    {:noreply,
     merge_rooms(socket, &RoomDirectoryWindow.next_page(socket.assigns.window, page, &1))}
  end

  def handle_async(:load_rooms, {:ok, page}, socket) do
    window = %{socket.assigns.window | search: socket.assigns.search}

    {:noreply,
     socket
     |> assign(:more_focused?, false)
     |> stream(:rooms, [], reset: true)
     |> merge_rooms(&RoomDirectoryWindow.first_page(window, page, &1))}
  end

  def handle_async(:load_seat, result, socket),
    do: {:noreply, socket |> SeatLoader.apply_load(result) |> maybe_subscribe_seat()}

  def handle_async(:refresh_seat, {:ok, {:error, :timeout}}, socket), do: {:noreply, socket}

  def handle_async(:refresh_seat, {:ok, result}, socket) do
    {:noreply, socket |> SeatLoader.apply_result(result) |> maybe_subscribe_seat()}
  end

  def handle_async(:refresh_seat, _exit, socket), do: {:noreply, socket}

  def handle_async(:load_rooms, {:exit, _reason}, %{assigns: %{load: :more}} = socket) do
    {:noreply,
     socket
     |> assign(:focus_more?, false)
     |> merge_rooms(&RoomDirectoryWindow.apply_events(socket.assigns.window, &1))
     |> assign(:more_error?, true)}
  end

  def handle_async(:load_rooms, {:exit, _reason}, socket) do
    {:noreply,
     socket
     |> assign(:load, nil)
     |> assign(:load_error, "Não foi possível carregar as salas agora.")
     |> assign(:more_focused?, false)
     |> assign(:focus_more?, false)
     |> assign(:focus_room_id, nil)
     |> assign(:focus_end?, false)
     |> assign(:pending_events, [])}
  end

  # Ends a read: merges it with the events that waited for it.
  defp merge_rooms(socket, merge) do
    old_ids = MapSet.new(socket.assigns.window.keys, &elem(&1, 1))
    payloads = Enum.reverse(socket.assigns.pending_events)

    search =
      if socket.assigns.load == :more,
        do: socket.assigns.window.search,
        else: socket.assigns.search

    {window, %{insert: inserts}} =
      changes = payloads |> directory_events(search) |> merge.()

    {focus_room_id, focus_end?} =
      more_focus_target(socket.assigns.focus_more?, old_ids, window, inserts)

    socket =
      socket
      |> assign(:load, nil)
      |> assign(:pending_events, [])
      |> assign(:focus_more?, false)
      |> assign(:focus_room_id, focus_room_id)
      |> assign(:focus_end?, focus_end?)
      |> put_window(changes)

    Enum.reduce(payloads, socket, &maybe_refresh_seat(&2, &1))
  end

  defp directory_events(payloads, search) do
    items = Enum.map(payloads, &Games.room_list_item_from_event/1)
    matches = Games.room_directory_matching_names(Enum.map(items, & &1.name), search)
    Enum.map(items, &%{&1 | directory_match?: MapSet.member?(matches, &1.name)})
  end

  defp more_focus_target(false, _old_ids, _window, _inserts), do: {nil, false}

  defp more_focus_target(true, old_ids, window, inserts) do
    first_new_id =
      Enum.find_value(inserts, fn {_pos, room} -> if room.id not in old_ids, do: room.id end)

    {first_new_id, is_nil(first_new_id) and not RoomDirectoryWindow.more?(window)}
  end

  defp put_window(socket, {window, %{delete: deleted_ids, insert: inserts}}) do
    socket =
      socket
      |> assign(:window, window)
      |> update(:more_focused?, &(&1 and RoomDirectoryWindow.more?(window)))

    socket =
      Enum.reduce(deleted_ids, socket, &stream_delete_by_dom_id(&2, :rooms, "rooms-#{&1}"))

    Enum.reduce(inserts, socket, fn {index, room}, acc ->
      stream_insert(acc, :rooms, room, at: index)
    end)
  end

  @impl true
  def handle_info({:game_list_updated, payload}, %{assigns: %{load: load}} = socket)
      when load != nil do
    {:noreply, update(socket, :pending_events, &[payload | &1])}
  end

  def handle_info({:game_list_updated, _payload}, %{assigns: %{load_error: error}} = socket)
      when not is_nil(error) do
    {:noreply, socket}
  end

  def handle_info({:game_list_updated, payload}, socket) do
    events = directory_events([payload], socket.assigns.window.search)
    changes = RoomDirectoryWindow.apply_events(socket.assigns.window, events)

    {:noreply,
     socket
     |> assign(:focus_room_id, nil)
     |> assign(:focus_end?, false)
     |> put_window(changes)
     |> maybe_refresh_seat(payload)}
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

  @impl true
  def handle_event("retry_load", _params, %{assigns: %{load: nil}} = socket),
    do: {:noreply, start_load(socket, :first)}

  def handle_event("retry_load", _params, socket), do: {:noreply, socket}

  def handle_event("search", %{"q" => text}, socket) when is_binary(text) do
    case Games.normalize_room_search(text) do
      search when search == socket.assigns.search -> {:noreply, socket}
      "" -> {:noreply, push_patch(socket, to: ~p"/", replace: true)}
      search -> {:noreply, push_patch(socket, to: ~p"/?#{[q: search]}", replace: true)}
    end
  end

  def handle_event("search", _params, socket), do: {:noreply, socket}

  # Sent by scrolling to the last card. Ignores browser params. One read at a time.
  # Paused while "Carregar mais" has focus so Tabbing to it never steals focus.
  def handle_event("load_more", _params, %{assigns: %{more_focused?: true}} = socket),
    do: {:noreply, socket}

  def handle_event("load_more", _params, socket), do: maybe_load_more(socket, false)

  # Sent by the "Carregar mais" button. Moves focus after the page arrives.
  def handle_event("load_more_button", _params, socket), do: maybe_load_more(socket, true)

  def handle_event("load_more_focus", _params, socket) do
    if socket.assigns.load != :first and is_nil(socket.assigns.load_error) and
         RoomDirectoryWindow.more?(socket.assigns.window),
       do: {:noreply, assign(socket, :more_focused?, true)},
       else: {:noreply, socket}
  end

  def handle_event("load_more_blur", _params, socket),
    do: {:noreply, assign(socket, :more_focused?, false)}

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
            archived = %RoomListItem{id: valid_id, status: :archived}

            {:noreply,
             socket
             |> put_window(RoomDirectoryWindow.apply_events(socket.assigns.window, [archived]))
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

  defp maybe_load_more(%{assigns: %{load: nil, load_error: nil}} = socket, focus_more?) do
    if RoomDirectoryWindow.more?(socket.assigns.window),
      do: {:noreply, start_load(socket, :more, focus_more?)},
      else: {:noreply, socket}
  end

  defp maybe_load_more(socket, _focus_more?), do: {:noreply, socket}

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

  # Signed out: the invite page offers the guest name, or login and registration.
  defp handle_code("join_by_code", raw, %{assigns: %{current_player: nil}} = socket) do
    case Games.find_room_by_code(raw) do
      {:ok, game_id} ->
        {:noreply, push_navigate(socket, to: ~p"/rooms/#{game_id}/join")}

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
    assigns =
      assigns
      |> assign(:rooms_count, RoomDirectoryWindow.count(assigns.window))
      |> assign(:more?, RoomDirectoryWindow.more?(assigns.window))

    ~H"""
    <section class="flex flex-col gap-6 pb-24 sm:pb-0">
      <div class="flex flex-col gap-4 sm:flex-row sm:items-end sm:justify-between">
        <div class="flex flex-col gap-1">
          <h1
            id="rooms-title"
            tabindex="-1"
            class="font-display text-3xl font-bold tracking-tight text-ink sm:text-4xl"
          >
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
                <% @load == :first -> %>
                  Carregando salas...
                <% @load_error != nil -> %>
                  Sem conexão com a lista
                <% true -> %>
                  Ao vivo · {count_label(@rooms_count)}<span class="hidden sm:inline"> · a lista se atualiza sozinha</span>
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

      <.rooms_search search={@search} max_length={Games.room_search_max_length()} />

      <%= cond do %>
        <% @load == :first -> %>
          <.rooms_loading_skeleton />
        <% @load_error != nil -> %>
          <.rooms_error_state message={@load_error} />
        <% true -> %>
          <div :if={@rooms_count == 0 and not @more?} id="rooms-empty">
            <.rooms_empty_state search={@window.search} />
          </div>

          <div
            id="rooms-list"
            phx-update="stream"
            phx-viewport-bottom={@more? && !@more_error? && !@more_focused? && "load_more"}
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
              focus_on_mount?={room.id == @focus_room_id}
            />
          </div>

          <.rooms_list_end
            :if={@rooms_count > 0 or @more?}
            more?={@more?}
            loading?={@load == :more}
            error?={@more_error?}
            focus_end?={@focus_end?}
          />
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
