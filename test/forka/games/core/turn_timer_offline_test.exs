defmodule Forka.Games.Core.TurnTimerOfflineTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Forka.Games.Core
  alias Forka.Games.Core.GameLogic
  alias Forka.Games.Core.TurnTimer
  alias Forka.Games.Schemas.Event
  alias Forka.Games.Schemas.Word

  import Forka.TestHelpers, only: [build_games_player: 1]

  @now ~U[2030-01-01 12:00:00Z]

  # Three seats in join order: Ana (seat 0, on turn at the start), Bia, Caio. The owner
  # runs the room but has no seat.
  defp started_game(turn_seconds) do
    owner = build_games_player("Owner")
    [p1, p2, p3] = Enum.map(["Ana", "Bia", "Caio"], &build_games_player/1)

    game =
      Enum.reduce([p1, p2, p3], Core.new(owner, "Sala", 4), fn player, acc ->
        {:ok, joined} = Core.join_game(acc, player)
        joined
      end)

    game =
      Core.set_words(
        game,
        for(text <- ~w(cat dog fox owl bee ant), do: Word.new(text, "animals", "Hint"))
      )

    lobby = %{game | turn_seconds: turn_seconds}
    {:ok, started} = Core.start_game(lobby, owner.id)
    %{lobby: lobby, started: started, p1: p1, p2: p2, p3: p3}
  end

  defp online(state, players), do: TurnTimer.put_offline(state, Enum.map(players, & &1.id))

  defp lives_and_scores(state),
    do: Map.new(state.game_players, fn {i, gp} -> {i, {gp.lives, gp.score}} end)

  describe "put_offline/2" do
    test "D-2: every seated player whose id is not online is offline; a new state has nobody offline" do
      %{started: started, p1: p1, p2: p2, p3: p3} = started_game(nil)

      assert started.offline_ids == MapSet.new()

      marked = TurnTimer.put_offline(started, [p1.id, Ecto.UUID.generate()])
      assert marked.offline_ids == MapSet.new([p2.id, p3.id])
      assert Core.put_offline_players(started, [p1.id]) == TurnTimer.put_offline(started, [p1.id])
    end
  end

  describe "offline_seconds/0, current_offline?/1 and all_offline?/1" do
    test "D-5: the countdown is 30 s; the player on turn and everyone offline are read from the set" do
      %{lobby: lobby, started: started, p1: p1, p2: p2, p3: p3} = started_game(nil)

      assert TurnTimer.offline_seconds() == 30
      refute TurnTimer.current_offline?(started)
      refute TurnTimer.all_offline?(started)

      ana_gone = online(started, [p2, p3])
      assert TurnTimer.current_offline?(ana_gone)
      refute TurnTimer.all_offline?(ana_gone)

      bia_gone = online(started, [p1, p3])
      refute TurnTimer.current_offline?(bia_gone)

      all_gone = online(started, [])
      assert TurnTimer.all_offline?(all_gone)
      refute TurnTimer.all_offline?(online(lobby, []))
      refute TurnTimer.current_offline?(online(lobby, []))
    end

    test "Q-1: only players who can take a turn keep the match going; one who gave up does not" do
      %{started: started, p2: p2, p3: p3} = started_game(nil)
      {:ok, caio_out} = GameLogic.give_up_game(started, p3.id)

      assert TurnTimer.all_offline?(online(caio_out, [p3]))
      refute TurnTimer.all_offline?(online(caio_out, [p2]))
    end
  end

  describe "refresh_deadline/3 when the turn starts" do
    test "DONE-5: with no limit, the offline player's turn gets a 30 s countdown" do
      %{lobby: lobby, started: started, p2: p2, p3: p3} = started_game(nil)

      assert TurnTimer.refresh_deadline(lobby, online(started, [p2, p3]), @now).turn_deadline_at ==
               ~U[2030-01-01 12:00:30Z]
    end

    test "D-3 / EDGE-01: with a limit, the shorter of the limit and 30 s wins" do
      for {seconds, expected} <- [
            {10, ~U[2030-01-01 12:00:10Z]},
            {30, ~U[2030-01-01 12:00:30Z]},
            {60, ~U[2030-01-01 12:00:30Z]},
            {90, ~U[2030-01-01 12:00:30Z]}
          ] do
        %{lobby: lobby, started: started, p2: p2, p3: p3} = started_game(seconds)

        assert TurnTimer.refresh_deadline(lobby, online(started, [p2, p3]), @now).turn_deadline_at ==
                 expected
      end
    end

    test "an online player on turn keeps the regular countdown, and none without a limit" do
      for {seconds, expected} <- [{90, ~U[2030-01-01 12:01:30Z]}, {nil, nil}] do
        %{lobby: lobby, started: started, p1: p1} = started_game(seconds)

        assert TurnTimer.refresh_deadline(lobby, online(started, [p1]), @now).turn_deadline_at ==
                 expected
      end
    end
  end

  describe "refresh_deadline/3 during the turn" do
    test "D-1: a player on turn who drops mid-turn has at most 30 s left, and staying away changes nothing" do
      %{started: started, p1: p1, p2: p2, p3: p3} = started_game(90)
      running = %{online(started, [p1, p2, p3]) | turn_deadline_at: ~U[2030-01-01 12:01:30Z]}
      at = ~U[2030-01-01 12:00:10Z]

      gone = TurnTimer.refresh_deadline(running, online(running, [p2, p3]), at)
      assert gone.turn_deadline_at == ~U[2030-01-01 12:00:40Z]

      assert TurnTimer.refresh_deadline(gone, gone, ~U[2030-01-01 12:00:20Z]).turn_deadline_at ==
               ~U[2030-01-01 12:00:40Z]

      short = %{running | turn_deadline_at: ~U[2030-01-01 12:00:20Z]}

      assert TurnTimer.refresh_deadline(short, online(short, [p2, p3]), at).turn_deadline_at ==
               ~U[2030-01-01 12:00:20Z]
    end

    test "DONE-3 / D-4: a player on turn who comes back gets a full turn, or no countdown with no limit" do
      for {seconds, expected} <- [{90, ~U[2030-01-01 12:01:40Z]}, {nil, nil}] do
        %{started: started, p1: p1, p2: p2, p3: p3} = started_game(seconds)
        away = %{online(started, [p2, p3]) | turn_deadline_at: ~U[2030-01-01 12:00:30Z]}
        back = online(away, [p1, p2, p3])

        refreshed = TurnTimer.refresh_deadline(away, back, ~U[2030-01-01 12:00:10Z])
        assert refreshed.turn_deadline_at == expected
        assert GameLogic.get_current_player(refreshed).id == p1.id
      end
    end
  end

  describe "refresh_deadline/3 with everyone offline" do
    test "DONE-4 / D-5: no countdown, even with a limit; the first one back restarts the turn" do
      %{started: started, p1: p1, p2: p2, p3: p3} = started_game(90)
      running = %{online(started, [p1, p2, p3]) | turn_deadline_at: ~U[2030-01-01 12:00:30Z]}

      waiting = TurnTimer.refresh_deadline(running, online(running, []), ~U[2030-01-01 12:00:05Z])
      assert waiting.turn_deadline_at == nil

      assert TurnTimer.refresh_deadline(waiting, waiting, ~U[2030-01-01 12:09:00Z]).turn_deadline_at ==
               nil

      at = ~U[2030-01-01 12:10:00Z]

      assert TurnTimer.refresh_deadline(waiting, online(waiting, [p2]), at).turn_deadline_at ==
               ~U[2030-01-01 12:10:30Z]

      assert TurnTimer.refresh_deadline(waiting, online(waiting, [p1]), at).turn_deadline_at ==
               ~U[2030-01-01 12:11:30Z]
    end
  end

  property "LAW-01: a new turn never ends later than its limit, never more than 30 s away while the player on turn is offline, and has no countdown with nobody online" do
    check all seconds <- member_of([nil, 10, 30, 60, 90]),
              online_mask <- list_of(boolean(), length: 3),
              elapsed <- integer(0..600) do
      %{lobby: lobby, started: started, p1: p1, p2: p2, p3: p3} = started_game(seconds)
      online_ids = for {player, true} <- Enum.zip([p1, p2, p3], online_mask), do: player.id
      now = DateTime.add(@now, elapsed, :second)

      deadline =
        TurnTimer.refresh_deadline(lobby, TurnTimer.put_offline(started, online_ids), now).turn_deadline_at

      cond do
        online_ids == [] -> assert deadline == nil
        p1.id not in online_ids -> assert DateTime.diff(deadline, now) == min(seconds || 30, 30)
        is_nil(seconds) -> assert deadline == nil
        true -> assert DateTime.diff(deadline, now) == seconds
      end
    end
  end

  describe "check/2 after a restart" do
    test "D-2: the offline player on turn gets 30 s, a saved offline deadline is kept, and nobody online clears it" do
      %{started: started, p1: p1, p2: p2, p3: p3} = started_game(nil)

      assert TurnTimer.check(online(started, [p1, p2, p3]), @now) == :off
      assert TurnTimer.check(online(started, []), @now) == :off

      away = online(started, [p2, p3])
      assert {:start, with_deadline} = TurnTimer.check(away, @now)
      assert with_deadline.turn_deadline_at == ~U[2030-01-01 12:00:30Z]

      saved = %{away | turn_deadline_at: ~U[2030-01-01 12:00:30Z]}
      assert TurnTimer.check(saved, ~U[2030-01-01 12:00:10Z]) == {:wait, 20_000}
      assert TurnTimer.check(saved, ~U[2030-01-01 12:00:30Z]) == :due

      assert {:start, cleared} = TurnTimer.check(online(saved, []), @now)
      assert cleared.turn_deadline_at == nil

      assert {:start, back} =
               TurnTimer.check(online(saved, [p1, p2, p3]), ~U[2030-01-01 12:00:10Z])

      assert back.turn_deadline_at == nil
    end

    test "D-3: a saved full turn shortens to 30 s when the player on turn is offline after the restart" do
      %{started: started, p2: p2, p3: p3} = started_game(90)
      saved = %{online(started, [p2, p3]) | turn_deadline_at: ~U[2030-01-01 12:01:30Z]}

      assert {:start, shortened} = TurnTimer.check(saved, ~U[2030-01-01 12:00:20Z])
      assert shortened.turn_deadline_at == ~U[2030-01-01 12:00:50Z]

      early = %{saved | turn_deadline_at: ~U[2030-01-01 12:00:30Z]}
      assert TurnTimer.check(early, ~U[2030-01-01 12:00:20Z]) == {:wait, 10_000}
    end

    test "D-12: an online player on turn whose running deadline is at most 30 s away gets a full turn; otherwise the saved deadline stands" do
      %{started: started, p1: p1, p2: p2, p3: p3} = started_game(90)
      back = online(started, [p1, p2, p3])
      at = ~U[2030-01-01 12:00:10Z]

      assert {:start, full} =
               TurnTimer.check(%{back | turn_deadline_at: ~U[2030-01-01 12:00:40Z]}, at)

      assert full.turn_deadline_at == ~U[2030-01-01 12:01:40Z]

      assert TurnTimer.check(%{back | turn_deadline_at: ~U[2030-01-01 12:00:41Z]}, at) ==
               {:wait, 31_000}

      assert TurnTimer.check(%{back | turn_deadline_at: ~U[2030-01-01 12:00:10Z]}, at) == :due

      %{started: thirty, p1: q1, p2: q2, p3: q3} = started_game(30)
      short = %{online(thirty, [q1, q2, q3]) | turn_deadline_at: ~U[2030-01-01 12:00:30Z]}
      assert TurnTimer.check(short, at) == {:wait, 20_000}
    end
  end

  describe "time_out_turn/3 for an offline player" do
    test "DONE-2: with no limit the offline player's turn passes, costs no rope or points, and says why" do
      %{started: started, p1: p1, p2: p2, p3: p3} = started_game(nil)
      deadline = ~U[2030-01-01 12:00:30Z]
      away = %{online(started, [p2, p3]) | turn_deadline_at: deadline}

      assert {:ok, skipped} = GameLogic.time_out_turn(away, deadline, deadline)
      assert GameLogic.get_current_player(skipped).id == p2.id
      assert lives_and_scores(skipped) == lives_and_scores(away)

      assert [%{type: :next_player_turn} = next, %{type: :turn_timed_out} = missed | _] =
               skipped.events

      assert missed.payload == %{player_id: p1.id, in_a_row: 0, reason: "offline"}
      assert next.payload == %{player_id: p2.id}
      assert missed.at == deadline
    end

    test "D-6: when the next player is offline too, their turn gets its own 30 s, until an online player's turn" do
      %{started: started, p2: p2, p3: p3} = started_game(nil)
      deadline = ~U[2030-01-01 12:00:30Z]
      away = %{online(started, [p3]) | turn_deadline_at: deadline}

      {:ok, skipped} = GameLogic.time_out_turn(away, deadline, deadline)
      bia_turn = TurnTimer.refresh_deadline(away, skipped, deadline)
      assert GameLogic.get_current_player(bia_turn).id == p2.id
      assert bia_turn.turn_deadline_at == ~U[2030-01-01 12:01:00Z]

      second = bia_turn.turn_deadline_at
      {:ok, skipped_again} = GameLogic.time_out_turn(bia_turn, second, second)
      caio_turn = TurnTimer.refresh_deadline(bia_turn, skipped_again, second)
      assert GameLogic.get_current_player(caio_turn).id == p3.id
      assert caio_turn.turn_deadline_at == nil
    end

    test "D-7: an offline skip keeps the missed-turn streak as it is, and starts it again after a pause" do
      %{started: started, p2: p2, p3: p3} = started_game(30)
      deadline = ~U[2030-01-01 12:00:30Z]

      streak_of = fn count ->
        %{
          online(started, [p2, p3])
          | tick: 7,
            turn_deadline_at: deadline,
            events: [
              %Event{
                type: :turn_timed_out,
                tick: 7,
                payload: %{"player_id" => p3.id, "in_a_row" => count}
              }
              | started.events
            ]
        }
      end

      {:ok, kept} = GameLogic.time_out_turn(streak_of.(4), deadline, deadline)
      assert TurnTimer.timeouts_in_a_row(kept) == 4

      {:ok, after_pause} = GameLogic.time_out_turn(streak_of.(60), deadline, deadline)
      assert TurnTimer.timeouts_in_a_row(after_pause) == 0
    end
  end
end
