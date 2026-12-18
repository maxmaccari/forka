defmodule Forka.Games.GameServer do
  @moduledoc false

  # A GenServer implementation for managing game state and operations.

  # The GameServer is responsible for:
  # - Creating and managing game instances
  # - Handling player actions (joining, leaving, guessing)
  # - Managing game lifecycle (starting, restarting, archiving)
  # - Maintaining game state throughout play

  # Each game has its own dedicated server process identified by a unique ID.
  # The server handles all game operations and maintains the state between player interactions.

  use GenServer, restart: :transient

  alias Forka.Games.Clock
  alias Forka.Games.Core
  alias Forka.Games.Core.GameState
  alias Forka.Games.GameListNotifier
  alias Forka.Games.GameSummary
  alias Forka.Games.MatchView
  alias Forka.Games.Presence
  alias Forka.Games.Repository
  alias Forka.Games.RoomLobby
  alias Forka.Games.RoomSettings
  alias Forka.Games.Schemas.Player
  alias Forka.Games.Schemas.WordOptions
  alias Forka.Words
  alias Phoenix.PubSub

  @registry Forka.Games.Registry
  @pubsub_topic_prefix "game"
  @message_tagger :game_updated
  # 30 minutes in milliseconds
  @timeout_ms 30 * 60 * 1000
  @call_timeout_ms 5_000
  @ready_timeout_ms 15_000

  # Public API

  @doc false
  def start_link(game_id) when is_binary(game_id) do
    GenServer.start_link(__MODULE__, game_id, name: via_name(game_id))
  end

  @doc false
  def await_ready(pid, game_id) when is_pid(pid) and is_binary(game_id) do
    if ready?(pid, game_id) do
      {:ok, pid}
    else
      :ok = GenServer.call(pid, :ensure_ready, ready_timeout_ms())
      {:ok, pid}
    end
  catch
    :exit, {:timeout, _call} ->
      {:error, :timeout}

    :exit, :timeout ->
      {:error, :timeout}

    :exit, {{:shutdown, {:load_error, reason}}, _call} ->
      {:error, reason}

    :exit, {:shutdown, {:load_error, reason}} ->
      {:error, reason}

    :exit, {reason, _call} when reason in [:normal, :noproc] ->
      classify_stopped_game(game_id)

    :exit, reason when reason in [:normal, :noproc] ->
      classify_stopped_game(game_id)
  end

  defp classify_stopped_game(game_id) do
    case Repository.get_game_status(game_id) do
      {:ok, :archived} -> {:error, :game_archived}
      {:ok, _status} -> {:error, :game_server_unavailable}
      {:error, :not_found} -> {:error, :not_found}
    end
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] -> {:error, error}
  end

  @doc false
  def reconcile_ownerless_room(game_id, retries \\ 1) when is_binary(game_id) do
    case whereis(game_id) do
      pid when is_pid(pid) ->
        reconcile_running_room(pid, game_id, retries)

      nil ->
        reconcile_cold_room(game_id)
    end
  end

  defp reconcile_cold_room(game_id) do
    case load_and_reconcile_game(game_id) do
      {:ok, %GameState{status: :archived}} -> {:error, :game_archived}
      {:ok, %GameState{} = state} -> {:ok, Core.to_game_summary(state)}
      {:error, _reason} = error -> error
    end
  end

  defp reconcile_running_room(pid, game_id, retries) do
    case await_ready(pid, game_id) do
      {:ok, ready_pid} ->
        fetch_running_summary(ready_pid, game_id, retries)

      {:error, :game_server_unavailable} when retries > 0 ->
        reconcile_ownerless_room(game_id, retries - 1)

      {:error, _reason} = error ->
        error
    end
  end

  defp fetch_running_summary(ready_pid, game_id, retries) do
    case get_game(ready_pid) do
      %GameSummary{game_status: :archived} -> {:error, :game_archived}
      %GameSummary{} = summary -> {:ok, summary}
    end
  catch
    :exit, {:timeout, _call} ->
      {:error, :timeout}

    :exit, :timeout ->
      {:error, :timeout}

    :exit, {reason, _call} when reason in [:normal, :noproc] ->
      handle_reconcile_shutdown_race(game_id, retries)

    :exit, reason when reason in [:normal, :noproc] ->
      handle_reconcile_shutdown_race(game_id, retries)
  end

  defp handle_reconcile_shutdown_race(game_id, retries) when retries > 0 do
    reconcile_ownerless_room(game_id, retries - 1)
  end

  defp handle_reconcile_shutdown_race(game_id, _retries), do: classify_stopped_game(game_id)

  defp via_name(game_id) when is_binary(game_id) do
    {:via, Registry, {@registry, game_id}}
  end

  defp ready?(pid, game_id) when is_pid(pid) and is_binary(game_id) do
    Registry.lookup(@registry, game_id) == [{pid, :ready}]
  end

  defp server_ref(pid) when is_pid(pid), do: pid
  defp server_ref(game_id) when is_binary(game_id), do: via_name(game_id)

  @doc false
  def exists?(game_id) when is_binary(game_id) do
    game_id |> whereis() |> is_pid()
  end

  @doc false
  def whereis(game_id) when is_binary(game_id) do
    game_id
    |> via_name()
    |> GenServer.whereis()
  end

  defp call_timeout_ms do
    Application.get_env(:forka, :game_server_call_timeout_ms, @call_timeout_ms)
  end

  defp ready_timeout_ms do
    Application.get_env(:forka, :game_server_ready_timeout_ms, @ready_timeout_ms)
  end

  @doc false
  def get_game(server, opts \\ []) when is_pid(server) or is_binary(server) do
    GenServer.call(server_ref(server), {:get_game, opts}, call_timeout_ms())
  end

  @doc false
  def join_room(server, player_id)
      when (is_pid(server) or is_binary(server)) and is_binary(player_id) do
    GenServer.call(server_ref(server), {:join_room, player_id}, call_timeout_ms())
  end

  @doc false
  @spec join_guest(
          pid() | Ecto.UUID.t(),
          binary(),
          Ecto.UUID.t(),
          {:ok, String.t()} | {:error, :invalid_guest_name}
        ) :: {:ok, Ecto.UUID.t()} | {:error, Forka.Games.guest_join_error()}
  def join_guest(server, browser_hash, guest_id, name)
      when (is_pid(server) or is_binary(server)) and is_binary(browser_hash) and
             is_binary(guest_id) do
    GenServer.call(
      server_ref(server),
      {:join_guest, browser_hash, guest_id, name},
      call_timeout_ms()
    )
  end

  @doc false
  def check_join(server, player_id)
      when (is_pid(server) or is_binary(server)) and is_binary(player_id) do
    GenServer.call(server_ref(server), {:check_join, player_id}, call_timeout_ms())
  end

  @doc false
  def leave_game(server, player_id, opts \\ [])
      when (is_pid(server) or is_binary(server)) and is_binary(player_id) and is_list(opts) do
    GenServer.call(server_ref(server), {:leave_game, player_id, opts}, call_timeout_ms())
  end

  @doc false
  def remove_player(server, player_id)
      when (is_pid(server) or is_binary(server)) and is_binary(player_id) do
    GenServer.call(server_ref(server), {:remove_player, player_id}, ready_timeout_ms())
  end

  @doc false
  def update_settings(server, actor_id, settings)
      when (is_pid(server) or is_binary(server)) and is_binary(actor_id) and is_map(settings) do
    GenServer.call(server_ref(server), {:update_settings, actor_id, settings}, call_timeout_ms())
  end

  @doc false
  def start_game(server, actor_id)
      when (is_pid(server) or is_binary(server)) and is_binary(actor_id) do
    GenServer.call(server_ref(server), {:start_game, actor_id}, call_timeout_ms())
  end

  @doc false
  def give_up_game(server, player_id)
      when (is_pid(server) or is_binary(server)) and is_binary(player_id) do
    GenServer.call(server_ref(server), {:give_up, player_id}, call_timeout_ms())
  end

  @doc false
  def guess(server, player_id, letter, word_number \\ nil)
      when (is_pid(server) or is_binary(server)) and is_binary(letter) and is_binary(player_id) do
    GenServer.call(
      server_ref(server),
      {:guess, letter, player_id, word_number},
      call_timeout_ms()
    )
  end

  @doc false
  def transfer_ownership(server, actor_id, target_player_id, opts \\ [])
      when (is_pid(server) or is_binary(server)) and is_binary(actor_id) and
             is_binary(target_player_id) and is_list(opts) do
    GenServer.call(
      server_ref(server),
      {:transfer_ownership, actor_id, target_player_id, opts},
      call_timeout_ms()
    )
  end

  @doc false
  def restart_game(server, actor_id)
      when (is_pid(server) or is_binary(server)) and is_binary(actor_id) do
    GenServer.call(server_ref(server), {:restart_game, actor_id}, call_timeout_ms())
  end

  @doc false
  def archive_game(server, actor_id)
      when (is_pid(server) or is_binary(server)) and is_binary(actor_id) do
    GenServer.call(server_ref(server), {:archive_game, actor_id}, call_timeout_ms())
  end

  @doc false
  def subscribe(game_id) when is_binary(game_id) do
    PubSub.subscribe(Forka.PubSub, topic(game_id))
  end

  @doc false
  def subscribe_lobby(game_id) when is_binary(game_id) do
    PubSub.subscribe(Forka.PubSub, lobby_topic(game_id))
  end

  @doc false
  def subscribe_match(game_id) when is_binary(game_id) do
    PubSub.subscribe(Forka.PubSub, match_topic(game_id))
  end

  @doc false
  def unsubscribe(game_id) when is_binary(game_id) do
    PubSub.unsubscribe(Forka.PubSub, topic(game_id))
  end

  # Callbacks
  @impl true
  def init(game_id) when is_binary(game_id) do
    {:ok, {:loading, game_id}, {:continue, :load}}
  end

  @impl true
  def handle_continue(:load, {:loading, game_id}) do
    case load_and_reconcile_game(game_id) do
      {:ok, %GameState{status: :archived} = archived} ->
        {:stop, :normal, archived}

      {:ok, %GameState{} = game_state} ->
        {:ready, _} = Registry.update_value(@registry, game_id, fn _ -> :ready end)
        :ok = PubSub.subscribe(Forka.PubSub, Presence.topic(game_id))
        {:noreply, game_state, {:continue, :turn_timer}}

      {:error, :not_found} ->
        {:stop, :normal, {:loading, game_id}}

      {:error, reason} ->
        {:stop, {:shutdown, {:load_error, reason}}, {:loading, game_id}}
    end
  end

  # A loaded match picks its countdown up where the saved deadline left it. A deadline
  # that passed while no server ran times the turn out now (the streak goes on), so a
  # restart never gives extra time. A paused match gets a new countdown. Who is offline is
  # read from Presence first: an offline player on turn keeps at most 30 s.
  def handle_continue(:turn_timer, %GameState{} = loaded) do
    now = Clock.utc_now()
    game = put_presence(loaded)

    case Core.check_turn_timer(game, now) do
      :off ->
        {:noreply, game, @timeout_ms}

      {:wait, _delay_ms} ->
        :ok = arm_turn_timer(game)
        {:noreply, game, @timeout_ms}

      {:start, started} ->
        save_turn_change(game, started)

      :due ->
        apply_turn_timeout(game, game.turn_deadline_at, now)
    end
  end

  @impl true
  def handle_call(:ensure_ready, _from, %GameState{} = game) do
    {:reply, :ok, game, @timeout_ms}
  end

  def handle_call(request, from, game) do
    case reconcile_running_state(game) do
      {:archived, saved} -> {:stop, :normal, archived_reply(request, saved), saved}
      {:ok, reconciled} -> handle_reconciled_call(request, from, reconciled)
      :gone -> stop_gone(game)
    end
  end

  defp attempt_join(game, player_id) do
    case Repository.get_player(player_id) do
      %Player{} = player -> Core.join_room(game, player)
      nil -> {:error, :player_not_found}
    end
  end

  defp archived_reply({:get_game, opts}, saved), do: Core.to_game_summary(saved, opts)
  defp archived_reply(_request, _saved), do: {:error, :game_archived}

  defp handle_reconciled_call({:get_game, opts}, _from, game) do
    {:reply, Core.to_game_summary(game, opts), game, @timeout_ms}
  end

  defp handle_reconciled_call({:join_room, player_id}, _from, game) do
    case attempt_join(game, player_id) do
      {:ok, :joined, new_game} ->
        save_and_reply({:ok, new_game}, game, {:ok, :joined})

      {:ok, status, _unchanged} ->
        {:reply, {:ok, status}, game, @timeout_ms}

      {:error, error} ->
        {:reply, {:error, error}, game, @timeout_ms}
    end
  end

  defp handle_reconciled_call({:join_guest, browser_hash, guest_id, name}, _from, game) do
    case Core.join_guest(game, browser_hash, guest_id, name) do
      {:ok, existing_id, ^game} -> {:reply, {:ok, existing_id}, game, @timeout_ms}
      {:ok, new_id, new_game} -> save_and_reply({:ok, new_game}, game, {:ok, new_id})
      {:error, error} -> {:reply, {:error, error}, game, @timeout_ms}
    end
  end

  # Answers what `:join_room` would answer now, without saving or publishing anything.
  defp handle_reconciled_call({:check_join, player_id}, _from, game) do
    reply =
      case attempt_join(game, player_id) do
        {:ok, _status, _discarded} -> :ok
        {:error, error} -> {:error, error}
      end

    {:reply, reply, game, @timeout_ms}
  end

  defp handle_reconciled_call({:leave_game, player_id, opts}, _from, game) do
    case Core.leave_game(game, player_id, opts) do
      {:error, :confirmation_required} ->
        {:reply, {:error, {:confirmation_required, build_lobby_payload(game)}}, game, @timeout_ms}

      result ->
        save_and_reply(result, game)
    end
  end

  defp handle_reconciled_call({:remove_player, player_id}, _from, game) do
    case Core.remove_player(game, player_id) do
      :unchanged ->
        {:reply, :ok, game, @timeout_ms}

      {:changed, updated} ->
        case save_and_publish(game, updated) do
          {:ok, %GameState{status: :archived} = saved_game} -> {:stop, :normal, :ok, saved_game}
          {:ok, saved_game} -> {:reply, :ok, saved_game, @timeout_ms}
          {:error, :not_found} -> stop_gone(game)
          {:error, reason} -> {:reply, {:error, reason}, game, @timeout_ms}
        end
    end
  end

  defp handle_reconciled_call({:update_settings, actor_id, settings}, _from, game) do
    result =
      with :ok <- Core.authorize_settings_update(game, actor_id),
           {:ok, validated} <- validate_room_settings(game, settings) do
        Core.update_settings(game, actor_id, validated)
      end

    save_and_reply(result, game)
  end

  defp handle_reconciled_call({:start_game, actor_id}, _from, game) do
    game |> do_start_game(actor_id) |> save_and_reply(game)
  end

  defp handle_reconciled_call({:give_up, player_id}, _from, game) do
    game |> Core.give_up_game(player_id) |> save_and_reply(game)
  end

  defp handle_reconciled_call({:guess, letter, player_id, word_number}, _from, game) do
    # One clock sample decides both the deadline and the guess. A guess after the deadline
    # ends the turn instead and is refused, whoever gets the next turn. Presence is read
    # first, so a player whose return is still queued has the full turn back.
    now = Clock.utc_now()
    {_same_or_moved, current} = sync_presence(game, now)

    case Core.guess_in_time(current, player_id, letter, word_number, now) do
      {:timed_out, timed_out} -> save_and_reply({:ok, timed_out}, game, {:error, :turn_timed_out})
      result -> save_and_reply(result, game)
    end
  end

  defp handle_reconciled_call(
         {:transfer_ownership, actor_id, target_player_id, opts},
         _from,
         game
       ) do
    game
    |> Core.transfer_ownership_to_player(actor_id, target_player_id, opts)
    |> save_and_reply(game)
  end

  defp handle_reconciled_call({:restart_game, actor_id}, _from, game) do
    game |> do_restart_game(actor_id) |> save_and_reply(game)
  end

  defp handle_reconciled_call({:archive_game, actor_id}, _from, game) do
    game |> Core.archive_game(actor_id) |> save_and_reply(game)
  end

  # Answers a command from what it decided: a change is saved and published and answers
  # `reply`, and an archived room then stops its server. A refusal leaves the game as it
  # was. A game whose row is gone stops without an answer (`stop_gone/1`).
  defp save_and_reply(result, game, reply \\ :ok)

  defp save_and_reply({:ok, new_game}, game, reply) do
    case save_change(game, new_game) do
      {:ok, %GameState{status: :archived} = saved} -> {:stop, :normal, reply, saved}
      {:ok, saved} -> {:reply, reply, saved, @timeout_ms}
      :gone -> stop_gone(game)
    end
  end

  defp save_and_reply({:error, error}, game, _reply),
    do: {:reply, {:error, error}, game, @timeout_ms}

  @impl true
  def handle_info(:timeout, game) do
    case reconcile_running_state(game) do
      {:archived, saved} -> {:stop, :normal, saved}
      {:ok, reconciled} -> archive_idle_game(reconciled)
      :gone -> stop_gone(game)
    end
  end

  # Presence first: a return or a departure already visible decides before the deadline does.
  def handle_info({:turn_deadline, %DateTime{} = deadline}, %GameState{} = game) do
    now = Clock.utc_now()

    case sync_presence(game, now) do
      {:moved, refreshed} -> save_turn_change(game, refreshed)
      {:same, current} -> decide_turn_timeout(current, deadline, now)
    end
  end

  def handle_info({:turn_deadline, _deadline}, state), do: {:noreply, state, @timeout_ms}

  # A match screen opened or closed: only a moved deadline is saved, published and armed.
  def handle_info(%Phoenix.Socket.Broadcast{event: "presence_diff"}, %GameState{} = game) do
    case sync_presence(game, Clock.utc_now()) do
      {:same, updated} -> {:noreply, updated, @timeout_ms}
      {:moved, refreshed} -> save_turn_change(game, refreshed)
    end
  end

  defp decide_turn_timeout(game, deadline, now) do
    case Core.time_out_turn(game, deadline, now) do
      {:ok, _decided} -> run_turn_timeout(game, deadline, now)
      {:error, reason} -> refuse_turn_timeout(game, reason)
    end
  end

  # Server has been inactive for the timeout period, archive the game and terminate.
  # Even if archiving fails (a game in progress) or the game's row is gone, the server
  # still terminates.
  defp archive_idle_game(game) do
    with {:ok, new_game} <- Core.archive_game(game),
         {:ok, saved} <- save_change(game, new_game) do
      {:stop, :normal, saved}
    else
      _refused_or_gone -> {:stop, :normal, game}
    end
  end

  # The deadline passed. Check the seats against the database first, then decide again on
  # the reconciled game with the same clock sample: a removed player may have moved the
  # turn, and with it the deadline.
  defp run_turn_timeout(game, deadline, now) do
    case reconcile_running_state(game) do
      {:archived, saved} -> {:stop, :normal, saved}
      {:ok, reconciled} -> reconciled |> apply_turn_timeout(deadline, now) |> stop_if_paused()
      :gone -> stop_gone(game)
    end
  end

  defp apply_turn_timeout(game, deadline, now) do
    case Core.time_out_turn(game, deadline, now) do
      {:ok, timed_out} -> save_turn_change(game, timed_out)
      {:error, reason} -> refuse_turn_timeout(game, reason)
    end
  end

  defp save_turn_change(game, updated) do
    case save_change(game, updated) do
      {:ok, saved} -> {:noreply, saved, @timeout_ms}
      :gone -> stop_gone(game)
    end
  end

  defp refuse_turn_timeout(game, :not_due) do
    :ok = arm_turn_timer(game)
    {:noreply, game, @timeout_ms}
  end

  defp refuse_turn_timeout(game, :stale), do: {:noreply, game, @timeout_ms}

  # Timer path only: a timeout that paused the countdown (half an hour of missed turns) stops
  # the room like an idle one. Its broadcast already cleared every screen's countdown. A load
  # or a command never stops here: someone is there.
  defp stop_if_paused(
         {:noreply, %GameState{status: :playing, turn_deadline_at: nil} = saved, _timeout} = reply
       ) do
    case Core.turn_timer_paused?(saved) do
      true -> {:stop, :normal, saved}
      false -> reply
    end
  end

  defp stop_if_paused(reply), do: reply

  # Private Helpers

  defp load_and_reconcile_game(game_id, retries \\ 1) do
    case Repository.reconcile_game_state(game_id, &Core.reconcile_missing_players/2) do
      {:ok, :unchanged, state} ->
        {:ok, state}

      {:ok, :reconciled, previous, saved} ->
        publish_state!(previous, saved)
        {:ok, saved}

      {:error, %Ecto.Changeset{}} when retries > 0 ->
        load_and_reconcile_game(game_id, retries - 1)

      {:error, reason} ->
        {:error, reason}
    end
  rescue
    error in [DBConnection.ConnectionError, Postgrex.Error] -> {:error, error}
  end

  defp reconcile_running_state(%GameState{status: :archived} = game_state),
    do: {:archived, game_state}

  defp reconcile_running_state(%GameState{} = game_state) do
    existing_ids =
      game_state
      |> referenced_player_ids()
      |> Repository.existing_player_ids()

    case Core.reconcile_missing_players(game_state, existing_ids) do
      :unchanged ->
        {:ok, game_state}

      {:changed, %GameState{status: :archived} = archived} ->
        with {:ok, saved} <- save_change(game_state, archived), do: {:archived, saved}

      {:changed, updated} ->
        save_change(game_state, updated)
    end
  end

  defp referenced_player_ids(%GameState{owner: owner, game_players: game_players}) do
    seated_ids = for {_idx, %{player: %{guest?: false} = p}} <- game_players, do: p.id

    case owner do
      %{id: owner_id, guest?: false} when is_binary(owner_id) -> [owner_id | seated_ids]
      _ -> seated_ids
    end
  end

  defp topic(game_id), do: "#{@pubsub_topic_prefix}:#{game_id}"
  defp lobby_topic(game_id), do: "room_lobby:#{game_id}"
  defp match_topic(game_id), do: "match:#{game_id}"

  defp broadcast!(%GameState{id: game_id} = game_state) do
    game_summary = Core.to_game_summary(game_state)
    PubSub.broadcast!(Forka.PubSub, topic(game_id), {@message_tagger, game_summary})
  end

  defp broadcast_lobby!(%GameState{id: game_id} = game_state, category_names) do
    payload = build_lobby_payload(game_state, category_names)
    PubSub.broadcast!(Forka.PubSub, lobby_topic(game_id), {:room_lobby_updated, payload})
  end

  defp broadcast_match!(%GameState{id: game_id} = game_state, category_names) do
    payload = MatchView.payload(game_state, category_names)
    PubSub.broadcast!(Forka.PubSub, match_topic(game_id), {:match_updated, payload})
  end

  defp build_lobby_payload(%GameState{} = game_state) do
    build_lobby_payload(game_state, resolve_category_names(game_state))
  end

  defp build_lobby_payload(%GameState{} = game_state, category_names) do
    word_options = WordOptions.normalize(game_state.word_options)

    available_words =
      if game_state.status == :lobby do
        Repository.count_available_words(word_options)
      else
        nil
      end

    RoomLobby.payload(game_state, category_names, available_words)
  end

  defp resolve_category_names(%GameState{word_options: word_options}) do
    word_options
    |> WordOptions.normalize()
    |> Map.fetch!(:category_ids)
    |> Words.list_categories_by_ids()
    |> Enum.map(& &1.name)
  end

  defp validate_room_settings(game, settings) do
    current = RoomSettings.from_game_state(game)
    occupancy = max(Core.min_players_allowed(), map_size(game.game_players))
    {norm_lang, valid_uuids} = RoomSettings.extract_lookup_inputs(current, settings)

    allowed_ids =
      if norm_lang in WordOptions.supported_languages() do
        Words.list_category_ids_for_language(norm_lang, valid_uuids)
      else
        []
      end

    case RoomSettings.changeset(current, settings,
           min_players: occupancy,
           allowed_category_ids: allowed_ids
         ) do
      %Ecto.Changeset{valid?: true} = changeset ->
        {:ok, Ecto.Changeset.apply_changes(changeset)}

      %Ecto.Changeset{valid?: false} = changeset ->
        {:error, changeset}
    end
  end

  defp save_and_publish(previous, updated) do
    updated =
      updated
      |> put_presence()
      |> then(&Core.refresh_turn_deadline(previous, &1, Clock.utc_now()))

    with {:ok, saved} <- Repository.save_game_state(updated) do
      # The saved state is rebuilt from the database: who is offline is runtime, put it back.
      saved = %{saved | offline_ids: updated.offline_ids}
      publish_state!(previous, saved)
      :ok = arm_new_deadline(previous, saved)
      {:ok, saved}
    end
  end

  # Who is offline is runtime state read from the room's Presence, never saved (MAX-102).
  defp put_presence(%GameState{id: game_id} = game) do
    online_ids = game_id |> Presence.topic() |> Presence.list() |> Map.keys()
    Core.put_offline_players(game, online_ids)
  end

  # Who is offline, read again from the room's Presence, and whether that moves the deadline
  # (Core decides). Every decision that depends on who is offline runs it first (MAX-102).
  defp sync_presence(%GameState{} = game, now) do
    updated = put_presence(game)
    refreshed = Core.refresh_turn_deadline(game, updated, now)

    case refreshed.turn_deadline_at == updated.turn_deadline_at do
      true -> {:same, updated}
      false -> {:moved, refreshed}
    end
  end

  # A changed deadline gets its own timer. Earlier timers stay armed and are refused as
  # stale (`Core.time_out_turn/3`), so they never need cancelling.
  defp arm_new_deadline(%GameState{turn_deadline_at: deadline}, %GameState{
         turn_deadline_at: deadline
       }),
       do: :ok

  defp arm_new_deadline(_previous, %GameState{} = saved), do: arm_turn_timer(saved)

  defp arm_turn_timer(%GameState{turn_deadline_at: nil}), do: :ok

  # The last armed timer stays in the process dictionary: tests read it
  # (`Forka.TestHelpers.armed_turn_timer/1`), and so can a remote shell.
  defp arm_turn_timer(%GameState{turn_deadline_at: %DateTime{} = deadline}) do
    delay_ms = max(DateTime.diff(deadline, Clock.utc_now(), :millisecond), 0)
    _timer = Process.send_after(self(), {:turn_deadline, deadline}, delay_ms)
    _previous = Process.put(:forka_turn_timer, %{deadline: deadline, delay_ms: delay_ms})
    :ok
  end

  # Saves a change Core decided and publishes it: `{:ok, saved}`, or `:gone` when the
  # game's row no longer exists. An invalid changeset still raises: Core never decides one.
  defp save_change(previous, updated) do
    case save_and_publish(previous, updated) do
      {:ok, saved} ->
        {:ok, saved}

      {:error, :not_found} ->
        :gone

      {:error, %Ecto.Changeset{} = changeset} ->
        raise Ecto.InvalidChangesetError, action: :update, changeset: changeset
    end
  end

  # The game's row was deleted while this server ran. Stop the way a load that finds no
  # row stops (`handle_continue/2`): normally and without an answer. A caller sees the
  # server stop under its call, reads the row's status and gets `{:error, :not_found}`.
  defp stop_gone(game), do: {:stop, :normal, game}

  defp publish_state!(previous, saved) do
    category_names = resolve_category_names(saved)
    broadcast!(saved)
    broadcast_lobby!(saved, category_names)

    if saved.status != :lobby or previous.status != :lobby do
      broadcast_match!(saved, category_names)
    end

    :ok = GameListNotifier.broadcast_update_if_changed(previous, saved)
  end

  defp do_start_game(game, actor_id) do
    with :ok <- Core.authorize_start(game, actor_id),
         :ok <- Core.validate_start_roster(game) do
      draw = Application.get_env(:forka, :match_draw, [])
      words = draw_words(game, draw)
      ordered_ids = draw_player_order(game, draw)

      game
      |> Core.set_words(words)
      |> Core.shuffle_players(ordered_ids)
      |> Core.start_game(actor_id)
    end
  end

  defp do_restart_game(game, actor_id) do
    with :ok <- Core.authorize_restart(game, actor_id) do
      seated_elsewhere =
        game
        |> referenced_player_ids()
        |> Repository.seated_game_ids_for_players(game.id)

      game
      |> Core.restart_game(actor_id, seated_elsewhere, DateTime.utc_now())
      |> drop_deleted_players()
    end
  end

  # A finished Match keeps a deleted player's seat; the lobby a restart opens does not.
  defp drop_deleted_players({:ok, %GameState{} = restarted}) do
    existing_ids = restarted |> referenced_player_ids() |> Repository.existing_player_ids()

    case Core.reconcile_missing_players(restarted, existing_ids) do
      :unchanged -> {:ok, restarted}
      {:changed, reconciled} -> {:ok, reconciled}
    end
  end

  defp drop_deleted_players({:error, _reason} = error), do: error

  defp draw_words(game, draw) do
    required = Core.required_words_for_players(map_size(game.game_players))
    order_words = Keyword.get(draw, :order_words, &Function.identity/1)

    required
    |> Repository.get_random_words(game.word_options)
    |> order_words.()
  end

  defp draw_player_order(game, draw) do
    shuffler = Keyword.get(draw, :shuffle_players, &Enum.shuffle/1)

    game.game_players
    |> Enum.sort_by(fn {pos, _gp} -> pos end)
    |> Enum.map(fn {_pos, gp} -> gp.player.id end)
    |> shuffler.()
  end
end
