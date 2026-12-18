defmodule Forka.Games.OfflineTurnServerTest do
  # async: false: the room's GameServer runs under the application supervisor, the tests
  # fix :match_draw and the Games clock, and Presence is shared.
  use Forka.DataCase, async: false

  import Forka.TestHelpers

  alias Forka.Games
  alias Forka.Games.Core
  alias Forka.Games.GameServer
  alias Forka.Games.Presence
  alias Forka.Games.Schemas.Game
  alias Forka.Race
  alias Forka.Scope

  @moduletag :capture_log

  @words ~w(guarda-chuva vento nuvem trovão chuva neblina)

  setup do
    set_games_clock(~U[2030-01-01 12:00:00Z])
    :ok
  end

  # lia (account, owner) and one guest per name, joined as guests. Turn order: the guests in
  # order, then lia. The first `offline_guests` guests never open a screen; everyone else
  # has one open from before the start.
  defp started_room(turn_seconds, guest_names, offline_guests) do
    owner = insert(:player, username: "lia")
    cat = insert(:category, name: "Clima", language: "pt")
    words = Enum.take(@words, 2 * (length(guest_names) + 1))
    for text <- words, do: insert(:word, text: text, category: cat)
    scope = Scope.for_player(owner)

    {:ok, game} =
      Games.create_room(scope, %{
        name: "Sala",
        max_players: 4,
        turn_seconds: turn_seconds,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    on_exit(fn -> stop_room(game.id) end)

    guest_ids =
      for name <- guest_names do
        {:ok, id} = Games.join_room_as_guest(nil, game.id, :crypto.strong_rand_bytes(32), name)
        id
      end

    screens = track_seated!(game.id, [owner.id | Enum.drop(guest_ids, offline_guests)])
    fix_match_draw(player_order: guest_ids ++ [owner.id], word_order: words)
    :ok = Games.start_game(scope, game.id)

    %{
      game: game,
      owner: owner,
      scope: scope,
      guest_ids: guest_ids,
      screens: screens,
      pid: GameServer.whereis(game.id)
    }
  end

  defp stop_room(game_id) do
    if pid = GameServer.whereis(game_id),
      do: DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
  end

  defp stop_and_wait(pid) do
    ref = Process.monitor(pid)
    :ok = DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
  end

  defp state(pid), do: :sys.get_state(pid)

  defp lives_and_scores(game_state),
    do: Map.new(game_state.game_players, fn {_i, gp} -> {gp.player.id, {gp.lives, gp.score}} end)

  defp missed_turn(game_state),
    do: Enum.find(game_state.events, &(&1.tick == game_state.tick and &1.type == :turn_timed_out))

  defp field(payload, key), do: Map.get(payload, key, Map.get(payload, Atom.to_string(key)))

  describe "the player on turn has no screen open" do
    test "DONE-5: with no limit, a guest who left gets 30 s on their turn, then lia plays; DONE-2: the skip costs only the turn" do
      %{game: game, owner: owner, guest_ids: [guest_id], pid: pid} =
        started_room(nil, ["bruno"], 1)

      before = state(pid)
      assert before.turn_deadline_at == ~U[2030-01-01 12:00:30Z]
      assert armed_turn_timer(pid) == %{deadline: ~U[2030-01-01 12:00:30Z], delay_ms: 30_000}

      assert expire_turn!(game.id) == ~U[2030-01-01 12:00:30Z]
      skipped = state(pid)

      assert Core.get_current_player(skipped).id == owner.id
      assert lives_and_scores(skipped) == lives_and_scores(before)
      assert field(missed_turn(skipped).payload, :player_id) == guest_id
      assert field(missed_turn(skipped).payload, :reason) == "offline"
      assert skipped.turn_deadline_at == nil
      assert Repo.get!(Game, game.id).turn_deadline_at == nil
    end

    test "D-3: with a 90 s limit, the offline player's turn still ends 30 s after it began" do
      %{pid: pid} = started_room(90, ["bruno"], 1)
      assert state(pid).turn_deadline_at == ~U[2030-01-01 12:00:30Z]
    end

    test "D-6: when the next player is offline too, their turn gets its own 30 s, until lia's turn" do
      %{game: game, owner: owner, guest_ids: [bruno_id, caio_id], pid: pid} =
        started_room(nil, ["bruno", "caio"], 2)

      assert Core.get_current_player(state(pid)).id == bruno_id

      expire_turn!(game.id)
      assert Core.get_current_player(state(pid)).id == caio_id
      assert state(pid).turn_deadline_at == ~U[2030-01-01 12:01:00Z]

      expire_turn!(game.id)
      assert Core.get_current_player(state(pid)).id == owner.id
      assert state(pid).turn_deadline_at == nil
    end
  end

  describe "a screen closes or opens during the turn" do
    test "D-1: the player on turn who drops has 30 s left; DONE-3: back in time, they keep the turn with a full countdown" do
      %{game: game, guest_ids: [guest_id], screens: screens, pid: pid} =
        started_room(90, ["bruno"], 0)

      assert state(pid).turn_deadline_at == ~U[2030-01-01 12:01:30Z]

      advance_games_clock(10)
      :ok = drop_seated!(game.id, guest_id, Map.fetch!(screens, guest_id))
      assert state(pid).turn_deadline_at == ~U[2030-01-01 12:00:40Z]
      assert Repo.get!(Game, game.id).turn_deadline_at == ~U[2030-01-01 12:00:40Z]
      assert armed_turn_timer(pid) == %{deadline: ~U[2030-01-01 12:00:40Z], delay_ms: 30_000}

      advance_games_clock(5)
      _screen = return_seated!(game.id, guest_id)
      back = state(pid)
      assert Core.get_current_player(back).id == guest_id
      assert back.turn_deadline_at == ~U[2030-01-01 12:01:45Z]
      assert Enum.all?(back.game_players, fn {_i, gp} -> gp.lives == 6 end)
    end

    test "DONE-4: with every player offline the match waits; the first one back restarts the turn" do
      %{game: game, owner: owner, guest_ids: [guest_id], screens: screens, pid: pid} =
        started_room(90, ["bruno"], 0)

      :ok = drop_seated!(game.id, guest_id, Map.fetch!(screens, guest_id))
      assert state(pid).turn_deadline_at == ~U[2030-01-01 12:00:30Z]

      :ok = drop_seated!(game.id, owner.id, Map.fetch!(screens, owner.id))
      waiting = state(pid)
      assert waiting.turn_deadline_at == nil
      assert Repo.get!(Game, game.id).turn_deadline_at == nil

      set_games_clock(~U[2030-01-01 12:00:30Z])
      send(pid, {:turn_deadline, ~U[2030-01-01 12:00:30Z]})
      assert state(pid) == waiting
      assert GameServer.whereis(game.id) == pid

      set_games_clock(~U[2030-01-01 12:05:00Z])
      _screen = return_seated!(game.id, owner.id)
      restarted = state(pid)
      assert Core.get_current_player(restarted).id == guest_id
      assert restarted.turn_deadline_at == ~U[2030-01-01 12:05:30Z]
    end
  end

  describe "presence changed but its diff is still queued" do
    # :sys.suspend/1 holds the server: the deadline message goes in first, the presence diff
    # after it, so the server sees the deadline before the diff.
    test "D-4: a return already in Presence keeps the turn when the old deadline fires" do
      %{game: game, guest_ids: [guest_id], pid: pid} = started_room(nil, ["bruno"], 1)
      deadline = ~U[2030-01-01 12:00:30Z]
      set_games_clock(deadline)

      :ok = :sys.suspend(pid)
      send(pid, {:turn_deadline, deadline})
      _screen = track_screen!(game.id, guest_id)
      :ok = :sys.resume(pid)

      back = state(pid)
      assert Core.get_current_player(back).id == guest_id
      assert back.turn_deadline_at == nil
      assert missed_turn(back) == nil
    end

    test "D-1: a departure already in Presence makes the due turn an offline skip" do
      %{game: game, guest_ids: [guest_id], screens: screens, pid: pid} =
        started_room(90, ["bruno"], 0)

      deadline = ~U[2030-01-01 12:01:30Z]
      set_games_clock(deadline)

      :ok = :sys.suspend(pid)
      send(pid, {:turn_deadline, deadline})
      :ok = Presence.untrack(Map.fetch!(screens, guest_id), Presence.topic(game.id), guest_id)
      :ok = :sys.resume(pid)

      skipped = state(pid)
      assert field(missed_turn(skipped).payload, :player_id) == guest_id
      assert field(missed_turn(skipped).payload, :reason) == "offline"
    end

    test "D-4: the old deadline, delivered after the return was handled, is refused" do
      %{game: game, guest_ids: [guest_id], pid: pid} = started_room(nil, ["bruno"], 1)
      advance_games_clock(10)
      _screen = return_seated!(game.id, guest_id)
      back = state(pid)
      assert back.turn_deadline_at == nil

      set_games_clock(~U[2030-01-01 12:00:30Z])
      send(pid, {:turn_deadline, ~U[2030-01-01 12:00:30Z]})
      assert state(pid) == back
    end

    test "D-5 / D-7: the last screen closing during a timeout leaves the match waiting; the room does not stop" do
      %{game: game, owner: owner, screens: screens, pid: pid} = started_room(90, ["bruno"], 1)
      deadline = ~U[2030-01-01 12:00:30Z]
      set_games_clock(deadline)
      lia_screen = Map.fetch!(screens, owner.id)

      # Lia's screen closes after the server checked the seats, before it saves the skip.
      Race.after_query(pid, &(&1.source == "players"), fn ->
        :ok = Presence.untrack(lia_screen, Presence.topic(game.id), owner.id)
      end)

      send(pid, {:turn_deadline, deadline})
      waiting = state(pid)

      assert GameServer.whereis(game.id) == pid
      assert field(missed_turn(waiting).payload, :reason) == "offline"
      assert waiting.turn_deadline_at == nil
    end
  end

  describe "the room process restarts" do
    test "D-2: before the offline deadline, the reloaded room keeps it" do
      %{game: game, scope: scope, guest_ids: [guest_id], pid: pid} =
        started_room(nil, ["bruno"], 1)

      stop_and_wait(pid)

      advance_games_clock(10)
      assert {:ok, match} = Games.get_match_view(scope, game.id)
      assert match.current_player_id == guest_id

      reloaded = GameServer.whereis(game.id)
      assert state(reloaded).turn_deadline_at == ~U[2030-01-01 12:00:30Z]
      assert armed_turn_timer(reloaded) == %{deadline: ~U[2030-01-01 12:00:30Z], delay_ms: 20_000}
    end

    test "D-2: after the offline deadline, the reloaded room skips the turn at once" do
      %{game: game, scope: scope, owner: owner, guest_ids: [guest_id], pid: pid} =
        started_room(nil, ["bruno"], 1)

      stop_and_wait(pid)

      set_games_clock(~U[2030-01-01 12:01:00Z])
      assert {:ok, match} = Games.get_match_view(scope, game.id)
      assert match.current_player_id == owner.id

      skipped = state(GameServer.whereis(game.id))
      assert field(missed_turn(skipped).payload, :player_id) == guest_id
      assert field(missed_turn(skipped).payload, :reason) == "offline"
      assert skipped.turn_deadline_at == nil
    end

    test "D-12: a player who came back while no room process ran gets a full turn on reload" do
      %{game: game, scope: scope, guest_ids: [guest_id], pid: pid} =
        started_room(90, ["bruno"], 1)

      stop_and_wait(pid)
      _screen = track_screen!(game.id, guest_id)

      advance_games_clock(10)
      assert {:ok, _match} = Games.get_match_view(scope, game.id)

      reloaded = state(GameServer.whereis(game.id))
      assert Core.get_current_player(reloaded).id == guest_id
      assert reloaded.turn_deadline_at == ~U[2030-01-01 12:01:40Z]
    end

    test "D-5: a room reloaded with nobody online clears its saved deadline and keeps running" do
      %{game: game, scope: scope, owner: owner, screens: screens, pid: pid} =
        started_room(90, ["bruno"], 1)

      stop_and_wait(pid)
      :ok = Presence.untrack(Map.fetch!(screens, owner.id), Presence.topic(game.id), owner.id)
      assert Repo.get!(Game, game.id).turn_deadline_at == ~U[2030-01-01 12:00:30Z]

      advance_games_clock(10)
      assert {:ok, _match} = Games.get_match_view(scope, game.id)

      reloaded = GameServer.whereis(game.id)
      assert state(reloaded).turn_deadline_at == nil
      assert Repo.get!(Game, game.id).turn_deadline_at == nil
    end
  end
end
