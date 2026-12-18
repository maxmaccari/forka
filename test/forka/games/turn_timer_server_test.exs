defmodule Forka.Games.TurnTimerServerTest do
  use Forka.DataCase, async: false

  import Forka.TestHelpers

  alias Forka.Games
  alias Forka.Games.Core
  alias Forka.Games.Core.TurnTimer
  alias Forka.Games.GameServer
  alias Forka.Games.Schemas.Game
  alias Forka.Scope

  @moduletag :capture_log

  @words ~w(guarda-chuva vento nuvem trovão chuva neblina)

  setup do
    set_games_clock(~U[2030-01-01 12:00:00Z])
    :ok
  end

  # Owner lia; guests in `guest_names` order, then lia. guarda-chuva first, the first guest
  # on turn first. "z" misses, "a" hits.
  defp started_room(turn_seconds, guest_names \\ ["bruno"]) do
    owner = insert(:player, username: "lia")
    guests = Enum.map(guest_names, &insert(:player, username: &1))
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- Enum.take(@words, 2 * (length(guest_names) + 1)),
        do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Sala",
        max_players: 4,
        turn_seconds: turn_seconds,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    for guest <- guests, do: {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    _screens = track_seated!(game.id, [owner.id | Enum.map(guests, & &1.id)])

    fix_match_draw(
      player_order: Enum.map(guests, & &1.id) ++ [owner.id],
      word_order: Enum.take(@words, 2 * (length(guest_names) + 1))
    )

    :ok = Games.start_game(Scope.for_player(owner), game.id)
    on_exit(fn -> stop_room(game.id) end)

    %{
      game: game,
      owner: owner,
      guest: hd(guests),
      guests: guests,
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

  defp lives(game_state),
    do: Map.new(game_state.game_players, fn {_i, gp} -> {gp.player.id, gp.lives} end)

  describe "deadlines" do
    test "starting a match with a limit gives the first player a deadline and arms its timer" do
      %{pid: pid, game: game, guest: guest} = started_room(30)
      game_state = state(pid)

      assert game_state.turn_deadline_at == ~U[2030-01-01 12:00:30Z]
      assert Core.get_current_player(game_state).id == guest.id
      assert Repo.get!(Game, game.id).turn_deadline_at == ~U[2030-01-01 12:00:30Z]
      assert armed_turn_timer(pid) == %{deadline: ~U[2030-01-01 12:00:30Z], delay_ms: 30_000}
    end

    test "a right guess keeps the turn and starts a new countdown" do
      %{pid: pid, game: game, guest: guest} = started_room(30)
      advance_games_clock(10)

      :ok = Games.guess(Scope.for_player(guest), game.id, "a")
      game_state = state(pid)

      assert Core.get_current_player(game_state).id == guest.id
      assert game_state.turn_deadline_at == ~U[2030-01-01 12:00:40Z]
      assert armed_turn_timer(pid) == %{deadline: ~U[2030-01-01 12:00:40Z], delay_ms: 30_000}
    end

    test "a wrong guess passes the turn and the next player starts a full countdown" do
      %{pid: pid, game: game, guest: guest, owner: owner} = started_room(30)
      advance_games_clock(10)

      :ok = Games.guess(Scope.for_player(guest), game.id, "z")
      game_state = state(pid)

      assert Core.get_current_player(game_state).id == owner.id
      assert game_state.turn_deadline_at == ~U[2030-01-01 12:00:40Z]
    end

    test "a room with no limit never sets a deadline or arms a timer" do
      %{pid: pid, game: game, guest: guest} = started_room(nil)
      assert state(pid).turn_deadline_at == nil

      :ok = Games.guess(Scope.for_player(guest), game.id, "z")
      assert state(pid).turn_deadline_at == nil
      assert armed_turn_timer(pid) == nil
    end

    test "a deadline message before the countdown ends leaves the turn as it was" do
      %{pid: pid} = started_room(30)
      before = state(pid)

      send(pid, {:turn_deadline, ~U[2030-01-01 12:00:30Z]})
      assert state(pid) == before
    end
  end

  describe "timeouts" do
    test "when the countdown ends the turn passes to the next player with no rope lost" do
      %{pid: pid, game: game, owner: owner} = started_room(30)
      before = state(pid)

      assert expire_turn!(game.id) == ~U[2030-01-01 12:00:30Z]
      after_timeout = state(pid)

      assert Core.get_current_player(after_timeout).id == owner.id
      assert lives(after_timeout) == lives(before)
      assert after_timeout.turn_deadline_at == ~U[2030-01-01 12:01:00Z]

      new_events = Enum.filter(after_timeout.events, &(&1.tick == after_timeout.tick))

      assert Enum.map(new_events, & &1.type) |> Enum.sort() == [
               :next_player_turn,
               :turn_timed_out
             ]

      assert Enum.all?(new_events, &(&1.at == ~U[2030-01-01 12:00:30Z]))

      assert Repo.get!(Game, game.id).turn_deadline_at == ~U[2030-01-01 12:01:00Z]
      assert armed_turn_timer(pid) == %{deadline: ~U[2030-01-01 12:01:00Z], delay_ms: 30_000}
    end

    test "a deadline message that arrives early re-arms the timer for the time left" do
      %{pid: pid} = started_room(30)
      before = state(pid)
      advance_games_clock(10)

      send(pid, {:turn_deadline, ~U[2030-01-01 12:00:30Z]})

      assert state(pid) == before
      assert armed_turn_timer(pid) == %{deadline: ~U[2030-01-01 12:00:30Z], delay_ms: 20_000}
    end

    test "a deadline message for an earlier turn changes nothing and arms nothing" do
      %{pid: pid, game: game, guest: guest} = started_room(30)
      advance_games_clock(5)
      :ok = Games.guess(Scope.for_player(guest), game.id, "z")
      after_guess = state(pid)

      send(pid, {:turn_deadline, ~U[2030-01-01 12:00:30Z]})

      assert state(pid) == after_guess
      assert armed_turn_timer(pid) == %{deadline: ~U[2030-01-01 12:00:35Z], delay_ms: 30_000}
    end

    test "a guess after the deadline is refused, the turn times out once, and the late timer changes nothing" do
      %{pid: pid, game: game, guest: guest, owner: owner} = started_room(30)
      before = state(pid)
      set_games_clock(~U[2030-01-01 12:00:31Z])

      assert {:error, :turn_timed_out} = Games.guess(Scope.for_player(guest), game.id, "a")
      after_guess = state(pid)

      assert Core.get_current_player(after_guess).id == owner.id
      assert Enum.count(after_guess.events, &(&1.type == :turn_timed_out)) == 1
      refute Enum.any?(after_guess.events, &(&1.type == :player_guessed))
      assert after_guess.game_words == before.game_words
      assert lives(after_guess) == lives(before)
      assert after_guess.turn_deadline_at == ~U[2030-01-01 12:01:01Z]

      send(pid, {:turn_deadline, ~U[2030-01-01 12:00:30Z]})

      assert state(pid) == after_guess
      assert armed_turn_timer(pid) == %{deadline: ~U[2030-01-01 12:01:01Z], delay_ms: 30_000}
    end

    test "a room server that restarts after the deadline times the turn out at once and keeps the streak" do
      %{pid: pid, game: game, owner: owner, guest: guest} = started_room(30)
      expire_turn!(game.id)
      stop_and_wait(pid)

      set_games_clock(~U[2030-01-01 12:01:15Z])
      assert {:ok, match} = Games.get_match_view(Scope.for_player(owner), game.id)
      assert match.current_player_id == guest.id

      reloaded = state(GameServer.whereis(game.id))
      assert TurnTimer.timeouts_in_a_row(reloaded) == 2
      assert reloaded.turn_deadline_at == ~U[2030-01-01 12:01:45Z]
      assert Enum.all?(reloaded.game_players, fn {_i, gp} -> gp.lives == 6 end)
    end

    test "a room server that restarts before the deadline keeps the same deadline" do
      %{pid: pid, game: game, guest: guest} = started_room(30)
      stop_and_wait(pid)

      advance_games_clock(10)
      assert {:ok, match} = Games.get_match_view(Scope.for_player(guest), game.id)
      assert match.current_player_id == guest.id

      reloaded_pid = GameServer.whereis(game.id)
      assert state(reloaded_pid).turn_deadline_at == ~U[2030-01-01 12:00:30Z]

      assert armed_turn_timer(reloaded_pid) == %{
               deadline: ~U[2030-01-01 12:00:30Z],
               delay_ms: 20_000
             }
    end

    test "half an hour of missed turns pauses the countdown, stops the room, and the next visit starts a new countdown" do
      %{pid: pid, game: game, owner: owner} = started_room(90)
      for _miss <- 1..19, do: expire_turn!(game.id)

      ref = Process.monitor(pid)
      deadline = state(pid).turn_deadline_at
      set_games_clock(deadline)
      send(pid, {:turn_deadline, deadline})

      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
      paused_row = Repo.get!(Game, game.id)
      assert paused_row.status == :playing
      assert paused_row.turn_deadline_at == nil

      assert {:ok, _match} = Games.get_match_view(Scope.for_player(owner), game.id)
      resumed = state(GameServer.whereis(game.id))
      assert resumed.turn_deadline_at == DateTime.add(deadline, 90, :second)

      expire_turn!(game.id)
      assert TurnTimer.timeouts_in_a_row(state(GameServer.whereis(game.id))) == 1
    end
  end
end
