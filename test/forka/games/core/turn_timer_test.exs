defmodule Forka.Games.Core.TurnTimerTest do
  use ExUnit.Case, async: true

  alias Forka.Games.Core
  alias Forka.Games.Core.GameLogic
  alias Forka.Games.Core.TurnTimer
  alias Forka.Games.Schemas.Word

  import Forka.TestHelpers, only: [build_games_player: 1]

  @now ~U[2030-01-01 12:00:00Z]
  @later ~U[2030-01-01 12:00:12Z]

  defp started_game(turn_seconds) do
    owner = build_games_player("Owner")
    p1 = build_games_player("Player 1")
    p2 = build_games_player("Player 2")
    game = Core.new(owner, "Sala", 4)
    {:ok, game} = Core.join_game(game, p1)
    {:ok, game} = Core.join_game(game, p2)

    game =
      Core.set_words(game, [
        Word.new("cat", "animals", "Meows"),
        Word.new("dog", "animals", "Barks"),
        Word.new("fox", "animals", "Clever"),
        Word.new("owl", "animals", "Hoots")
      ])

    lobby = %{game | turn_seconds: turn_seconds}
    {:ok, started} = Core.start_game(lobby, owner.id)
    %{lobby: lobby, started: started, p1: p1, p2: p2}
  end

  describe "limits/0 and default_seconds/0" do
    test "the owner picks 30, 60 or 90 seconds and a new room starts at 60" do
      assert TurnTimer.limits() == [30, 60, 90]
      assert TurnTimer.default_seconds() == 60
    end
  end

  describe "normalize_no_limit/1" do
    test "turns the no-limit inputs into nil and leaves every other value to the cast" do
      assert TurnTimer.normalize_no_limit(%{"turn_seconds" => ""}) == %{"turn_seconds" => nil}
      assert TurnTimer.normalize_no_limit(%{"turn_seconds" => "off"}) == %{"turn_seconds" => nil}
      assert TurnTimer.normalize_no_limit(%{turn_seconds: ""}) == %{turn_seconds: nil}
      assert TurnTimer.normalize_no_limit(%{"turn_seconds" => "30"}) == %{"turn_seconds" => "30"}

      assert TurnTimer.normalize_no_limit(%{"turn_seconds" => %{"x" => "1"}}) ==
               %{"turn_seconds" => %{"x" => "1"}}

      assert TurnTimer.normalize_no_limit(%{"name" => ""}) == %{"name" => ""}
    end
  end

  describe "deadline_from/2 and seconds_left/2" do
    test "a deadline is whole seconds after now, and the seconds left round up and stop at zero" do
      assert TurnTimer.deadline_from(~U[2030-01-01 12:00:00.700000Z], 30) ==
               ~U[2030-01-01 12:00:30Z]

      deadline = ~U[2030-01-01 12:00:30Z]
      assert TurnTimer.seconds_left(deadline, ~U[2030-01-01 12:00:00Z]) == 30
      assert TurnTimer.seconds_left(deadline, ~U[2030-01-01 12:00:20.300000Z]) == 10
      assert TurnTimer.seconds_left(deadline, ~U[2030-01-01 12:00:30Z]) == 0
      assert TurnTimer.seconds_left(deadline, ~U[2030-01-01 12:01:00Z]) == 0
      assert TurnTimer.seconds_left(nil, ~U[2030-01-01 12:00:00Z]) == nil
    end
  end

  describe "refresh_deadline/3" do
    test "starting a match with a limit opens the first turn's countdown" do
      %{lobby: lobby, started: started} = started_game(30)

      assert TurnTimer.refresh_deadline(lobby, started, @now).turn_deadline_at ==
               ~U[2030-01-01 12:00:30Z]
    end

    test "a room with no limit, or a game not in play, has no deadline" do
      %{lobby: lobby, started: started} = started_game(nil)
      assert TurnTimer.refresh_deadline(lobby, started, @now).turn_deadline_at == nil

      %{started: timed} = started_game(30)
      timed = %{timed | turn_deadline_at: ~U[2030-01-01 12:00:30Z]}

      assert TurnTimer.refresh_deadline(timed, %{timed | status: :finished}, @now).turn_deadline_at ==
               nil
    end

    test "a wrong guess passes the turn and the next player gets a new countdown" do
      %{started: started, p1: p1, p2: p2} = started_game(30)
      started = %{started | turn_deadline_at: ~U[2030-01-01 12:00:30Z]}
      {:ok, guessed} = Core.guess(started, p1.id, "z", @later)

      assert GameLogic.get_current_player(guessed).id == p2.id

      assert TurnTimer.refresh_deadline(started, guessed, @later).turn_deadline_at ==
               ~U[2030-01-01 12:00:42Z]
    end

    test "a right guess keeps the turn and restarts the countdown" do
      %{started: started, p1: p1} = started_game(30)
      started = %{started | turn_deadline_at: ~U[2030-01-01 12:00:30Z]}
      {:ok, guessed} = Core.guess(started, p1.id, "a", @later)

      assert GameLogic.get_current_player(guessed).id == p1.id

      assert TurnTimer.refresh_deadline(started, guessed, @later).turn_deadline_at ==
               ~U[2030-01-01 12:00:42Z]
    end

    test "a change that is not a move keeps the running countdown" do
      %{started: started, p2: p2} = started_game(30)
      started = %{started | turn_deadline_at: ~U[2030-01-01 12:00:30Z]}
      {:ok, gave_up} = Core.give_up_game(started, p2.id)

      assert TurnTimer.refresh_deadline(started, gave_up, @later).turn_deadline_at ==
               ~U[2030-01-01 12:00:30Z]
    end

    test "a playing match with a limit but no deadline gets a countdown on its next change" do
      %{started: started, p2: p2} = started_game(30)
      {:ok, gave_up} = Core.give_up_game(started, p2.id)

      assert TurnTimer.refresh_deadline(started, gave_up, @later).turn_deadline_at ==
               ~U[2030-01-01 12:00:42Z]
    end
  end

  describe "check/2" do
    test "says whether a turn's countdown is off, waiting, due, or has to start" do
      %{started: untimed} = started_game(nil)
      assert TurnTimer.check(untimed, @now) == :off

      %{lobby: lobby, started: started} = started_game(30)
      assert TurnTimer.check(lobby, @now) == :off

      assert {:start, with_deadline} = TurnTimer.check(started, @now)
      assert with_deadline.turn_deadline_at == ~U[2030-01-01 12:00:30Z]

      running = %{started | turn_deadline_at: ~U[2030-01-01 12:00:30Z]}
      assert TurnTimer.check(running, ~U[2030-01-01 12:00:10Z]) == {:wait, 20_000}
      assert TurnTimer.check(running, ~U[2030-01-01 12:00:30Z]) == :due
      assert TurnTimer.check(running, ~U[2030-01-01 12:05:00Z]) == :due
    end
  end
end
