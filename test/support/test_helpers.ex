defmodule Forka.TestHelpers do
  @moduledoc """
  This module defines test helpers.
  """
  alias Forka.Games
  alias Forka.Games.Clock
  alias Forka.Games.Core.GameState
  alias Forka.Games.GameServer
  alias Forka.Games.Presence
  alias Forka.Games.Repository
  alias Phoenix.Tracker.Shard

  import ExUnit.Assertions

  def extract_token_from_email(fun) do
    {:ok, captured_email} = fun.(&"[TOKEN]#{&1}[TOKEN]")
    [_, token | _] = String.split(captured_email.text_body, "[TOKEN]")
    token
  end

  def build_games_player(username) do
    %Games.Schemas.Player{
      id: UUID.uuid4(),
      username: username
    }
  end

  @doc """
  Deletes a player row the way the foreign keys did before MAX-88: clears the rooms the
  player owned and the words they closed, drops their seats, then deletes the row. It
  builds the ownerless rooms old data still holds, which the healing paths repair. New
  code soft deletes a player (`Forka.Players.delete_player/1`).
  """
  def legacy_delete_player!(%{id: player_id}) do
    import Ecto.Query

    Forka.Repo.update_all(
      from(g in Forka.Games.Schemas.Game, where: g.owner_id == ^player_id),
      set: [owner_id: nil]
    )

    Forka.Repo.update_all(
      from(w in Forka.Games.Schemas.GameWord, where: w.finished_by_id == ^player_id),
      set: [finished_by_id: nil]
    )

    Forka.Repo.delete_all(
      from(gp in Forka.Games.Schemas.GamePlayer, where: gp.player_id == ^player_id)
    )

    Forka.Repo.delete!(Forka.Repo.get!(Forka.Players.Player, player_id))
  end

  # Helper function to assert on the last events from the current tick
  def assert_last_events(game, expected_events) do
    current_tick = game.tick

    # Get events from the current tick
    current_tick_events =
      game.events
      |> Enum.filter(fn event -> event.tick == current_tick end)
      |> Enum.map(fn event -> Map.take(event, [:type, :payload]) end)

    # Assert that the expected events match the actual events
    assert Enum.count(current_tick_events) == Enum.count(expected_events)

    Enum.zip(current_tick_events, expected_events)
    |> Enum.all?(fn {actual, expected} ->
      Enum.all?(expected, fn {key, value} ->
        Map.get(actual, key) == value
      end)
    end)
  end

  # Helper function to clear the message inbox
  def flush_messages do
    receive do
      _ -> flush_messages()
    after
      0 -> :ok
    end
  end

  @doc """
  Fixes seat order and/or word ordering for `Games.start_game/2` in `async: false` tests
  and clears the override on test exit. Insert the exact pool size the match needs so
  every word is sampled before `:order_words` sorts them.
  """
  def fix_match_draw(opts) when is_list(opts) do
    draw =
      []
      |> maybe_put_shuffler(Keyword.get(opts, :player_order))
      |> maybe_put_word_order(Keyword.get(opts, :word_order))

    Application.put_env(:forka, :match_draw, draw)
    ExUnit.Callbacks.on_exit(fn -> Application.delete_env(:forka, :match_draw) end)
    :ok
  end

  defp maybe_put_shuffler(draw, nil), do: draw

  defp maybe_put_shuffler(draw, ordered_ids) when is_list(ordered_ids) do
    Keyword.put(draw, :shuffle_players, fn _ids -> ordered_ids end)
  end

  defp maybe_put_word_order(draw, nil), do: draw

  defp maybe_put_word_order(draw, preferred_texts) when is_list(preferred_texts) do
    rank =
      preferred_texts
      |> Enum.map(&Forka.WordText.normalize_text/1)
      |> Enum.with_index()
      |> Map.new()

    order_fn = fn words ->
      Enum.sort_by(words, fn word ->
        key = Forka.WordText.normalize_text(word.text)
        {Map.get(rank, key, map_size(rank)), key}
      end)
    end

    Keyword.put(draw, :order_words, order_fn)
  end

  @doc """
  Overrides `GameServer` call/readiness timeouts in `async: false` tests and restores
  the previous application env values on test exit.
  """
  def override_game_server_timeouts(opts) when is_list(opts) do
    keys = [
      call_timeout_ms: :game_server_call_timeout_ms,
      ready_timeout_ms: :game_server_ready_timeout_ms
    ]

    previous =
      for {opt_key, env_key} <- keys, Keyword.has_key?(opts, opt_key) do
        prev = Application.fetch_env(:forka, env_key)
        Application.put_env(:forka, env_key, Keyword.fetch!(opts, opt_key))
        {env_key, prev}
      end

    ExUnit.Callbacks.on_exit(fn ->
      Enum.each(previous, fn {env_key, prev} -> restore_app_env(env_key, prev) end)
    end)

    :ok
  end

  @doc """
  Archives a room the way the app does when its server sits idle: sends the room's server
  its idle `:timeout`, waits for it to stop, and checks that the room is archived. Starts the
  server first when it is not running. The room must not be `:playing`: an idle playing room
  stops without archiving, and this helper then fails.
  """
  def archive_idle_room!(game_id) when is_binary(game_id) do
    pid = running_room_server!(game_id)
    ref = Process.monitor(pid)
    send(pid, :timeout)
    assert_receive {:DOWN, ^ref, :process, ^pid, :normal}, 5_000
    assert {:ok, :archived} = Repository.get_game_status(game_id)
    :ok
  end

  defp running_room_server!(game_id) do
    case GameServer.whereis(game_id) do
      pid when is_pid(pid) ->
        pid

      nil ->
        {:ok, pid} = DynamicSupervisor.start_child(Forka.GamesSupervisor, {GameServer, game_id})
        {:ok, ready_pid} = GameServer.await_ready(pid, game_id)
        ready_pid
    end
  end

  @doc "Fixes the Games clock at `now` for this test and restores the previous value on exit."
  def set_games_clock(%DateTime{} = now) do
    previous = Application.fetch_env(:forka, :games_clock_now)
    Application.put_env(:forka, :games_clock_now, now)
    ExUnit.Callbacks.on_exit(fn -> restore_app_env(:games_clock_now, previous) end)
    now
  end

  @doc "Moves the fixed Games clock forward by `seconds` for this test."
  def advance_games_clock(seconds) when is_integer(seconds) do
    Clock.utc_now()
    |> DateTime.add(seconds, :second)
    |> set_games_clock()
  end

  @doc """
  Returns the turn timer a room's server armed last, `%{deadline: DateTime.t(), delay_ms:
  non_neg_integer()}`, or `nil`. Waits until the server handled earlier messages.
  """
  def armed_turn_timer(pid) when is_pid(pid) do
    _ = :sys.get_state(pid)
    {:dictionary, dictionary} = Process.info(pid, :dictionary)

    case List.keyfind(dictionary, :forka_turn_timer, 0) do
      {:forka_turn_timer, timer} -> timer
      nil -> nil
    end
  end

  @doc """
  Ends the running turn's countdown of a room now. It lets the room server handle every
  presence change already broadcast, moves the fixed Games clock to the turn's deadline,
  delivers the deadline message the server armed, and waits until the server handled it.
  Returns the deadline. Not for the timeout that pauses the room: the server stops there.
  """
  def expire_turn!(game_id) when is_binary(game_id) do
    pid = GameServer.whereis(game_id) || flunk("no running room server for #{game_id}")
    :ok = sync_room_presence!(game_id)
    %GameState{turn_deadline_at: %DateTime{} = deadline} = :sys.get_state(pid)
    set_games_clock(deadline)
    send(pid, {:turn_deadline, deadline})
    _ = :sys.get_state(pid)
    deadline
  end

  @doc """
  Marks each of `player_ids` as having a match screen open in room `game_id`: each id is
  tracked in Presence from its own process, supervised by the test, as an open match screen
  is. Returns a map of id to that process (`drop_seated!/3` closes one). Call it before
  `Forka.Games.start_game/2`, so the room server reads them online from the first turn.
  """
  def track_seated!(game_id, player_ids) when is_binary(game_id) and is_list(player_ids) do
    Map.new(player_ids, fn id -> {id, track_screen!(game_id, id)} end)
  end

  @doc """
  Opens a screen for `player_id` in room `game_id` during a match and waits until the room
  server handled the presence change. Returns the screen's process. The test process must
  not be subscribed to the room's presence itself.
  """
  def return_seated!(game_id, player_id) when is_binary(game_id) and is_binary(player_id) do
    :ok = Phoenix.PubSub.subscribe(Forka.PubSub, Presence.topic(game_id))
    pid = track_screen!(game_id, player_id)
    :ok = await_presence_diff(:joins, player_id)
    :ok = Phoenix.PubSub.unsubscribe(Forka.PubSub, Presence.topic(game_id))
    :ok = sync_room_presence!(game_id)
    pid
  end

  @doc """
  Closes the screen `pid` that `track_seated!/2` or `return_seated!/2` opened for
  `player_id`, and waits until the room server handled the presence change. The test process
  must not be subscribed to the room's presence itself.
  """
  def drop_seated!(game_id, player_id, pid) when is_binary(game_id) and is_pid(pid) do
    :ok = Phoenix.PubSub.subscribe(Forka.PubSub, Presence.topic(game_id))
    ref = Process.monitor(pid)
    send(pid, :leave)
    assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
    :ok = await_presence_diff(:leaves, player_id)
    :ok = Phoenix.PubSub.unsubscribe(Forka.PubSub, Presence.topic(game_id))
    sync_room_presence!(game_id)
  end

  @doc """
  Waits until the Presence shard finished its broadcasts and the room server of `game_id`
  (when running) handled every message it already received, presence changes included.
  """
  def sync_room_presence!(game_id) when is_binary(game_id) do
    _ = :sys.get_state(Shard.name_for_number(Forka.Games.Presence, 0))

    case GameServer.whereis(game_id) do
      pid when is_pid(pid) -> _ = :sys.get_state(pid)
      nil -> :ok
    end

    :ok
  end

  @doc """
  Opens a match screen for `player_id` in room `game_id` (tracked in Presence from its own
  process, supervised by the test) and returns that process. Unlike `return_seated!/2` it
  does not wait for the room server, so a test can order the presence change against
  another message.
  """
  def track_screen!(game_id, player_id) when is_binary(game_id) and is_binary(player_id) do
    test = self()

    pid =
      ExUnit.Callbacks.start_supervised!(
        Supervisor.child_spec(
          {Task,
           fn ->
             meta = %{online_at: Clock.utc_now()}
             {:ok, _ref} = Presence.track(self(), Presence.topic(game_id), player_id, meta)
             send(test, {:screen_tracked, self()})

             receive do
               :leave -> :ok
             end
           end},
          id: make_ref()
        )
      )

    receive do
      {:screen_tracked, ^pid} -> pid
    after
      1_000 -> flunk("could not track #{player_id} in room #{game_id}")
    end
  end

  @doc """
  Waits for the presence diff that reports `key` in `kind` (`:joins` or `:leaves`) on a
  match the test process subscribed to with `Forka.Games.subscribe_to_match_presence/2`,
  then waits for the Presence shard to finish that broadcast, so every other subscriber
  (an open LiveView) already has the diff in its mailbox when the test renders it.
  """
  def await_presence_diff(kind, key) when kind in [:joins, :leaves] and is_binary(key) do
    receive do
      %Phoenix.Socket.Broadcast{event: "presence_diff", payload: %{^kind => %{^key => _}}} ->
        :ok
    after
      1_000 -> flunk("no presence #{kind} for #{key} within 1s")
    end

    _ = :sys.get_state(Shard.name_for_number(Forka.Games.Presence, 0))
    :ok
  end

  defp restore_app_env(env_key, {:ok, val}), do: Application.put_env(:forka, env_key, val)
  defp restore_app_env(env_key, :error), do: Application.delete_env(:forka, env_key)
end
