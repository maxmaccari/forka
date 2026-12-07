defmodule ForkaWeb.RoomDirectoryLive do
  use ForkaWeb, :live_view

  alias Forka.Games
  alias Forka.Games.RoomListItem
  alias Forka.Games.RoomLobby
  alias Forka.Scope
  alias ForkaWeb.SeatComponents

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
      |> assign(:seat, nil)
      |> assign(:seat_state, :loaded)
      |> assign(:seat_topic_id, nil)

    {:ok, mount_seat(socket)}
  end

  # The static render reads the seat once. The connected mount returns before any call to a
  # room process, so a slow room can never outlast the socket join: the rooms and the seat
  # load from `handle_async/3`.
  defp mount_seat(%{assigns: %{current_scope: nil}} = socket), do: maybe_load_rooms(socket)

  defp mount_seat(socket) do
    if connected?(socket) do
      socket |> start_seat_load() |> maybe_load_rooms()
    else
      assign_current_seat(socket)
    end
  end

  defp maybe_load_rooms(socket) do
    if connected?(socket) do
      :ok = Games.subscribe_to_game_list()
      start_async(socket, :load_rooms, fn -> Games.list_directory_rooms_page() end)
    else
      socket
    end
  end

  defp start_seat_load(socket) do
    scope = socket.assigns.current_scope

    socket
    |> assign(:seat_state, :loading)
    |> start_async(:load_seat, fn -> read_seat(scope) end)
  end

  @impl true
  def handle_async(:load_rooms, {:ok, %{rooms: rooms, has_more?: has_more?}}, socket) do
    finish_load_rooms(socket, rooms, has_more?)
  end

  def handle_async(:load_rooms, {:ok, rooms}, socket) when is_list(rooms) do
    {page_rooms, extra} = Enum.split(rooms, socket.assigns.directory_limit)
    finish_load_rooms(socket, page_rooms, extra != [])
  end

  def handle_async(:load_seat, {:ok, result}, socket) do
    {:noreply, socket |> apply_seat_result(result) |> maybe_subscribe_seat()}
  end

  def handle_async(:refresh_seat, {:ok, {:error, :timeout}}, socket), do: {:noreply, socket}

  def handle_async(:refresh_seat, {:ok, result}, socket) do
    {:noreply, socket |> apply_seat_result(result) |> maybe_subscribe_seat()}
  end

  def handle_async(:refresh_seat, _exit, socket), do: {:noreply, socket}

  def handle_async(:load_seat, {:exit, _reason}, socket),
    do: {:noreply, apply_seat_result(socket, {:error, :timeout})}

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

  defp assign_current_seat(%{assigns: %{current_scope: nil}} = socket),
    do: assign(socket, :seat, nil)

  defp assign_current_seat(socket),
    do: apply_seat_result(socket, read_seat(socket.assigns.current_scope))

  # A silent room is not an empty seat: a seat already on screen stays, and a seat never
  # loaded becomes its own failed state, with a retry.
  defp apply_seat_result(socket, {:ok, seat}),
    do: socket |> assign(:seat, seat) |> assign(:seat_state, :loaded)

  defp apply_seat_result(socket, {:error, :timeout}) do
    socket
    |> put_flash(:error, gettext("The room took too long to respond. Try again."))
    |> assign(:seat_state, failed_state(socket.assigns.seat_state))
  end

  defp apply_seat_result(socket, {:error, _reason}),
    do: socket |> assign(:seat, nil) |> assign(:seat_state, :loaded)

  defp failed_state(:loaded), do: :loaded
  defp failed_state(_unknown), do: :failed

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

  def handle_event(
        "ask_leave_seat",
        _params,
        %{assigns: %{seat: %RoomLobby{status: :lobby}}} = socket
      ),
      do: {:noreply, assign(socket, :confirm_leave_seat?, true)}

  def handle_event("retry_seat", _params, %{assigns: %{seat_state: :failed}} = socket),
    do: {:noreply, start_seat_load(socket)}

  def handle_event("retry_seat", _params, socket), do: {:noreply, socket}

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
