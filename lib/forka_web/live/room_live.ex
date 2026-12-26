defmodule ForkaWeb.RoomLive do
  use ForkaWeb, :live_view

  alias Forka.Games
  alias Forka.Games.RoomLobby
  alias Forka.Scope

  @impl true
  def mount(%{"id" => game_id}, _session, socket) do
    scope = socket.assigns.current_scope

    case Games.get_room_lobby(scope, game_id) do
      {:ok, %RoomLobby{participant?: false}} ->
        {:ok, push_navigate(socket, to: ~p"/rooms/#{game_id}/join")}

      {:ok, %RoomLobby{status: status} = lobby}
      when status in [:playing, :finished, :game_over] ->
        {:ok, navigate_to_match(socket, lobby)}

      {:ok, %RoomLobby{} = lobby} ->
        mount_lobby_participant(socket, scope, game_id, lobby)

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

      {:error, _reason} ->
        {:ok,
         socket
         |> put_flash(:error, "Sala não encontrada.")
         |> push_navigate(to: ~p"/")}
    end
  end

  defp mount_lobby_participant(socket, scope, game_id, initial_lobby) do
    if connected?(socket) do
      with :ok <- Games.subscribe_to_room_lobby(scope, game_id),
           {:ok, fresh_lobby} <- Games.get_room_lobby(scope, game_id) do
        route_or_assign_lobby(socket, fresh_lobby)
      else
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

        {:error, _reason} ->
          {:ok,
           socket
           |> put_flash(:error, "Sala não encontrada.")
           |> push_navigate(to: ~p"/")}
      end
    else
      route_or_assign_lobby(socket, initial_lobby)
    end
  end

  defp route_or_assign_lobby(socket, %RoomLobby{participant?: false, id: id}) do
    {:ok, push_navigate(socket, to: ~p"/rooms/#{id}/join")}
  end

  defp route_or_assign_lobby(socket, %RoomLobby{status: status} = lobby)
       when status in [:playing, :finished, :game_over] do
    {:ok, navigate_to_match(socket, lobby)}
  end

  defp route_or_assign_lobby(socket, %RoomLobby{} = lobby) do
    {:ok,
     socket
     |> assign(:page_title, lobby.name)
     |> assign(:lobby, lobby)
     |> assign(:invite_url, url(~p"/rooms/#{lobby.id}/join"))
     |> assign(:lobby_notice, nil)
     |> assign(:confirm_leave?, false)
     |> assign(:transfer_target, nil)}
  end

  @impl true
  def handle_event("start_match", _params, socket), do: perform_start_match(socket)

  def handle_event("leave_room", _params, socket),
    do: leave_room(socket, confirm: false)

  def handle_event("confirm_leave_room", params, socket),
    do: leave_room(socket, confirm: parse_confirmed_consequence(params))

  def handle_event("cancel_leave_room", _params, socket),
    do: {:noreply, assign(socket, :confirm_leave?, false)}

  def handle_event("open_transfer_sheet", %{"player_id" => target_id}, socket)
      when is_binary(target_id) do
    open_transfer_sheet(socket, target_id)
  end

  def handle_event("open_transfer_sheet", _params, socket), do: {:noreply, socket}

  def handle_event("cancel_transfer_ownership", _params, socket),
    do: {:noreply, assign(socket, :transfer_target, nil)}

  def handle_event("confirm_transfer_ownership", %{"player_id" => target_id}, socket)
      when is_binary(target_id) do
    perform_transfer_ownership(socket, target_id)
  end

  def handle_event("confirm_transfer_ownership", _params, socket),
    do: {:noreply, assign(socket, :transfer_target, nil)}

  defp open_transfer_sheet(socket, target_id) do
    lobby = socket.assigns.lobby

    cond do
      not lobby.can_transfer_ownership? or target_id == lobby.owner_id ->
        {:noreply, socket}

      target = find_transfer_target(lobby, target_id) ->
        {:noreply,
         socket
         |> assign(:confirm_leave?, false)
         |> assign(:transfer_target, target)}

      true ->
        {:noreply,
         socket
         |> assign(:transfer_target, nil)
         |> assign(:lobby_notice, "Esse jogador não está mais na sala.")}
    end
  end

  # A guest is never offered as a target; a stale request for one reads as a player who left.
  defp ineligible_as_missing({:error, :ineligible_owner}), do: {:error, :player_not_found}
  defp ineligible_as_missing(result), do: result

  defp perform_transfer_ownership(socket, target_id) do
    game_id = socket.assigns.lobby.id
    target_username = lookup_target_username(socket.assigns, target_id)

    case socket.assigns.current_scope
         |> Games.transfer_ownership(game_id, target_id, lobby_only: true)
         |> ineligible_as_missing() do
      :ok ->
        {:noreply, assign(socket, :transfer_target, nil)}

      {:error, :player_not_found} ->
        {:noreply,
         socket
         |> assign(:transfer_target, nil)
         |> assign(:lobby_notice, player_not_found_notice(target_username))}

      {:error, :already_owner} ->
        {:noreply,
         socket
         |> assign(:transfer_target, nil)
         |> assign(:lobby_notice, "Você já comanda esta sala.")}

      {:error, :unauthorized} ->
        {:noreply,
         socket
         |> assign(:transfer_target, nil)
         |> assign(:lobby_notice, "Apenas quem comanda a sala pode passar a posse.")}

      {:error, :game_not_in_lobby} ->
        {:noreply,
         socket
         |> assign(:transfer_target, nil)
         |> put_flash(:info, "A partida já começou.")
         |> push_navigate(to: ~p"/rooms/#{game_id}/match")}

      {:error, :game_archived} ->
        {:noreply,
         socket
         |> assign(:transfer_target, nil)
         |> put_flash(:error, "Esta sala foi arquivada.")
         |> push_navigate(to: ~p"/")}

      {:error, :timeout} ->
        {:noreply,
         socket
         |> assign(:transfer_target, nil)
         |> put_flash(:error, timeout_message())}

      {:error, _reason} ->
        {:noreply,
         socket
         |> assign(:transfer_target, nil)
         |> put_flash(:error, "Sala não encontrada.")
         |> push_navigate(to: ~p"/")}
    end
  end

  defp player_not_found_notice(username) when is_binary(username) and username != "",
    do: "#{username} saiu da sala."

  defp player_not_found_notice(_username), do: "Esse jogador não está mais na sala."

  defp parse_confirmed_consequence(%{"consequence" => "archive"}), do: :archive

  defp parse_confirmed_consequence(%{"consequence" => "handoff", "target_id" => target_id})
       when is_binary(target_id) do
    case Ecto.UUID.cast(target_id) do
      {:ok, valid_id} -> {:handoff, valid_id}
      :error -> false
    end
  end

  defp parse_confirmed_consequence(_params), do: false

  defp leave_room(socket, opts) do
    game_id = socket.assigns.lobby.id

    case Games.leave_game(socket.assigns.current_scope, game_id, opts) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:info, "Você saiu da sala.")
         |> push_navigate(to: ~p"/")}

      {:error, {:confirmation_required, %RoomLobby{} = current_lobby}} ->
        {:noreply,
         socket
         |> apply_lobby_update(current_lobby)
         |> assign(:confirm_leave?, true)}

      {:error, :game_already_started} ->
        {:noreply,
         socket
         |> put_flash(:info, "A partida já começou.")
         |> push_navigate(to: ~p"/rooms/#{game_id}/match")}

      {:error, :game_archived} ->
        {:noreply,
         socket
         |> put_flash(:error, "Esta sala foi arquivada.")
         |> push_navigate(to: ~p"/")}

      {:error, :timeout} ->
        {:noreply,
         socket
         |> assign(:confirm_leave?, false)
         |> put_flash(:error, timeout_message())}

      {:error, _reason} ->
        {:noreply, push_navigate(socket, to: ~p"/")}
    end
  end

  # The draw travels in the URL, not in the flash: the match is in another live_session, so the
  # browser loads it with a full request, which can leave before the flash cookie is stored.
  defp navigate_to_draw(socket, game_id),
    do: push_navigate(socket, to: ~p"/rooms/#{game_id}/match?draw=1")

  defp navigate_to_match(socket, %RoomLobby{status: :playing, has_moves?: false, id: id}),
    do: navigate_to_draw(socket, id)

  defp navigate_to_match(socket, %RoomLobby{id: id}),
    do: push_navigate(socket, to: ~p"/rooms/#{id}/match")

  defp perform_start_match(socket) do
    game_id = socket.assigns.lobby.id

    case Games.start_game(socket.assigns.current_scope, game_id) do
      :ok ->
        {:noreply, navigate_to_draw(socket, game_id)}

      {:error, :game_already_initialized} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("The match has already started."))
         |> push_navigate(to: ~p"/rooms/#{game_id}/match")}

      {:error, :game_archived} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("This room has been archived."))
         |> push_navigate(to: ~p"/")}

      {:error, :not_found} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Room not found."))
         |> push_navigate(to: ~p"/")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, start_error_message(reason))}
    end
  end

  defp start_error_message(:game_not_ready),
    do: gettext("You need at least 2 players to start the match.")

  defp start_error_message(:too_many_players),
    do: gettext("There are more players than the room allows.")

  defp start_error_message({:insufficient_words, %{available: available, required: required}}) do
    gettext(
      "Not enough words to start (%{available} available, %{required} required).",
      available: available,
      required: required
    )
  end

  defp start_error_message(:unauthorized),
    do: gettext("Only the room owner can start the match.")

  defp start_error_message(:timeout), do: timeout_message()

  defp timeout_message, do: gettext("The room took too long to respond. Try again.")

  @impl true
  def handle_info({:room_lobby_updated, payload}, socket) do
    case Games.room_lobby_from_payload(socket.assigns.current_scope, payload) do
      {:ok, %RoomLobby{status: :archived}} ->
        {:noreply,
         socket
         |> put_flash(:error, "Esta sala foi arquivada.")
         |> push_navigate(to: ~p"/")}

      {:ok, %RoomLobby{status: :playing, participant?: true} = lobby} ->
        {:noreply, navigate_to_match(socket, lobby)}

      {:ok, %RoomLobby{status: status, participant?: true, id: id}}
      when status in [:finished, :game_over] ->
        {:noreply, push_navigate(socket, to: ~p"/rooms/#{id}/match")}

      {:ok, %RoomLobby{participant?: false}} ->
        {:noreply, push_navigate(socket, to: ~p"/")}

      {:ok, %RoomLobby{} = lobby} ->
        {:noreply,
         socket
         |> apply_lobby_update(lobby)
         |> reconcile_transfer_target(lobby)
         |> assign(:confirm_leave?, socket.assigns.confirm_leave? and lobby.is_owner?)}

      {:error, _reason} ->
        {:noreply, socket}
    end
  end

  defp apply_lobby_update(socket, %RoomLobby{} = lobby) do
    notice =
      ownership_change_notice(socket.assigns.lobby, lobby) || socket.assigns.lobby_notice

    socket
    |> assign(:page_title, lobby.name)
    |> assign(:lobby, lobby)
    |> assign(:lobby_notice, notice)
  end

  defp ownership_change_notice(
         %RoomLobby{owner_id: old_owner_id},
         %RoomLobby{owner_id: new_owner_id, is_owner?: true}
       )
       when old_owner_id != new_owner_id and not is_nil(new_owner_id) do
    "Agora você comanda a sala."
  end

  defp ownership_change_notice(
         %RoomLobby{owner_id: old_owner_id},
         %RoomLobby{owner_id: new_owner_id, owner_username: username}
       )
       when old_owner_id != new_owner_id and not is_nil(new_owner_id) and username != "" do
    "Agora #{username} comanda a sala."
  end

  defp ownership_change_notice(_previous, _current), do: nil

  defp find_transfer_target(%RoomLobby{players: players}, target_id) do
    players
    |> Enum.with_index(1)
    |> Enum.find_value(fn
      {%{id: ^target_id, username: username} = player, idx} ->
        if Map.get(player, :guest?, false),
          do: nil,
          else: %{id: target_id, username: username, player_index: idx}

      _ ->
        nil
    end)
  end

  defp lookup_target_username(
         %{transfer_target: %{id: target_id, username: username}},
         target_id
       ),
       do: username

  defp lookup_target_username(%{lobby: %RoomLobby{players: players}}, target_id) do
    Enum.find_value(players, fn
      %{id: ^target_id, username: username} -> username
      _ -> nil
    end)
  end

  defp reconcile_transfer_target(%{assigns: %{transfer_target: nil}} = socket, _lobby),
    do: socket

  defp reconcile_transfer_target(
         %{assigns: %{transfer_target: %{id: target_id, username: username}}} = socket,
         %RoomLobby{} = lobby
       ) do
    cond do
      not lobby.can_transfer_ownership? ->
        assign(socket, :transfer_target, nil)

      fresh_target = find_transfer_target(lobby, target_id) ->
        assign(socket, :transfer_target, fresh_target)

      true ->
        socket
        |> assign(:transfer_target, nil)
        |> assign(:lobby_notice, "#{username} saiu da sala.")
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="grid grid-cols-1 items-start gap-6 md:grid-cols-3">
      <div class="flex flex-col gap-6 md:col-span-2">
        <div class="flex items-start gap-3">
          <.icon_button icon="hero-arrow-left" aria_label="Voltar para as salas" navigate={~p"/"} />
          <div class="min-w-0 flex-1 space-y-1">
            <p class="text-xs font-extrabold uppercase tracking-wider text-ink-subtle">
              Sala de espera
            </p>
            <div class="flex flex-wrap items-center gap-3">
              <h1 class="min-w-0 wrap-break-word font-display text-3xl font-bold leading-tight text-ink sm:text-4xl">
                {@lobby.name}
              </h1>
              <.badge tone={ForkaWeb.RoomComponents.room_status_tone(@lobby.status)}>
                {ForkaWeb.RoomComponents.room_status_label(@lobby.status)}
              </.badge>
            </div>
          </div>
        </div>

        <.lobby_invite_card
          id="room-invite-card"
          invite_url={@invite_url}
          room_name={@lobby.name}
          code={@lobby.code}
        />

        <.word_availability_alert
          :if={
            @lobby.status == :lobby and @lobby.word_availability != nil and
              not @lobby.word_availability.enough_words?
          }
          id="room-word-availability-alert"
          availability={@lobby.word_availability}
          settings_path={
            if(@lobby.can_edit_settings?, do: ~p"/rooms/#{@lobby.id}/settings", else: nil)
          }
        />

        <.lobby_roster
          players={@lobby.players}
          owner_id={@lobby.owner_id}
          current_player_id={Scope.actor_id(@current_scope)}
          can_transfer_ownership?={@lobby.can_transfer_ownership?}
          empty_seats={@lobby.empty_seats}
          player_count={@lobby.player_count}
          max_players={@lobby.max_players}
          word_availability={@lobby.word_availability}
        />
      </div>

      <aside class="flex flex-col gap-4">
        <.card id="room-settings-card" padding="md" bordered>
          <div class="space-y-4">
            <div class="flex items-center justify-between gap-2">
              <h2 class="font-display text-xl font-bold text-ink">Configurações</h2>
              <.button
                :if={@lobby.can_edit_settings?}
                id="edit-room-settings"
                variant="link"
                size="sm"
                navigate={~p"/rooms/#{@lobby.id}/settings"}
              >
                Editar
              </.button>
            </div>

            <dl class="grid grid-cols-1 gap-3 text-sm">
              <div>
                <dt class="text-xs font-extrabold uppercase tracking-wider text-ink-subtle">
                  Idioma das palavras
                </dt>
                <dd id="room-lobby-language" class="mt-1 text-base font-semibold text-ink">
                  {ForkaWeb.RoomComponents.room_language_label(@lobby.language)}
                </dd>
              </div>
              <div>
                <dt class="text-xs font-extrabold uppercase tracking-wider text-ink-subtle">
                  Categorias
                </dt>
                <dd id="room-lobby-categories" class="mt-1 text-base font-semibold text-ink">
                  {ForkaWeb.RoomComponents.room_categories_label(@lobby.category_names)}
                </dd>
              </div>
              <div>
                <dt class="text-xs font-extrabold uppercase tracking-wider text-ink-subtle">
                  Ocupação
                </dt>
                <dd
                  id="room-lobby-occupancy"
                  class="mt-1 text-base font-semibold text-ink tabular-nums"
                >
                  {@lobby.player_count}/{@lobby.max_players} jogadores
                </dd>
              </div>
            </dl>
          </div>
        </.card>

        <.lobby_waiting_status
          is_owner?={@lobby.is_owner?}
          owner_username={@lobby.owner_username}
          player_count={@lobby.player_count}
          word_availability={@lobby.word_availability}
        />

        <.status_toast
          :if={@lobby_notice}
          id="room-lobby-notice"
          tone="hero"
          class="w-full justify-center"
        >
          {@lobby_notice}
        </.status_toast>

        <.button
          :if={@lobby.can_leave?}
          id="leave-room-button"
          type="button"
          variant="danger-link"
          phx-click="leave_room"
          phx-disable-with="Saindo..."
          full
        >
          Sair da sala
        </.button>

        <.leave_confirm_modal
          :if={@confirm_leave?}
          next_owner={RoomLobby.next_owner(@lobby, Scope.actor_id(@current_scope))}
        />
        <.transfer_confirm_sheet :if={@transfer_target} target={@transfer_target} />
      </aside>
    </div>
    """
  end

  defp leave_confirm_modal(assigns) do
    ~H"""
    <.modal
      id="leave-room-confirm"
      show
      role="alertdialog"
      focus_on_close="#leave-room-button"
      on_cancel={JS.push("cancel_leave_room")}
    >
      <:title>Sair da sala?</:title>
      <:description>
        <%= if @next_owner do %>
          A sala passa para {@next_owner.username}.
        <% else %>
          Você é a última pessoa na sala. Ao sair, ela será arquivada.
        <% end %>
      </:description>
      <p :if={@next_owner} class="text-sm text-ink-muted">
        Você pode voltar pelo link de convite.
      </p>
      <:actions>
        <.button
          id="cancel-leave-room"
          type="button"
          variant="secondary"
          phx-click="cancel_leave_room"
        >
          Cancelar
        </.button>
        <.button
          id="confirm-leave-room"
          type="button"
          variant="danger"
          phx-click="confirm_leave_room"
          phx-value-consequence={if(@next_owner, do: "handoff", else: "archive")}
          phx-value-target_id={@next_owner && @next_owner.id}
          phx-disable-with="Saindo..."
        >
          {if(@next_owner, do: "Sair e passar a sala", else: "Sair e arquivar a sala")}
        </.button>
      </:actions>
    </.modal>
    """
  end

  defp transfer_confirm_sheet(assigns) do
    ~H"""
    <.bottom_sheet
      id="transfer-ownership-sheet"
      show
      tone="light"
      on_cancel={JS.push("cancel_transfer_ownership")}
    >
      <:title>Passar a sala para {@target.username}?</:title>
      <:description>
        {@target.username} passa a mudar as configurações e a começar a partida. Você continua na sala como participante.
      </:description>
      <div class="flex items-center gap-3 rounded-lg bg-sunken px-3 py-2.5">
        <.avatar name={@target.username} player_index={@target.player_index} size="md" />
        <div class="min-w-0">
          <p class="[overflow-wrap:anywhere] text-sm font-semibold text-ink">{@target.username}</p>
          <p class="text-xs text-ink-muted">Novo anfitrião da sala</p>
        </div>
      </div>
      <:actions>
        <.button
          id="confirm-transfer-ownership"
          type="button"
          variant="primary"
          phx-click="confirm_transfer_ownership"
          phx-value-player_id={@target.id}
          phx-disable-with="Passando..."
          full
        >
          Passar a posse
        </.button>
        <.button
          id="cancel-transfer-ownership"
          type="button"
          variant="secondary"
          phx-click="cancel_transfer_ownership"
          full
        >
          Cancelar
        </.button>
      </:actions>
    </.bottom_sheet>
    """
  end
end
