defmodule Forka.Games.Core.GameLogicTest do
  use ExUnit.Case, async: true
  use ExUnitProperties
  alias Forka.Games.Core
  alias Forka.Games.Core.{GameLogic, GameState}
  alias Forka.Games.Core.TurnTimer
  alias Forka.Games.Schemas.Event
  alias Forka.Games.Schemas.GamePlayer
  alias Forka.Games.Schemas.Player
  alias Forka.Games.Schemas.Word

  import Forka.Games.Core.Helpers
  import Forka.TestHelpers

  @tag audit_f06: true
  test "a surrender at the last position passes the turn to a surviving player", %{
    game_state: game,
    player1: first,
    player2: last
  } do
    assert {:ok, game} = GameLogic.guess(game, first.id, "z", ~U[2026-01-02 03:04:05Z])
    assert game.current_game_player_index == 1
    assert {:ok, game} = GameLogic.give_up_game(game, last.id)
    assert game.status == :playing
    assert game.current_game_player_index == 0
    assert GameLogic.get_current_player(game).id == first.id
    assert %{status: :dead, lives: 0} = game.game_players[1]
    assert [%{type: :next_player_turn}, %{type: :player_gave_up} | _] = game.events
  end

  @tag audit_f06: true
  test "reading and taking the turn wrap past a stored dead player", %{
    game_state: game,
    player1: first,
    player2: last
  } do
    game = %{
      game
      | current_game_player_index: 1,
        game_players: Map.update!(game.game_players, 1, &GamePlayer.give_up/1)
    }

    assert GameLogic.get_current_player(game) == first

    assert GameLogic.guess(game, last.id, "a", ~U[2026-01-02 03:04:05Z]) ==
             {:error, :not_player_turn}

    assert {:ok, game} = GameLogic.guess(game, first.id, "a", ~U[2026-01-02 03:04:05Z])
    assert game.current_game_player_index == 0
    assert game.game_players[0].score == 10
  end

  test "turn recovery and its accepted guess share a tick", %{game_state: game, player1: first} do
    game = %{
      game
      | current_game_player_index: 1,
        game_players: Map.update!(game.game_players, 1, &GamePlayer.give_up/1)
    }

    assert {:ok, recovered} = GameLogic.guess(game, first.id, "a", ~U[2026-01-02 03:04:05Z])

    assert Enum.map(Core.to_game_summary(recovered).last_events, & &1.type) ==
             [:player_scored, :player_guessed, :next_player_turn]
  end

  describe "time_out_turn/3" do
    @deadline ~U[2030-01-01 12:00:30Z]

    test "a missed turn passes to the next player, costs no rope or points, and both events carry the given time",
         %{game_state: game, player1: first, player2: second} do
      game = %{game | turn_seconds: 30, turn_deadline_at: @deadline}

      assert {:ok, timed_out} = GameLogic.time_out_turn(game, @deadline, @deadline)
      assert GameLogic.get_current_player(timed_out).id == second.id
      assert lives_and_scores(timed_out) == lives_and_scores(game)
      assert timed_out.tick == game.tick + 1

      assert [%{type: :next_player_turn} = next, %{type: :turn_timed_out} = missed | _] =
               timed_out.events

      assert missed.payload == %{player_id: first.id, in_a_row: 1}
      assert next.payload == %{player_id: second.id}
      assert missed.at == @deadline
      assert next.at == @deadline
      assert missed.tick == timed_out.tick
      assert next.tick == timed_out.tick
    end

    test "a countdown before its deadline is not due, and an old or missing deadline is stale",
         %{game_state: game} do
      game = %{game | turn_seconds: 30, turn_deadline_at: @deadline}

      assert GameLogic.time_out_turn(game, @deadline, ~U[2030-01-01 12:00:29Z]) ==
               {:error, :not_due}

      assert GameLogic.time_out_turn(game, ~U[2030-01-01 12:00:10Z], ~U[2030-01-01 12:01:00Z]) ==
               {:error, :stale}

      assert GameLogic.time_out_turn(%{game | turn_deadline_at: nil}, @deadline, @deadline) ==
               {:error, :stale}

      assert GameLogic.time_out_turn(game, nil, @deadline) == {:error, :stale}

      assert GameLogic.time_out_turn(%{game | status: :finished}, @deadline, @deadline) ==
               {:error, :stale}
    end

    test "missed turns count in a row, a move resets the count, and a loaded count is read",
         %{game_state: game, player1: first} do
      game = %{game | turn_seconds: 30, turn_deadline_at: @deadline}
      {:ok, timed_out} = GameLogic.time_out_turn(game, @deadline, @deadline)
      assert TurnTimer.timeouts_in_a_row(timed_out) == 1

      next_deadline = ~U[2030-01-01 12:01:00Z]
      again = %{timed_out | turn_deadline_at: next_deadline}
      {:ok, twice} = GameLogic.time_out_turn(again, next_deadline, next_deadline)
      assert TurnTimer.timeouts_in_a_row(twice) == 2

      on_turn = GameLogic.get_current_player(twice)
      {:ok, guessed} = GameLogic.guess(twice, on_turn.id, "z", next_deadline)
      assert TurnTimer.timeouts_in_a_row(guessed) == 0

      loaded = %{
        game
        | tick: 7,
          events: [
            %Event{
              type: :turn_timed_out,
              tick: 7,
              payload: %{"player_id" => first.id, "in_a_row" => 4}
            }
          ]
      }

      assert TurnTimer.timeouts_in_a_row(loaded) == 4
    end

    property "missed turns never take rope or points and leave the turn with a player still in",
             %{game_state: game} do
      check all misses <- integer(1..12), seconds <- member_of([30, 60, 90]) do
        start = %{game | turn_seconds: seconds, turn_deadline_at: @deadline}

        final =
          Enum.reduce(1..misses, start, fn _miss, state ->
            {:ok, timed_out} =
              GameLogic.time_out_turn(state, state.turn_deadline_at, state.turn_deadline_at)

            %{
              timed_out
              | turn_deadline_at: DateTime.add(state.turn_deadline_at, seconds, :second)
            }
          end)

        assert lives_and_scores(final) == lives_and_scores(start)
        assert final.status == :playing
        assert %GamePlayer{status: :alive} = final.game_players[final.current_game_player_index]
      end
    end

    test "half an hour of missed turns in a row pauses the countdown, and the next missed turn counts from one",
         %{game_state: game} do
      assert TurnTimer.abandon_after(30) == 60
      assert TurnTimer.abandon_after(60) == 30
      assert TurnTimer.abandon_after(90) == 20

      start = %{game | turn_seconds: 90, turn_deadline_at: @deadline}

      paused =
        Enum.reduce(1..20, start, fn n, state ->
          deadline = state.turn_deadline_at
          assert {:ok, timed_out} = GameLogic.time_out_turn(state, deadline, deadline)
          assert TurnTimer.timeouts_in_a_row(timed_out) == n
          TurnTimer.refresh_deadline(state, timed_out, deadline)
        end)

      assert paused.turn_deadline_at == nil
      assert TurnTimer.pause_point?(paused)
      assert paused.status == :playing
      assert lives_and_scores(paused) == lives_and_scores(start)

      resume_at = ~U[2030-01-01 13:00:00Z]
      assert {:start, resumed} = TurnTimer.check(paused, resume_at)
      assert resumed.turn_deadline_at == ~U[2030-01-01 13:01:30Z]

      assert TurnTimer.refresh_deadline(paused, resumed, resume_at).turn_deadline_at ==
               ~U[2030-01-01 13:01:30Z]

      assert {:ok, again} =
               GameLogic.time_out_turn(
                 resumed,
                 resumed.turn_deadline_at,
                 resumed.turn_deadline_at
               )

      assert TurnTimer.timeouts_in_a_row(again) == 1
      refute TurnTimer.pause_point?(again)
    end
  end

  describe "guess_in_time/5" do
    test "a guess before the deadline is an ordinary guess", %{game_state: game, player1: first} do
      game = %{game | turn_seconds: 30, turn_deadline_at: @deadline}

      assert {:ok, guessed} =
               GameLogic.guess_in_time(game, first.id, "a", nil, ~U[2030-01-01 12:00:29Z])

      assert Enum.any?(guessed.events, &(&1.type == :player_guessed and &1.tick == guessed.tick))
    end

    test "a guess after the deadline ends the turn once and stays refused when the same player gets the next turn",
         %{game_state: game, player1: first, player2: second} do
      {:ok, alone} = GameLogic.give_up_game(game, second.id)
      alone = %{alone | turn_seconds: 30, turn_deadline_at: @deadline}
      late = ~U[2030-01-01 12:00:31Z]

      assert {:timed_out, timed_out} = GameLogic.guess_in_time(alone, first.id, "a", nil, late)
      assert GameLogic.get_current_player(timed_out).id == first.id
      assert Enum.count(timed_out.events, &(&1.type == :turn_timed_out)) == 1

      refute Enum.any?(
               timed_out.events,
               &(&1.type == :player_guessed and &1.tick == timed_out.tick)
             )

      assert timed_out.game_words == alone.game_words

      saved = TurnTimer.refresh_deadline(alone, timed_out, late)
      assert saved.turn_deadline_at == ~U[2030-01-01 12:01:01Z]
      assert GameLogic.time_out_turn(saved, @deadline, late) == {:error, :stale}
    end

    test "a room with no limit, or no deadline, guesses as before", %{
      game_state: game,
      player1: first
    } do
      assert {:ok, _guessed} =
               GameLogic.guess_in_time(game, first.id, "a", nil, ~U[2030-01-01 13:00:00Z])
    end

    test "a guess from someone who is not in the match is refused after the deadline and changes nothing",
         %{game_state: game} do
      game = %{game | turn_seconds: 30, turn_deadline_at: @deadline}
      outsider = build_games_player("Outsider")
      late = ~U[2030-01-01 12:00:31Z]

      assert GameLogic.guess_in_time(game, outsider.id, "a", nil, late) ==
               {:error, :not_a_participant}

      assert GameLogic.guess_in_time(game, outsider.id, "a", nil, ~U[2030-01-01 12:00:29Z]) ==
               {:error, :not_a_participant}
    end
  end

  defp lives_and_scores(state),
    do: Map.new(state.game_players, fn {i, gp} -> {i, {gp.lives, gp.score, gp.status}} end)

  setup do
    # Create owner
    owner = build_games_player("Owner")

    # Create players
    player1 = build_games_player("Player 1")
    player2 = build_games_player("Player 2")

    # Create words
    word1 = Word.new("cat", "animals", "Meows")
    word2 = Word.new("dog", "animals", "Barks")
    word3 = Word.new("fox", "animals", "Clever")
    word4 = Word.new("owl", "animals", "Hoots")

    # Create a game
    game = Core.new(owner, "Test Game", 4)
    {:ok, game_with_player1} = Core.join_game(game, player1)
    {:ok, game_with_players} = Core.join_game(game_with_player1, player2)
    game_with_words = Core.set_words(game_with_players, [word1, word2, word3, word4])
    {:ok, initialized_game} = Core.start_game(game_with_words, owner.id)

    {:ok,
     game_state: initialized_game, player1: player1, player2: player2, word1: word1, word2: word2}
  end

  describe "get_current_player/1" do
    test "returns the current player", %{game_state: game, player1: player1} do
      assert %Player{id: player_id} = Core.get_current_player(game)
      assert player_id == player1.id
    end

    test "returns the next alive player if the current player is dead", %{
      game_state: game,
      player1: player1,
      player2: player2
    } do
      # Mark player1 as dead
      game_with_dead_player1 = %{
        game
        | game_players: %{
            0 => %GamePlayer{player: player1, status: :dead},
            1 => %GamePlayer{player: player2, status: :alive}
          },
          current_game_player_index: 0
      }

      # Get the current player, which should now be player2
      assert %Player{id: player_id} = Core.get_current_player(game_with_dead_player1)
      assert player_id == player2.id
    end

    test "returns error when no current player", %{game_state: game} do
      game_without_players = %{game | game_players: %{}, current_game_player_index: nil}
      assert Core.get_current_player(game_without_players) == nil
    end
  end

  describe "give_up_game/2" do
    test "makes player give up successfully", %{game_state: game, player1: player} do
      {:ok, updated_game} = GameLogic.give_up_game(game, player.id)

      assert updated_game.tick == game.tick + 1

      assert_last_events(updated_game, [
        %{type: :next_player_turn},
        %{type: :player_gave_up, payload: %{player_id: player.id}}
      ])

      {_idx, game_player} = find_game_player_by_id(updated_game, player.id)
      assert game_player.status == :dead
      assert game_player.lives == 0
    end

    test "moves to next alive player when player gives up", %{
      game_state: initialized_game,
      player1: player1,
      player2: player2
    } do
      # Player 1 gives up
      {:ok, updated_game} = GameLogic.give_up_game(initialized_game, player1.id)

      # Check that the current player is now Player 2
      assert %Player{id: current_player_id} = GameLogic.get_current_player(updated_game)
      assert current_player_id == player2.id

      assert_last_events(updated_game, [
        %{type: :next_player_turn, payload: %{player_id: current_player_id}},
        %{type: :player_gave_up, payload: %{player_id: player1.id}}
      ])
    end

    test "game is over when all players give up", %{
      game_state: game_state,
      player1: player1,
      player2: player2
    } do
      # Player 1 gives up
      {:ok, game_after_p1} = GameLogic.give_up_game(game_state, player1.id)

      # Game should still be playing with one player left
      assert game_after_p1.status == :playing

      # Player 2 gives up
      {:ok, game_after_p2} = GameLogic.give_up_game(game_after_p1, player2.id)

      # Game should now be over since all players gave up
      assert game_after_p2.status == :game_over

      # Both players should be marked as dead
      {_, player1_state} = find_game_player_by_id(game_after_p2, player1.id)
      {_, player2_state} = find_game_player_by_id(game_after_p2, player2.id)
      assert player1_state.status == :dead
      assert player2_state.status == :dead

      # Current player and word indices should be nil in game over state
      assert game_after_p2.current_game_player_index == nil
      assert game_after_p2.current_game_word_index == nil

      assert_last_events(game_after_p2, [
        %{type: :game_over},
        %{type: :player_gave_up, payload: %{player_id: player2.id}}
      ])
    end

    test "returns {:error, :not_a_participant} when non-member tries to give up in playing or lobby",
         %{game_state: game} do
      unknown_player = build_games_player("Unknown")
      assert {:error, :not_a_participant} = GameLogic.give_up_game(game, unknown_player.id)

      lobby_game = %{game | status: :lobby}
      assert {:error, :not_a_participant} = GameLogic.give_up_game(lobby_game, unknown_player.id)
    end

    test "returns {:error, :game_not_playing} when seated member tries to give up outside playing",
         %{game_state: game, player1: player1} do
      for status <- [:lobby, :finished, :game_over] do
        assert {:error, :game_not_playing} =
                 GameLogic.give_up_game(%{game | status: status}, player1.id)
      end
    end

    test "returns error when game is archived", %{game_state: game, player1: player1} do
      # Set game status to archived
      archived_game = %{game | status: :archived}

      # Try to give up in an archived game
      assert {:error, :game_archived} = GameLogic.give_up_game(archived_game, player1.id)
    end

    test "preserves score, leaves turn alone for non-current player, and refuses already-out player in playing and all-out",
         %{game_state: game, player1: player1, player2: player2} do
      # Player 1 scores 10 on "cat", then misses so turn passes to Player 2
      {:ok, game} = GameLogic.guess(game, player1.id, "c", ~U[2026-01-02 03:04:05Z])
      {:ok, game} = GameLogic.guess(game, player1.id, "z", ~U[2026-01-02 03:04:05Z])
      assert GameLogic.get_current_player(game).id == player2.id

      # Non-current Player 1 gives up -> score locked at 10, turn stays on Player 2
      {:ok, after_p1} = GameLogic.give_up_game(game, player1.id)
      {_idx, p1_state} = find_game_player_by_id(after_p1, player1.id)
      assert p1_state.status == :dead
      assert p1_state.lives == 0
      assert p1_state.score == 10
      assert GameLogic.get_current_player(after_p1).id == player2.id
      assert_last_events(after_p1, [%{type: :player_gave_up, payload: %{player_id: player1.id}}])

      # Repeat give-up by already-dead Player 1 while match is still :playing is refused
      assert {:error, :player_already_out} = GameLogic.give_up_game(after_p1, player1.id)

      # Last remaining player (Player 2) gives up -> :game_over; repeat by either dead seat
      # still returns :player_already_out
      {:ok, ended} = GameLogic.give_up_game(after_p1, player2.id)
      assert ended.status == :game_over
      assert {:error, :player_already_out} = GameLogic.give_up_game(ended, player2.id)
      assert {:error, :player_already_out} = GameLogic.give_up_game(ended, player1.id)

      # Outsider and archived precedence stay intact
      outsider = build_games_player("Outsider")
      assert {:error, :not_a_participant} = GameLogic.give_up_game(ended, outsider.id)

      assert {:error, :game_archived} =
               GameLogic.give_up_game(%{ended | status: :archived}, player2.id)
    end

    test "player can give up while out for the current word", %{
      game_state: game,
      player1: p1,
      player2: p2
    } do
      # P1 scores 10 ('c'), then takes 6 misses -> :out_for_word
      assert {:ok, game} = GameLogic.guess(game, p1.id, "c", ~U[2026-01-02 03:04:05Z])

      game =
        Enum.reduce(
          [
            {p1.id, "z"},
            {p2.id, "x"},
            {p1.id, "v"},
            {p2.id, "b"},
            {p1.id, "n"},
            {p2.id, "m"},
            {p1.id, "q"},
            {p2.id, "w"},
            {p1.id, "e"},
            {p2.id, "r"},
            {p1.id, "y"}
          ],
          game,
          fn {pid, l}, s ->
            {:ok, next} = GameLogic.guess(s, pid, l, ~U[2026-01-02 03:04:05Z])
            next
          end
        )

      assert %{status: :out_for_word, lives: 0, score: 10} = game.game_players[0]
      assert {:ok, after_give_up} = GameLogic.give_up_game(game, p1.id)
      assert %{status: :dead, lives: 0, score: 10} = after_give_up.game_players[0]
      assert after_give_up.status == :playing
      assert after_give_up.current_game_player_index == 1
      assert GameLogic.give_up_game(after_give_up, p1.id) == {:error, :player_already_out}
    end

    test "last active give-up ends word unsolved when others sit out", %{
      game_state: game,
      player1: p1,
      player2: p2
    } do
      # P1 takes 6 misses -> :out_for_word, P2 is last active on word 0 and gives up
      game =
        Enum.reduce(
          [
            {p1.id, "z"},
            {p2.id, "x"},
            {p1.id, "v"},
            {p2.id, "b"},
            {p1.id, "n"},
            {p2.id, "m"},
            {p1.id, "q"},
            {p2.id, "w"},
            {p1.id, "e"},
            {p2.id, "r"},
            {p1.id, "y"}
          ],
          game,
          fn {pid, l}, s ->
            {:ok, next} = GameLogic.guess(s, pid, l, ~U[2026-01-02 03:04:05Z])
            next
          end
        )

      assert {:ok, next_word} = GameLogic.give_up_game(game, p2.id)
      assert next_word.status == :playing
      assert next_word.current_game_word_index == 1
      assert next_word.current_game_player_index == 0
      assert %{status: :alive, lives: 6} = next_word.game_players[0]
      assert %{status: :dead, lives: 0} = next_word.game_players[1]

      # If P1 now also gives up, nobody remains -> :game_over
      assert {:ok, game_over} = GameLogic.give_up_game(next_word, p1.id)
      assert game_over.status == :game_over
    end
  end

  describe "guess/3" do
    test "returns error when not player's turn", %{game_state: game_state, player2: player2} do
      # Player 2 tries to guess but it's player 1's turn
      assert {:error, :not_player_turn} =
               GameLogic.guess(game_state, player2.id, "a", ~U[2026-01-02 03:04:05Z])
    end

    test "returns {:error, :not_a_participant} when non-member tries to guess in playing or lobby",
         %{game_state: game_state} do
      outsider = build_games_player("Outsider")

      assert {:error, :not_a_participant} =
               GameLogic.guess(game_state, outsider.id, "a", ~U[2026-01-02 03:04:05Z])

      lobby_game = %{game_state | status: :lobby}

      assert {:error, :not_a_participant} =
               GameLogic.guess(lobby_game, outsider.id, "a", ~U[2026-01-02 03:04:05Z])
    end

    test "processes correct guess successfully", %{game_state: game_state, player1: player1} do
      # Player 1 guesses 'c' in 'cat'
      assert {:ok, updated_game} =
               GameLogic.guess(game_state, player1.id, "c", ~U[2026-01-02 03:04:05Z])

      # Check that the guess was recorded
      current_word = get_current_game_word(updated_game)

      assert Enum.any?(current_word.guesses, fn guess ->
               guess.letter == "c" && guess.correct? == true
             end)

      # Player should get points for correct guess
      game_player = get_current_game_player(updated_game)
      assert game_player.score > 0

      # Check if correct guess was processed correctly
      [guess] = current_word.guesses

      # Check that the events were generated correctly
      assert_last_events(updated_game, [
        %{type: :player_scored, payload: %{player_id: player1.id}},
        %{
          type: :player_guessed,
          payload: %{player_id: player1.id, letter: guess.letter, correct?: guess.correct?}
        }
      ])
    end

    test "processes incorrect guess successfully", %{game_state: game_state, player1: player1} do
      # Player 1 guesses 'z' which is not in 'cat'
      assert {:ok, updated_game} =
               GameLogic.guess(game_state, player1.id, "z", ~U[2026-01-02 03:04:05Z])

      # Check that the guess was recorded
      current_word = get_current_game_word(updated_game)

      assert Enum.any?(current_word.guesses, fn guess ->
               guess.letter == "z" && guess.correct? == false
             end)

      # Player should lose a life
      player = get_player_by_id(updated_game, player1.id)
      assert player.lives == 5

      # Turn should move to next player
      current_player = get_current_game_player(updated_game)
      refute current_player.player.id == player1.id

      # Check that the events were generated correctly
      assert_last_events(updated_game, [
        %{type: :next_player_turn, payload: %{player_id: current_player.player.id}},
        %{type: :player_lost_life, payload: %{player_id: player1.id}},
        %{type: :player_guessed, payload: %{player_id: player1.id, letter: "z", correct?: false}}
      ])
    end

    test "returns error for already guessed letter", %{game_state: game_state, player1: player1} do
      # Player 1 guesses 'c'
      {:ok, updated_game} = GameLogic.guess(game_state, player1.id, "c", ~U[2026-01-02 03:04:05Z])

      # Player 1 tries to guess 'c' again
      assert {:error, :letter_already_guessed} =
               GameLogic.guess(updated_game, player1.id, "c", ~U[2026-01-02 03:04:05Z])
    end

    test "returns error when game is not in playing status", %{
      game_state: game_state,
      player1: player1
    } do
      # Set game status to finished
      game_state = %{game_state | status: :finished}

      assert {:error, :game_not_playing} =
               GameLogic.guess(game_state, player1.id, "a", ~U[2026-01-02 03:04:05Z])

      # Set game status to game_over
      game_state = %{game_state | status: :game_over}

      assert {:error, :game_not_playing} =
               GameLogic.guess(game_state, player1.id, "a", ~U[2026-01-02 03:04:05Z])
    end

    test "returns error when game is archived", %{game_state: game_state, player1: player1} do
      # Set game status to archived
      archived_game = %{game_state | status: :archived}

      # Try to make a guess in an archived game
      assert {:error, :game_archived} =
               GameLogic.guess(archived_game, player1.id, "a", ~U[2026-01-02 03:04:05Z])
    end
  end

  describe "game completion scenarios" do
    test "a guess for a word that already closed is refused and changes nothing" do
      owner = build_games_player("lia")
      p1 = build_games_player("bruno")
      p2 = build_games_player("caio")

      words = [
        Word.new("sol", "Clima", nil, "pt"),
        Word.new("mar", "Clima", nil, "pt"),
        Word.new("lua", "Clima", nil, "pt"),
        Word.new("céu", "Clima", nil, "pt")
      ]

      {:ok, game} = Core.new(owner, "Sala", 4) |> Core.join_game(p1)
      {:ok, game} = Core.join_game(game, p2)

      {:ok, game} =
        game
        |> Core.set_words(words)
        |> Core.shuffle_players([p1.id, p2.id])
        |> Core.start_game(owner.id)

      # Word 1 is current: naming it is accepted, naming another word is refused
      {:ok, game} = GameLogic.guess(game, p1.id, "s", 1, ~U[2026-01-02 03:04:05Z])

      assert {:error, :word_changed} =
               GameLogic.guess(game, p1.id, "o", 2, ~U[2026-01-02 03:04:05Z])

      {:ok, game} = GameLogic.guess(game, p1.id, "o", 1, ~U[2026-01-02 03:04:05Z])

      # p1 closes "sol" (10 + 10 + 10 + 30 bonus = 60); p2 opens word 2
      {:ok, completed} = GameLogic.guess(game, p1.id, "l", 1, ~U[2026-01-02 03:04:05Z])
      assert completed.current_game_word_index == 1
      assert get_player_by_id(completed, p1.id).score == 60
      assert GameLogic.get_current_player(completed).id == p2.id

      # A letter sent for word 1 after it closed is refused, even though "m" is in word 2
      assert {:error, :word_changed} =
               GameLogic.guess(completed, p1.id, "m", 1, ~U[2026-01-02 03:04:05Z])

      # The same letter for the current word counts normally for the new opener (p2)
      {:ok, on_word_2} = GameLogic.guess(completed, p2.id, "m", 2, ~U[2026-01-02 03:04:05Z])
      assert get_player_by_id(on_word_2, p2.id).score == 10

      # guess/4 (no word number) keeps working as before
      {:ok, plain} = GameLogic.guess(completed, p2.id, "m", ~U[2026-01-02 03:04:05Z])
      assert get_player_by_id(plain, p2.id).score == 10
    end

    test "word_completed records bonus, renewed rope, and next opener" do
      owner = build_games_player("lia")
      p1 = build_games_player("bruno")
      p2 = build_games_player("caio")

      words = [
        Word.new("guarda-chuva", "Clima", nil, "pt"),
        Word.new("vento", "Clima", nil, "pt"),
        Word.new("nuvem", "Clima", nil, "pt"),
        Word.new("trovão", "Clima", nil, "pt")
      ]

      {:ok, game} = Core.new(owner, "Sala", 4) |> Core.join_game(p1)
      {:ok, game} = Core.join_game(game, p2)

      {:ok, game} =
        game
        |> Core.set_words(words)
        |> Core.shuffle_players([p1.id, p2.id])
        |> Core.start_game(owner.id)

      # Wear p1's rope down to 4 lives (2 misses alternating with p2)
      {:ok, game} = GameLogic.guess(game, p1.id, "z", ~U[2026-01-02 03:04:05Z])
      {:ok, game} = GameLogic.guess(game, p2.id, "x", ~U[2026-01-02 03:04:05Z])
      {:ok, game} = GameLogic.guess(game, p1.id, "w", ~U[2026-01-02 03:04:05Z])
      {:ok, game} = GameLogic.guess(game, p2.id, "y", ~U[2026-01-02 03:04:05Z])
      assert get_player_by_id(game, p1.id).lives == 4

      # Reveal all letters of "guarda-chuva" except "a" (which occurs 3 times)
      game =
        Enum.reduce(~w(g u r d c h v), game, fn letter, acc ->
          {:ok, next} = GameLogic.guess(acc, p1.id, letter, ~U[2026-01-02 03:04:05Z])
          next
        end)

      score_before = get_player_by_id(game, p1.id).score
      assert score_before == 80

      # Closing guess "a": 3 occurrences (+30) + 11-letter bonus (+110) = +140 -> 220 total, rope renewed to 6
      {:ok, completed} = GameLogic.guess(game, p1.id, "a", ~U[2026-01-02 03:04:05Z])

      closer = get_player_by_id(completed, p1.id)
      assert closer.score == 220
      assert closer.lives == 6
      assert closer.status == :alive
      assert completed.current_game_word_index == 1
      assert GameLogic.get_current_player(completed).id == p2.id

      tick_events = Enum.filter(completed.events, &(&1.tick == completed.tick))
      completed_event = Enum.find(tick_events, &(&1.type == :word_completed))
      scored_event = Enum.find(tick_events, &(&1.type == :player_scored))

      assert scored_event.payload == %{player_id: p1.id, score: 140}

      assert completed_event.payload == %{
               player_id: p1.id,
               word: "guarda-chuva",
               category: "Clima",
               letter: "a",
               letter_count: 11,
               letter_points: 30,
               bonus_points: 110,
               total_points: 140,
               next_player_id: p2.id,
               tries_restored: %{}
             }

      assert Enum.find(tick_events, &(&1.type == :moved_to_next_word)).payload == %{
               opener_id: p2.id,
               opener_index: 1
             }
    end

    test "final word completion emits breakdown and finishes the match" do
      owner = build_games_player("lia")
      p1 = build_games_player("bruno")
      p2 = build_games_player("caio")

      words = [
        Word.new("sol", "Clima", nil, "pt"),
        Word.new("mar", "Clima", nil, "pt"),
        Word.new("lua", "Clima", nil, "pt"),
        Word.new("céu", "Clima", nil, "pt")
      ]

      {:ok, game} = Core.new(owner, "Sala", 4) |> Core.join_game(p1)
      {:ok, game} = Core.join_game(game, p2)

      {:ok, game} =
        game
        |> Core.set_words(words)
        |> Core.shuffle_players([p1.id, p2.id])
        |> Core.start_game(owner.id)

      # Finish words 1..3 (rotating openers p1 -> p2 -> p1)
      # and leave word 4 ("céu") one letter ("e") from complete on p2
      word_guesses =
        Enum.map(~w(s o l), &{p1.id, &1}) ++
          Enum.map(~w(m a r), &{p2.id, &1}) ++
          Enum.map(~w(l u a), &{p1.id, &1}) ++
          Enum.map(~w(c u), &{p2.id, &1})

      game =
        Enum.reduce(word_guesses, game, fn {pid, letter}, acc ->
          {:ok, next} = GameLogic.guess(acc, pid, letter, ~U[2026-01-02 03:04:05Z])
          next
        end)

      {:ok, finished} = GameLogic.guess(game, p2.id, "e", ~U[2026-01-02 03:04:05Z])

      assert finished.status == :finished
      tick_events = Enum.filter(finished.events, &(&1.tick == finished.tick))
      completed_event = Enum.find(tick_events, &(&1.type == :word_completed))

      assert completed_event.payload == %{
               player_id: p2.id,
               word: "céu",
               category: "Clima",
               letter: "e",
               letter_count: 3,
               letter_points: 10,
               bonus_points: 30,
               total_points: 40,
               next_player_id: nil,
               tries_restored: %{}
             }

      assert Enum.any?(tick_events, &(&1.type == :game_finished))
      refute Enum.any?(tick_events, &(&1.type == :moved_to_next_word))
    end

    property "closing any playable word always satisfies letter_points + bonus_points == total_points and heals rope to 6" do
      check all letters <-
                  list_of(member_of(~w(a b c d e f g h i l m n o p r s t u)),
                    min_length: 2,
                    max_length: 12
                  ) do
        word_text = Enum.join(letters)
        unique_letters = Enum.uniq(letters)
        {prefix, [final_letter]} = Enum.split(unique_letters, length(unique_letters) - 1)

        owner = build_games_player("lia")
        p1 = build_games_player("bruno")
        p2 = build_games_player("caio")

        words = [
          Word.new(word_text, "Prop", nil, "pt"),
          Word.new("zxq", "Prop", nil, "pt"),
          Word.new("vwy", "Prop", nil, "pt"),
          Word.new("jkp", "Prop", nil, "pt")
        ]

        {:ok, game} = Core.new(owner, "Prop", 4) |> Core.join_game(p1)
        {:ok, game} = Core.join_game(game, p2)

        {:ok, game} =
          game
          |> Core.set_words(words)
          |> Core.shuffle_players([p1.id, p2.id])
          |> Core.start_game(owner.id)

        # One miss each so p1 is at 5 lives before closing
        {:ok, game} = GameLogic.guess(game, p1.id, "z", ~U[2026-01-02 03:04:05Z])
        {:ok, game} = GameLogic.guess(game, p2.id, "x", ~U[2026-01-02 03:04:05Z])

        game =
          Enum.reduce(prefix, game, fn letter, acc ->
            {:ok, next} = GameLogic.guess(acc, p1.id, letter, ~U[2026-01-02 03:04:05Z])
            next
          end)

        {:ok, completed} = GameLogic.guess(game, p1.id, final_letter, ~U[2026-01-02 03:04:05Z])
        tick_events = Enum.filter(completed.events, &(&1.tick == completed.tick))
        completed_event = Enum.find(tick_events, &(&1.type == :word_completed))

        %{letter_points: lp, bonus_points: bp, total_points: tp, letter_count: lc} =
          completed_event.payload

        assert lc == String.length(word_text)
        assert bp == lc * 10
        assert lp == Enum.count(letters, &(&1 == final_letter)) * 10
        assert lp + bp == tp
        assert get_player_by_id(completed, p1.id).lives == 6
      end
    end

    test "player completes a word and moves to next word", %{
      game_state: game_state,
      player1: player1,
      player2: player2
    } do
      # Player 1 guesses all letters in 'cat'
      {:ok, game_after_c} = GameLogic.guess(game_state, player1.id, "c", ~U[2026-01-02 03:04:05Z])

      {:ok, game_after_a} =
        GameLogic.guess(game_after_c, player1.id, "a", ~U[2026-01-02 03:04:05Z])

      {:ok, game_after_t} =
        GameLogic.guess(game_after_a, player1.id, "t", ~U[2026-01-02 03:04:05Z])

      # Check that we moved to the next word and rotated opener to player 2
      assert game_after_t.current_game_word_index == 1
      assert GameLogic.get_current_player(game_after_t).id == player2.id

      # Player should get bonus points for completing the word
      player = get_player_by_id(game_after_t, player1.id)
      # Base points plus completion bonus
      assert player.score > 30

      # Player's lives should be reset
      assert player.lives == 6

      # Check that the events were pushed correctly
      assert_last_events(game_after_t, [
        %{type: :player_guessed},
        %{type: :player_scored},
        %{type: :word_completed, payload: %{player_id: player1.id, next_player_id: player2.id}},
        %{type: :moved_to_next_word, payload: %{opener_id: player2.id, opener_index: 1}},
        %{type: :next_player_turn, payload: %{player_id: player2.id}}
      ])
    end

    test "player wins the game by completing all words", %{
      game_state: game_state,
      player1: player1,
      player2: player2
    } do
      game_state = %{game_state | game_words: Map.take(game_state.game_words, [0, 1])}

      # Complete first word 'cat' (opened by player1)
      {:ok, game_after_c} = GameLogic.guess(game_state, player1.id, "c", ~U[2026-01-02 03:04:05Z])

      {:ok, game_after_a} =
        GameLogic.guess(game_after_c, player1.id, "a", ~U[2026-01-02 03:04:05Z])

      {:ok, game_after_t} =
        GameLogic.guess(game_after_a, player1.id, "t", ~U[2026-01-02 03:04:05Z])

      # Complete second word 'dog' (opened by player2)
      {:ok, game_after_d} =
        GameLogic.guess(game_after_t, player2.id, "d", ~U[2026-01-02 03:04:05Z])

      {:ok, game_after_o} =
        GameLogic.guess(game_after_d, player2.id, "o", ~U[2026-01-02 03:04:05Z])

      {:ok, game_after_g} =
        GameLogic.guess(game_after_o, player2.id, "g", ~U[2026-01-02 03:04:05Z])

      # Game should be finished
      assert game_after_g.status == :finished

      # Check that the game finished event was pushed
      assert_last_events(game_after_g, [
        %{type: :player_guessed},
        %{type: :player_scored},
        %{type: :word_completed},
        %{type: :game_finished}
      ])

      # Verify the final state
      assert game_after_g.current_game_word_index == 1
      assert game_after_g.current_game_player_index == 1

      # Check players' final scores
      assert get_player_by_id(game_after_g, player1.id).score == 60
      assert get_player_by_id(game_after_g, player2.id).score == 60
    end

    @tag audit_f07: true
    test "the sixth miss eliminates a player and the survivor can win", %{
      game_state: game,
      player1: survivor,
      player2: eliminated
    } do
      game = %{game | game_words: Map.take(game.game_words, [0, 1])}

      guesses = [
        {survivor.id, "z"},
        {eliminated.id, "x"},
        {survivor.id, "v"},
        {eliminated.id, "b"},
        {survivor.id, "n"},
        {eliminated.id, "m"},
        {survivor.id, "q"},
        {eliminated.id, "w"},
        {survivor.id, "e"},
        {eliminated.id, "r"},
        {survivor.id, "c"},
        {survivor.id, "a"},
        {survivor.id, "t"}
      ]

      game =
        Enum.reduce(guesses, game, fn {player_id, letter}, state ->
          assert {:ok, updated} =
                   GameLogic.guess(state, player_id, letter, ~U[2026-01-02 03:04:05Z])

          updated
        end)

      assert %{status: :alive, lives: 1} = game.game_players[1]
      assert {:ok, game} = GameLogic.guess(game, eliminated.id, "y", ~U[2026-01-02 03:04:05Z])
      assert %{status: :out_for_word, lives: 0} = game.game_players[1]
      assert game.status == :playing
      assert game.current_game_player_index == 0
      assert [%{type: :next_player_turn}, %{type: :player_out_for_word} | _] = game.events

      assert {:ok, game} = GameLogic.guess(game, survivor.id, "d", ~U[2026-01-02 03:04:05Z])
      assert {:ok, game} = GameLogic.guess(game, survivor.id, "o", ~U[2026-01-02 03:04:05Z])
      assert {:ok, game} = GameLogic.guess(game, survivor.id, "g", ~U[2026-01-02 03:04:05Z])
      assert game.status == :finished
      assert game.game_players[0].score == 120
      assert game.game_players[1].score == 0
    end

    test "sixth miss sits out word and returns on next word", %{
      game_state: game,
      player1: p1,
      player2: p2
    } do
      p3 = build_games_player("Player 3")
      game = %{game | game_players: Map.put(game.game_players, 2, GamePlayer.new(p3))}

      # P1 scores 20 on word 1 ("cat"), then P1 misses 6 times (P2 misses 5, P3 misses 5)
      assert {:ok, game} = GameLogic.guess(game, p1.id, "c", ~U[2026-01-02 03:04:05Z])
      assert {:ok, game} = GameLogic.guess(game, p1.id, "a", ~U[2026-01-02 03:04:05Z])

      misses = [
        {p1.id, "z"},
        {p2.id, "x"},
        {p3.id, "v"},
        {p1.id, "b"},
        {p2.id, "n"},
        {p3.id, "m"},
        {p1.id, "q"},
        {p2.id, "w"},
        {p3.id, "e"},
        {p1.id, "r"},
        {p2.id, "y"},
        {p3.id, "u"},
        {p1.id, "i"},
        {p2.id, "o"},
        {p3.id, "p"},
        {p1.id, "d"}
      ]

      game =
        Enum.reduce(misses, game, fn {pid, letter}, state ->
          assert {:ok, updated} = GameLogic.guess(state, pid, letter, ~U[2026-01-02 03:04:05Z])
          updated
        end)

      assert %{status: :out_for_word, lives: 0, score: 20} = game.game_players[0]
      assert %{status: :alive, lives: 1, score: 0} = game.game_players[1]
      assert %{status: :alive, lives: 1, score: 0} = game.game_players[2]
      assert game.current_game_player_index == 1

      assert GameLogic.guess(game, p1.id, "t", ~U[2026-01-02 03:04:05Z]) ==
               {:error, :not_player_turn}

      assert [%{type: :next_player_turn}, %{type: :player_out_for_word} | _] = game.events

      # P2 closes word 1 ("t") -> P2 heals to 6, P1 returns to :alive with 6 tries and 20 pts,
      # P3 (still :alive) keeps 1 life untouched (D-04)
      assert {:ok, game} = GameLogic.guess(game, p2.id, "t", ~U[2026-01-02 03:04:05Z])
      assert game.status == :playing
      assert game.current_game_word_index == 1
      assert game.current_game_player_index == 1
      assert %{status: :alive, lives: 6, score: 20} = game.game_players[0]
      assert %{status: :alive, lives: 6, score: 40} = game.game_players[1]
      assert %{status: :alive, lives: 1, score: 0} = game.game_players[2]

      # P2 misses, P3 misses (out for word 2), turn returns to P1 who scores on word 2 ("dog")
      assert {:ok, game} = GameLogic.guess(game, p2.id, "z", ~U[2026-01-02 03:04:05Z])
      assert {:ok, game} = GameLogic.guess(game, p3.id, "x", ~U[2026-01-02 03:04:05Z])
      assert %{status: :out_for_word, lives: 0} = game.game_players[2]
      assert game.current_game_player_index == 0
      assert {:ok, game} = GameLogic.guess(game, p1.id, "d", ~U[2026-01-02 03:04:05Z])
      assert game.game_players[0].score == 30
    end

    test "all ropes out ends word unsolved and advances next word", %{
      game_state: game,
      player1: first,
      player2: second
    } do
      # First scores 20 ('c', 'a') on word 0 ("cat"), then both take 6 misses -> word 0 unsolved
      assert {:ok, game} = GameLogic.guess(game, first.id, "c", ~U[2026-01-02 03:04:05Z])
      assert {:ok, game} = GameLogic.guess(game, first.id, "a", ~U[2026-01-02 03:04:05Z])

      guesses = [
        {first.id, "z"},
        {second.id, "x"},
        {first.id, "v"},
        {second.id, "b"},
        {first.id, "n"},
        {second.id, "m"},
        {first.id, "q"},
        {second.id, "w"},
        {first.id, "e"},
        {second.id, "r"},
        {first.id, "y"},
        {second.id, "u"}
      ]

      game =
        Enum.reduce(guesses, game, fn {player_id, letter}, state ->
          assert {:ok, updated} =
                   GameLogic.guess(state, player_id, letter, ~U[2026-01-02 03:04:05Z])

          updated
        end)

      assert game.status == :playing
      assert game.current_game_word_index == 1
      # Word 1 opener was first (seat 0), so word 2 opens with second (seat 1)
      assert game.current_game_player_index == 1
      assert game.current_word_opener_index == 1
      assert %{status: :alive, lives: 6, score: 20} = game.game_players[0]
      assert %{status: :alive, lives: 6, score: 0} = game.game_players[1]
      assert game.game_words[0].finished_by_id == nil

      assert [
               %{type: :next_player_turn, payload: %{player_id: second_id}},
               %{type: :moved_to_next_word, payload: %{opener_id: opener_id, opener_index: 1}},
               %{
                 type: :word_unsolved,
                 payload: %{word: "cat", category: "animals", next_player_id: next_id}
               },
               %{type: :player_out_for_word},
               %{type: :player_guessed}
               | _
             ] = game.events

      assert second_id == second.id
      assert opener_id == second.id
      assert next_id == second.id

      # Both players can score on word 1 ("dog")
      assert {:ok, game} = GameLogic.guess(game, second.id, "d", ~U[2026-01-02 03:04:05Z])
      assert game.game_players[1].score == 10
    end

    test "all ropes out on final word finishes the match", %{
      game_state: game,
      player1: first,
      player2: second
    } do
      # Single-word match: cut to word 0 ("cat") after start_game
      game = %{game | game_words: Map.take(game.game_words, [0])}
      assert {:ok, game} = GameLogic.guess(game, first.id, "c", ~U[2026-01-02 03:04:05Z])

      guesses = [
        {first.id, "z"},
        {second.id, "x"},
        {first.id, "v"},
        {second.id, "b"},
        {first.id, "n"},
        {second.id, "m"},
        {first.id, "q"},
        {second.id, "w"},
        {first.id, "e"},
        {second.id, "r"},
        {first.id, "y"},
        {second.id, "u"}
      ]

      game =
        Enum.reduce(guesses, game, fn {player_id, letter}, state ->
          assert {:ok, updated} =
                   GameLogic.guess(state, player_id, letter, ~U[2026-01-02 03:04:05Z])

          updated
        end)

      assert game.status == :finished
      assert %{status: :out_for_word, lives: 0, score: 10} = game.game_players[0]
      assert %{status: :out_for_word, lives: 0, score: 0} = game.game_players[1]

      assert [
               %{type: :game_finished},
               %{
                 type: :word_unsolved,
                 payload: %{word: "cat", category: "animals", next_player_id: nil}
               },
               %{type: :player_out_for_word},
               %{type: :player_guessed}
               | _
             ] = game.events
    end

    test "next word starter after unsolved word follows seat order", %{
      game_state: game,
      player1: p1,
      player2: p2
    } do
      # 3 seats: [p1 (0), p2 (1), p3 (2)]. P2 gives up (:dead). Word 1 opener was p1 (seat 0).
      # P1 and P3 both take 6 misses -> next non-gave-up seat after opener p1 (0) is p3 (2).
      p3 = build_games_player("Player 3")
      game = %{game | game_players: Map.put(game.game_players, 2, GamePlayer.new(p3))}
      {:ok, game} = GameLogic.give_up_game(game, p2.id)

      guesses = [
        {p1.id, "z"},
        {p3.id, "x"},
        {p1.id, "v"},
        {p3.id, "b"},
        {p1.id, "n"},
        {p3.id, "m"},
        {p1.id, "q"},
        {p3.id, "w"},
        {p1.id, "e"},
        {p3.id, "r"},
        {p1.id, "y"},
        {p3.id, "u"}
      ]

      game =
        Enum.reduce(guesses, game, fn {pid, letter}, state ->
          assert {:ok, updated} = GameLogic.guess(state, pid, letter, ~U[2026-01-02 03:04:05Z])
          updated
        end)

      assert game.status == :playing
      assert game.current_game_word_index == 1
      assert game.current_game_player_index == 2
      assert game.current_word_opener_index == 2
      assert %{status: :alive, lives: 6} = game.game_players[0]
      assert %{status: :dead, lives: 0} = game.game_players[1]
      assert %{status: :alive, lives: 6} = game.game_players[2]
    end

    property "unsolved words never break match completion (property)" do
      check all outcomes <-
                  StreamData.list_of(StreamData.member_of([:solve, :unsolved]),
                    min_length: 2,
                    max_length: 4
                  ) do
        owner = build_games_player("Owner")
        p1 = build_games_player("P1")
        p2 = build_games_player("P2")

        # 4 distinct playable words all solved by ~w(c a t) so Core.start_game/2 passes validation
        words = [
          Word.new("cat", "animals", "Hint 1"),
          Word.new("act", "animals", "Hint 2"),
          Word.new("tac", "animals", "Hint 3"),
          Word.new("cata", "animals", "Hint 4")
        ]

        {:ok, state} = Core.new(owner, "Prop", 4) |> Core.join_game(p1)
        {:ok, state} = Core.join_game(state, p2)
        {:ok, state} = state |> Core.set_words(words) |> Core.start_game(owner.id)

        # Trim to the generated outcome length after start_game
        indices = Enum.to_list(0..(length(outcomes) - 1))
        state = %{state | game_words: Map.take(state.game_words, indices)}

        final =
          Enum.reduce(outcomes, state, fn outcome, acc ->
            case outcome do
              :solve ->
                actor = GameLogic.get_current_player(acc)

                Enum.reduce(~w(c a t), acc, fn l, s ->
                  {:ok, next} = GameLogic.guess(s, actor.id, l, ~U[2026-01-02 03:04:05Z])
                  next
                end)

              :unsolved ->
                Enum.reduce(~w(z x v b n m q w e r y u), acc, fn l, s ->
                  actor = GameLogic.get_current_player(s)
                  {:ok, next} = GameLogic.guess(s, actor.id, l, ~U[2026-01-02 03:04:05Z])
                  next
                end)
            end
          end)

        assert final.status == :finished
      end
    end
  end

  describe "edge cases" do
    test "player automatically skipped when dead", %{
      game_state: game_state,
      player1: player1,
      player2: player2
    } do
      player_index = game_state.current_game_player_index
      game_player = Map.get(game_state.game_players, player_index)
      dead_player = %{game_player | status: :dead, lives: 0}

      game_with_dead_player = %{
        game_state
        | game_players: Map.put(game_state.game_players, player_index, dead_player)
      }

      # Try to guess with player 1 (who is now dead)
      {:error, :not_player_turn} =
        GameLogic.guess(game_with_dead_player, player1.id, "a", ~U[2026-01-02 03:04:05Z])

      # Try to guess with player 2
      assert {:ok, _game_} =
               GameLogic.guess(game_with_dead_player, player2.id, "a", ~U[2026-01-02 03:04:05Z])
    end
  end

  describe "word opener rotation" do
    test "opener rotates across solved words and wraps to seat one" do
      owner = build_games_player("lia")
      p1 = build_games_player("bruno")
      p2 = build_games_player("caio")

      words = [
        Word.new("sol", "Clima", nil, "pt"),
        Word.new("mar", "Clima", nil, "pt"),
        Word.new("lua", "Clima", nil, "pt"),
        Word.new("céu", "Clima", nil, "pt")
      ]

      {:ok, game} = Core.new(owner, "Sala", 4) |> Core.join_game(p1)
      {:ok, game} = Core.join_game(game, p2)

      {:ok, game} =
        game
        |> Core.set_words(words)
        |> Core.shuffle_players([p1.id, p2.id])
        |> Core.start_game(owner.id)

      # Word 1 opened by seat 0 (p1); p1 takes 1 miss then closes word 1
      assert GameLogic.get_current_player(game).id == p1.id
      assert game.current_word_opener_index == 0
      {:ok, game} = GameLogic.guess(game, p1.id, "z", ~U[2026-01-02 03:04:05Z])
      {:ok, game} = GameLogic.guess(game, p2.id, "x", ~U[2026-01-02 03:04:05Z])
      {:ok, game} = GameLogic.guess(game, p1.id, "s", ~U[2026-01-02 03:04:05Z])
      {:ok, game} = GameLogic.guess(game, p1.id, "o", ~U[2026-01-02 03:04:05Z])
      {:ok, after_w1} = GameLogic.guess(game, p1.id, "l", ~U[2026-01-02 03:04:05Z])

      # Closer p1 gets bonus (+60 total) and healed rope (6), while p2 opens word 2
      assert get_player_by_id(after_w1, p1.id).score == 60
      assert get_player_by_id(after_w1, p1.id).lives == 6
      assert after_w1.current_game_word_index == 1
      assert after_w1.current_game_player_index == 1
      assert after_w1.current_word_opener_index == 1
      assert GameLogic.get_current_player(after_w1).id == p2.id

      w1_events = Enum.filter(after_w1.events, &(&1.tick == after_w1.tick))
      assert Enum.find(w1_events, &(&1.type == :word_completed)).payload.next_player_id == p2.id

      assert Enum.find(w1_events, &(&1.type == :moved_to_next_word)).payload == %{
               opener_id: p2.id,
               opener_index: 1
             }

      assert Enum.find(w1_events, &(&1.type == :next_player_turn)).payload == %{player_id: p2.id}

      # Word 2 closed by p2 -> wraps round so p1 opens word 3
      {:ok, s} = GameLogic.guess(after_w1, p2.id, "m", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = GameLogic.guess(s, p2.id, "a", ~U[2026-01-02 03:04:05Z])
      {:ok, after_w2} = GameLogic.guess(s, p2.id, "r", ~U[2026-01-02 03:04:05Z])

      assert after_w2.current_game_word_index == 2
      assert after_w2.current_game_player_index == 0
      assert after_w2.current_word_opener_index == 0
      assert GameLogic.get_current_player(after_w2).id == p1.id

      w2_events = Enum.filter(after_w2.events, &(&1.tick == after_w2.tick))

      assert Enum.find(w2_events, &(&1.type == :moved_to_next_word)).payload == %{
               opener_id: p1.id,
               opener_index: 0
             }

      # Word 3 closed by p1 -> p2 opens final word 4 -> final word finishes with next_player_id: nil
      {:ok, s} = GameLogic.guess(after_w2, p1.id, "l", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = GameLogic.guess(s, p1.id, "u", ~U[2026-01-02 03:04:05Z])
      {:ok, after_w3} = GameLogic.guess(s, p1.id, "a", ~U[2026-01-02 03:04:05Z])
      assert GameLogic.get_current_player(after_w3).id == p2.id

      {:ok, s} = GameLogic.guess(after_w3, p2.id, "c", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = GameLogic.guess(s, p2.id, "e", ~U[2026-01-02 03:04:05Z])
      {:ok, finished} = GameLogic.guess(s, p2.id, "u", ~U[2026-01-02 03:04:05Z])
      assert finished.status == :finished

      w4_events = Enum.filter(finished.events, &(&1.tick == finished.tick))
      assert Enum.find(w4_events, &(&1.type == :word_completed)).payload.next_player_id == nil
      refute Enum.any?(w4_events, &(&1.type == :moved_to_next_word))
    end

    test "same winning guess and timestamp give identical turn event" do
      owner = build_games_player("lia")
      p1 = build_games_player("bruno")
      p2 = build_games_player("caio")

      words = for text <- ~w(sol mar lua céu), do: Word.new(text, "Clima", nil, "pt")

      {:ok, game} = Core.new(owner, "Sala", 4) |> Core.join_game(p1)
      {:ok, game} = Core.join_game(game, p2)

      {:ok, game} =
        game
        |> Core.set_words(words)
        |> Core.shuffle_players([p1.id, p2.id])
        |> Core.start_game(owner.id)

      {:ok, game} = GameLogic.guess(game, p1.id, "s", ~U[2026-01-02 03:04:05Z])
      {:ok, before_solve} = GameLogic.guess(game, p1.id, "o", ~U[2026-01-02 03:04:05Z])

      given_at = ~U[2026-01-02 03:04:10Z]
      {:ok, first} = GameLogic.guess(before_solve, p1.id, "l", nil, given_at)
      {:ok, second} = GameLogic.guess(before_solve, p1.id, "l", nil, given_at)

      turn1 = Enum.find(first.events, &(&1.tick == first.tick and &1.type == :next_player_turn))

      turn2 =
        Enum.find(second.events, &(&1.tick == second.tick and &1.type == :next_player_turn))

      assert turn1.at == given_at
      assert turn1 == turn2
    end

    test "opener skips gave-up player and alternates remaining seats" do
      owner = build_games_player("lia")
      p1 = build_games_player("bruno")
      p2 = build_games_player("caio")
      p3 = build_games_player("duda")

      words = for text <- ~w(sol mar lua céu paz luz), do: Word.new(text, "Clima", nil, "pt")

      {:ok, game} = Core.new(owner, "Sala", 4) |> Core.join_game(p1)
      {:ok, game} = Core.join_game(game, p2)
      {:ok, game} = Core.join_game(game, p3)

      {:ok, game} =
        game
        |> Core.set_words(words)
        |> Core.shuffle_players([p1.id, p2.id, p3.id])
        |> Core.start_game(owner.id)

      # p2 gives up on word 1 (opened by p1); p1 closes word 1 -> p3 opens word 2 (skipping p2)
      {:ok, game} = GameLogic.give_up_game(game, p2.id)
      {:ok, game} = GameLogic.guess(game, p1.id, "s", ~U[2026-01-02 03:04:05Z])
      {:ok, game} = GameLogic.guess(game, p1.id, "o", ~U[2026-01-02 03:04:05Z])
      {:ok, w2} = GameLogic.guess(game, p1.id, "l", ~U[2026-01-02 03:04:05Z])
      assert w2.current_game_player_index == 2
      assert w2.current_word_opener_index == 2
      assert GameLogic.get_current_player(w2).id == p3.id

      # p3 closes word 2 -> wraps past seat 2 to p1 (seat 0), NOT p3 again
      {:ok, game} = GameLogic.guess(w2, p3.id, "m", ~U[2026-01-02 03:04:05Z])
      {:ok, game} = GameLogic.guess(game, p3.id, "a", ~U[2026-01-02 03:04:05Z])
      {:ok, w3} = GameLogic.guess(game, p3.id, "r", ~U[2026-01-02 03:04:05Z])
      assert w3.current_game_player_index == 0
      assert w3.current_word_opener_index == 0
      assert GameLogic.get_current_player(w3).id == p1.id

      # p1 closes word 3 -> skips :dead p2 again -> p3 opens word 4
      {:ok, game} = GameLogic.guess(w3, p1.id, "l", ~U[2026-01-02 03:04:05Z])
      {:ok, game} = GameLogic.guess(game, p1.id, "u", ~U[2026-01-02 03:04:05Z])
      {:ok, w4} = GameLogic.guess(game, p1.id, "a", ~U[2026-01-02 03:04:05Z])
      assert w4.current_game_player_index == 2
      assert GameLogic.get_current_player(w4).id == p3.id
    end

    test "sat-out player is skipped as opener in 3-player match" do
      owner = build_games_player("owner")
      ana = build_games_player("ana")
      hugo = build_games_player("hugo")
      caio = build_games_player("caio")

      words = for text <- ~w(sol mar lua céu paz luz), do: Word.new(text, "Clima", nil, "pt")

      {:ok, game} = Core.new(owner, "Sala", 4) |> Core.join_game(ana)
      {:ok, game} = Core.join_game(game, hugo)
      {:ok, game} = Core.join_game(game, caio)

      {:ok, w1} =
        game
        |> Core.set_words(words)
        |> Core.shuffle_players([ana.id, hugo.id, caio.id])
        |> Core.start_game(owner.id)

      # Word 1 ("sol", opener ana): ana closes -> word 2 ("mar") opens with hugo
      {:ok, s} = GameLogic.guess(w1, ana.id, "s", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = GameLogic.guess(s, ana.id, "o", ~U[2026-01-02 03:04:05Z])
      {:ok, w2} = GameLogic.guess(s, ana.id, "l", ~U[2026-01-02 03:04:05Z])

      # Word 2 ("mar", opener hugo): hugo misses 1, caio misses 1, ana closes -> word 3 ("lua") opens with caio
      {:ok, s} = GameLogic.guess(w2, hugo.id, "z", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = GameLogic.guess(s, caio.id, "x", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = GameLogic.guess(s, ana.id, "m", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = GameLogic.guess(s, ana.id, "a", ~U[2026-01-02 03:04:05Z])
      {:ok, w3} = GameLogic.guess(s, ana.id, "r", ~U[2026-01-02 03:04:05Z])

      # Word 3 ("lua", opener caio): caio sits out, ana heals to 6, hugo stays at 1 -> word 4 ("céu") opens with ana
      w3_misses = [
        {caio.id, "z"},
        {ana.id, "x"},
        {hugo.id, "v"},
        {caio.id, "b"},
        {ana.id, "n"},
        {hugo.id, "m"},
        {caio.id, "q"},
        {ana.id, "w"},
        {hugo.id, "e"},
        {caio.id, "r"},
        {ana.id, "y"},
        {hugo.id, "i"},
        {caio.id, "p"}
      ]

      s =
        Enum.reduce(w3_misses, w3, fn {pid, l}, acc ->
          {:ok, next} = GameLogic.guess(acc, pid, l, ~U[2026-01-02 03:04:05Z])
          next
        end)

      {:ok, s} = GameLogic.guess(s, ana.id, "l", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = GameLogic.guess(s, ana.id, "u", ~U[2026-01-02 03:04:05Z])
      {:ok, w4} = GameLogic.guess(s, ana.id, "a", ~U[2026-01-02 03:04:05Z])
      assert GameLogic.get_current_player(w4).id == ana.id
      assert %{status: :alive, lives: 1} = w4.game_players[1]

      # Word 4 ("céu", opener ana): ana misses 1 (:alive), hugo misses 1 (:out_for_word), caio closes word 4
      {:ok, s} = GameLogic.guess(w4, ana.id, "z", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = GameLogic.guess(s, hugo.id, "x", ~U[2026-01-02 03:04:05Z])
      assert %{status: :out_for_word, lives: 0} = s.game_players[1]

      {:ok, s} = GameLogic.guess(s, caio.id, "c", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = GameLogic.guess(s, caio.id, "e", ~U[2026-01-02 03:04:05Z])
      {:ok, w5} = GameLogic.guess(s, caio.id, "u", ~U[2026-01-02 03:04:05Z])

      # Word 5 ("paz") skips sat-out hugo and opens with caio; hugo returns with fresh 6-try rope
      assert w5.current_game_word_index == 4
      assert w5.current_game_player_index == 2
      assert w5.current_word_opener_index == 2
      assert GameLogic.get_current_player(w5).id == caio.id
      assert %{status: :alive, lives: 6} = w5.game_players[1]

      w5_completed =
        Enum.find(w5.events, &(&1.tick == w5.tick and &1.type == :word_completed))

      assert w5_completed.payload.next_player_id == caio.id

      # Word 5 ("paz", opener caio): caio closes -> word 6 ("luz") opens with ana
      {:ok, s} = GameLogic.guess(w5, caio.id, "p", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = GameLogic.guess(s, caio.id, "a", ~U[2026-01-02 03:04:05Z])
      {:ok, w6} = GameLogic.guess(s, caio.id, "z", ~U[2026-01-02 03:04:05Z])

      assert w6.current_game_word_index == 5
      assert w6.current_game_player_index == 0
      assert w6.current_word_opener_index == 0
      assert GameLogic.get_current_player(w6).id == ana.id
    end

    test "two-player next opener sat out keeps current opener" do
      owner = build_games_player("owner")
      ana = build_games_player("ana")
      hugo = build_games_player("hugo")

      words = for text <- ~w(sol mar lua céu), do: Word.new(text, "Clima", nil, "pt")

      {:ok, game} = Core.new(owner, "Sala", 4) |> Core.join_game(ana)
      {:ok, game} = Core.join_game(game, hugo)

      {:ok, w1} =
        game
        |> Core.set_words(words)
        |> Core.shuffle_players([ana.id, hugo.id])
        |> Core.start_game(owner.id)

      # Word 1 ("sol", opener ana): ana closes -> word 2 ("mar") opens with hugo
      {:ok, s} = GameLogic.guess(w1, ana.id, "s", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = GameLogic.guess(s, ana.id, "o", ~U[2026-01-02 03:04:05Z])
      {:ok, w2} = GameLogic.guess(s, ana.id, "l", ~U[2026-01-02 03:04:05Z])

      # Word 2 ("mar", opener hugo): hugo misses 1, ana closes -> word 3 ("lua") opens with ana (hugo has 5 lives)
      {:ok, s} = GameLogic.guess(w2, hugo.id, "z", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = GameLogic.guess(s, ana.id, "m", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = GameLogic.guess(s, ana.id, "a", ~U[2026-01-02 03:04:05Z])
      {:ok, w3} = GameLogic.guess(s, ana.id, "r", ~U[2026-01-02 03:04:05Z])

      # Word 3 ("lua", opener ana): hugo takes 5 more misses (sits out), ana stays alive (1 life) and closes
      w3_misses = [
        {ana.id, "z"},
        {hugo.id, "x"},
        {ana.id, "v"},
        {hugo.id, "b"},
        {ana.id, "n"},
        {hugo.id, "m"},
        {ana.id, "q"},
        {hugo.id, "w"},
        {ana.id, "e"},
        {hugo.id, "r"}
      ]

      s =
        Enum.reduce(w3_misses, w3, fn {pid, l}, acc ->
          {:ok, next} = GameLogic.guess(acc, pid, l, ~U[2026-01-02 03:04:05Z])
          next
        end)

      assert %{status: :out_for_word, lives: 0} = s.game_players[1]
      {:ok, s} = GameLogic.guess(s, ana.id, "l", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = GameLogic.guess(s, ana.id, "u", ~U[2026-01-02 03:04:05Z])
      {:ok, w4} = GameLogic.guess(s, ana.id, "a", ~U[2026-01-02 03:04:05Z])

      # Next opener hugo sat out, so ana opens word 4 and hugo returns with 6 lives
      assert w4.current_game_word_index == 3
      assert w4.current_game_player_index == 0
      assert w4.current_word_opener_index == 0
      assert GameLogic.get_current_player(w4).id == ana.id
      assert %{status: :alive, lives: 6} = w4.game_players[1]
    end

    test "all-sat-out unsolved word uses plain opener rotation" do
      owner = build_games_player("owner")
      ana = build_games_player("ana")
      hugo = build_games_player("hugo")
      caio = build_games_player("caio")

      words = for text <- ~w(sol mar lua céu paz luz), do: Word.new(text, "Clima", nil, "pt")

      {:ok, game} = Core.new(owner, "Sala", 4) |> Core.join_game(ana)
      {:ok, game} = Core.join_game(game, hugo)
      {:ok, game} = Core.join_game(game, caio)

      {:ok, w1} =
        game
        |> Core.set_words(words)
        |> Core.shuffle_players([ana.id, hugo.id, caio.id])
        |> Core.start_game(owner.id)

      # Everyone still in the match sits out word 1 -> plain rotation opens word 2 with hugo
      misses_3 = ~w(b d f g h j k m n p q r t v w x y z)

      w2 =
        Enum.reduce(misses_3, w1, fn letter, acc ->
          actor = GameLogic.get_current_player(acc)
          {:ok, next} = GameLogic.guess(acc, actor.id, letter, ~U[2026-01-02 03:04:05Z])
          next
        end)

      assert w2.current_game_word_index == 1
      assert w2.current_game_player_index == 1
      assert w2.current_word_opener_index == 1
      assert GameLogic.get_current_player(w2).id == hugo.id
      assert %{status: :alive, lives: 6} = w2.game_players[0]
      assert %{status: :alive, lives: 6} = w2.game_players[1]
      assert %{status: :alive, lives: 6} = w2.game_players[2]
    end

    test "unsolved word opens next seat in starting order" do
      owner = build_games_player("lia")
      p1 = build_games_player("bruno")
      p2 = build_games_player("caio")
      p3 = build_games_player("duda")

      words = for text <- ~w(sol mar lua céu paz luz), do: Word.new(text, "Clima", nil, "pt")

      {:ok, game} = Core.new(owner, "Sala", 4) |> Core.join_game(p1)
      {:ok, game} = Core.join_game(game, p2)
      {:ok, game} = Core.join_game(game, p3)

      {:ok, game} =
        game
        |> Core.set_words(words)
        |> Core.shuffle_players([p1.id, p2.id, p3.id])
        |> Core.start_game(owner.id)

      # Word 1 ("sol", opener p1): all 3 take 6 misses -> word 2 opens with p2 (seat 1)
      misses_3 = ~w(b d f g h j k m n p q r t v w x y z)

      w2 =
        Enum.reduce(misses_3, game, fn letter, acc ->
          actor = GameLogic.get_current_player(acc)
          {:ok, next} = GameLogic.guess(acc, actor.id, letter, ~U[2026-01-02 03:04:05Z])
          next
        end)

      assert w2.current_game_word_index == 1
      assert w2.current_game_player_index == 1
      assert w2.current_word_opener_index == 1
      assert GameLogic.get_current_player(w2).id == p2.id

      # Word 2 ("mar", opener p2): p2 and p3 take 6 misses (17 total), p1 is last alive (1 life)
      # and gives up -> only p2 and p3 remain in match, so word 3 opens with p3 (first eligible after p2)
      misses_w2 = ~w(b d f g h j k l n p q s t v w x y)

      before_give_up =
        Enum.reduce(misses_w2, w2, fn letter, acc ->
          actor = GameLogic.get_current_player(acc)
          {:ok, next} = GameLogic.guess(acc, actor.id, letter, ~U[2026-01-02 03:04:05Z])
          next
        end)

      assert %{status: :alive, lives: 1} = before_give_up.game_players[0]
      assert %{status: :out_for_word, lives: 0} = before_give_up.game_players[1]
      assert %{status: :out_for_word, lives: 0} = before_give_up.game_players[2]

      {:ok, w3} = GameLogic.give_up_game(before_give_up, p1.id)
      assert w3.current_game_word_index == 2
      assert w3.current_game_player_index == 2
      assert w3.current_word_opener_index == 2
      assert GameLogic.get_current_player(w3).id == p3.id
    end

    property "opener rotation holds across solved and unsolved words" do
      check all player_count <- StreamData.integer(2..3),
                outcomes <-
                  StreamData.list_of(StreamData.member_of([:solve, :unsolved]),
                    min_length: 2,
                    max_length: 4
                  ),
                give_up_idx <-
                  StreamData.one_of([
                    StreamData.constant(nil),
                    StreamData.integer(0..(player_count - 1))
                  ]) do
        owner = build_games_player("Owner")
        players = for i <- 1..player_count, do: build_games_player("P#{i}")
        word_texts = ["cat", "act", "tac", "cata", "taca", "acta"]
        words = for text <- Enum.take(word_texts, player_count * 2), do: Word.new(text, "animals")

        game =
          Enum.reduce(players, Core.new(owner, "Prop", 6), fn p, acc ->
            {:ok, next} = Core.join_game(acc, p)
            next
          end)

        {:ok, state} =
          game
          |> Core.set_words(words)
          |> Core.shuffle_players(Enum.map(players, & &1.id))
          |> Core.start_game(owner.id)

        state =
          if is_integer(give_up_idx) and player_count > 2 do
            {:ok, s} = GameLogic.give_up_game(state, Enum.at(players, give_up_idx).id)
            s
          else
            state
          end

        expected_next_opener = fn s ->
          prev = s.current_word_opener_index
          count = map_size(s.game_players)

          Enum.find_value(1..count, fn offset ->
            idx = Integer.mod(prev + offset, count)
            if GamePlayer.in_match?(s.game_players[idx]), do: idx
          end)
        end

        Enum.reduce(outcomes, state, fn outcome, acc ->
          expected_idx = expected_next_opener.(acc)

          next_state =
            case outcome do
              :solve ->
                actor = GameLogic.get_current_player(acc)

                Enum.reduce(~w(c a t), acc, fn l, s ->
                  {:ok, next} = GameLogic.guess(s, actor.id, l, ~U[2026-01-02 03:04:05Z])
                  next
                end)

              :unsolved ->
                Enum.reduce_while(~w(b d e f g h i j k l m n o p q r s u v w x y z), acc, fn l,
                                                                                             s ->
                  if s.current_game_word_index != acc.current_game_word_index or
                       s.status != :playing do
                    {:halt, s}
                  else
                    actor = GameLogic.get_current_player(s)
                    {:ok, next} = GameLogic.guess(s, actor.id, l, ~U[2026-01-02 03:04:05Z])
                    {:cont, next}
                  end
                end)
            end

          if next_state.status == :playing do
            assert next_state.current_game_player_index == expected_idx
            assert next_state.current_word_opener_index == expected_idx
            expected_id = next_state.game_players[expected_idx].player.id

            moved =
              next_state.events
              |> Enum.filter(&(&1.tick == next_state.tick))
              |> Enum.find(&(&1.type == :moved_to_next_word))

            assert moved.payload == %{opener_id: expected_id, opener_index: expected_idx}
          end

          next_state
        end)
      end
    end
  end

  # Helper functions
  defp get_current_game_word(%GameState{game_words: game_words, current_game_word_index: index}) do
    Map.get(game_words, index)
  end

  defp get_current_game_player(%GameState{
         game_players: game_players,
         current_game_player_index: index
       }) do
    Map.get(game_players, index)
  end

  defp get_player_by_id(%GameState{game_players: game_players}, player_id) do
    {_idx, player} =
      Enum.find(game_players, fn {_idx, game_player} ->
        game_player.player.id == player_id
      end)

    player
  end
end
