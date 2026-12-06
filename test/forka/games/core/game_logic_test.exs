defmodule Forka.Games.Core.GameLogicTest do
  use ExUnit.Case, async: true
  use ExUnitProperties
  alias Forka.Games.Core
  alias Forka.Games.Core.{GameLogic, GameState}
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
    assert {:ok, game} = GameLogic.guess(game, first.id, "z")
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
    assert GameLogic.guess(game, last.id, "a") == {:error, :not_player_turn}
    assert {:ok, game} = GameLogic.guess(game, first.id, "a")
    assert game.current_game_player_index == 0
    assert game.game_players[0].score == 10
  end

  test "turn recovery and its accepted guess share a tick", %{game_state: game, player1: first} do
    game = %{
      game
      | current_game_player_index: 1,
        game_players: Map.update!(game.game_players, 1, &GamePlayer.give_up/1)
    }

    assert {:ok, recovered} = GameLogic.guess(game, first.id, "a")

    assert Enum.map(Core.to_game_summary(recovered).last_events, & &1.type) ==
             [:player_scored, :player_guessed, :next_player_turn]
  end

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
      {:ok, game} = GameLogic.guess(game, player1.id, "c")
      {:ok, game} = GameLogic.guess(game, player1.id, "z")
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
      assert {:ok, game} = GameLogic.guess(game, p1.id, "c")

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
            {:ok, next} = GameLogic.guess(s, pid, l)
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
            {:ok, next} = GameLogic.guess(s, pid, l)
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
      assert {:error, :not_player_turn} = GameLogic.guess(game_state, player2.id, "a")
    end

    test "returns {:error, :not_a_participant} when non-member tries to guess in playing or lobby",
         %{game_state: game_state} do
      outsider = build_games_player("Outsider")
      assert {:error, :not_a_participant} = GameLogic.guess(game_state, outsider.id, "a")

      lobby_game = %{game_state | status: :lobby}
      assert {:error, :not_a_participant} = GameLogic.guess(lobby_game, outsider.id, "a")
    end

    test "processes correct guess successfully", %{game_state: game_state, player1: player1} do
      # Player 1 guesses 'c' in 'cat'
      assert {:ok, updated_game} = GameLogic.guess(game_state, player1.id, "c")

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
      assert {:ok, updated_game} = GameLogic.guess(game_state, player1.id, "z")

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
      {:ok, updated_game} = GameLogic.guess(game_state, player1.id, "c")

      # Player 1 tries to guess 'c' again
      assert {:error, :letter_already_guessed} = GameLogic.guess(updated_game, player1.id, "c")
    end

    test "returns error when game is not in playing status", %{
      game_state: game_state,
      player1: player1
    } do
      # Set game status to finished
      game_state = %{game_state | status: :finished}
      assert {:error, :game_not_playing} = GameLogic.guess(game_state, player1.id, "a")

      # Set game status to game_over
      game_state = %{game_state | status: :game_over}
      assert {:error, :game_not_playing} = GameLogic.guess(game_state, player1.id, "a")
    end

    test "returns error when game is archived", %{game_state: game_state, player1: player1} do
      # Set game status to archived
      archived_game = %{game_state | status: :archived}

      # Try to make a guess in an archived game
      assert {:error, :game_archived} = GameLogic.guess(archived_game, player1.id, "a")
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
      {:ok, game} = GameLogic.guess(game, p1.id, "s", 1)
      assert {:error, :word_changed} = GameLogic.guess(game, p1.id, "o", 2)
      {:ok, game} = GameLogic.guess(game, p1.id, "o", 1)

      # p1 closes "sol" (10 + 10 + 10 + 30 bonus = 60) and stays on turn for word 2
      {:ok, completed} = GameLogic.guess(game, p1.id, "l", 1)
      assert completed.current_game_word_index == 1
      assert get_player_by_id(completed, p1.id).score == 60

      # A letter sent for word 1 after it closed is refused, even though "m" is in word 2
      assert {:error, :word_changed} = GameLogic.guess(completed, p1.id, "m", 1)

      # The same letter for the current word counts normally
      {:ok, on_word_2} = GameLogic.guess(completed, p1.id, "m", 2)
      assert get_player_by_id(on_word_2, p1.id).score == 70

      # guess/3 (no word number) keeps working as before
      {:ok, plain} = GameLogic.guess(completed, p1.id, "m")
      assert get_player_by_id(plain, p1.id).score == 70
    end

    test "word_completed event records final letter, guess points, bonus, total, renewed rope, and closer turn" do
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
      {:ok, game} = GameLogic.guess(game, p1.id, "z")
      {:ok, game} = GameLogic.guess(game, p2.id, "x")
      {:ok, game} = GameLogic.guess(game, p1.id, "w")
      {:ok, game} = GameLogic.guess(game, p2.id, "y")
      assert get_player_by_id(game, p1.id).lives == 4

      # Reveal all letters of "guarda-chuva" except "a" (which occurs 3 times)
      game =
        Enum.reduce(~w(g u r d c h v), game, fn letter, acc ->
          {:ok, next} = GameLogic.guess(acc, p1.id, letter)
          next
        end)

      score_before = get_player_by_id(game, p1.id).score
      assert score_before == 80

      # Closing guess "a": 3 occurrences (+30) + 11-letter bonus (+110) = +140 -> 220 total, rope renewed to 6
      {:ok, completed} = GameLogic.guess(game, p1.id, "a")

      closer = get_player_by_id(completed, p1.id)
      assert closer.score == 220
      assert closer.lives == 6
      assert closer.status == :alive
      assert completed.current_game_word_index == 1
      assert GameLogic.get_current_player(completed).id == p1.id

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
               total_points: 140
             }

      assert Enum.any?(tick_events, &(&1.type == :moved_to_next_word))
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

      # Finish words 1..3 and leave word 4 ("céu") one letter ("e") from complete
      game =
        Enum.reduce(~w(s o l m a r l u a c u), game, fn letter, acc ->
          {:ok, next} = GameLogic.guess(acc, p1.id, letter)
          next
        end)

      {:ok, finished} = GameLogic.guess(game, p1.id, "e")

      assert finished.status == :finished
      tick_events = Enum.filter(finished.events, &(&1.tick == finished.tick))
      completed_event = Enum.find(tick_events, &(&1.type == :word_completed))

      assert completed_event.payload == %{
               player_id: p1.id,
               word: "céu",
               category: "Clima",
               letter: "e",
               letter_count: 3,
               letter_points: 10,
               bonus_points: 30,
               total_points: 40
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
        {:ok, game} = GameLogic.guess(game, p1.id, "z")
        {:ok, game} = GameLogic.guess(game, p2.id, "x")

        game =
          Enum.reduce(prefix, game, fn letter, acc ->
            {:ok, next} = GameLogic.guess(acc, p1.id, letter)
            next
          end)

        {:ok, completed} = GameLogic.guess(game, p1.id, final_letter)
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
      player1: player1
    } do
      # Player 1 guesses all letters in 'cat'
      {:ok, game_after_c} = GameLogic.guess(game_state, player1.id, "c")
      {:ok, game_after_a} = GameLogic.guess(game_after_c, player1.id, "a")
      {:ok, game_after_t} = GameLogic.guess(game_after_a, player1.id, "t")

      # Check that we moved to the next word
      assert game_after_t.current_game_word_index == 1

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
        %{type: :word_completed, payload: %{player_id: player1.id}},
        %{type: :moved_to_next_word}
      ])
    end

    test "player wins the game by completing all words", %{
      game_state: game_state,
      player1: player1
    } do
      game_state = %{game_state | game_words: Map.take(game_state.game_words, [0, 1])}

      # Complete first word 'cat'
      {:ok, game_after_c} = GameLogic.guess(game_state, player1.id, "c")
      {:ok, game_after_a} = GameLogic.guess(game_after_c, player1.id, "a")
      {:ok, game_after_t} = GameLogic.guess(game_after_a, player1.id, "t")

      # Complete second word 'dog'
      {:ok, game_after_d} = GameLogic.guess(game_after_t, player1.id, "d")
      {:ok, game_after_o} = GameLogic.guess(game_after_d, player1.id, "o")
      {:ok, game_after_g} = GameLogic.guess(game_after_o, player1.id, "g")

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
      assert game_after_g.current_game_player_index == 0

      # Check player's final score
      player = get_player_by_id(game_after_g, player1.id)
      # Should have points from both words
      assert player.score > 60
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
        {survivor.id, "t"},
        {survivor.id, "x"}
      ]

      game =
        Enum.reduce(guesses, game, fn {player_id, letter}, state ->
          assert {:ok, updated} = GameLogic.guess(state, player_id, letter)
          updated
        end)

      assert %{status: :alive, lives: 1} = game.game_players[1]
      assert {:ok, game} = GameLogic.guess(game, eliminated.id, "y")
      assert %{status: :out_for_word, lives: 0} = game.game_players[1]
      assert game.status == :playing
      assert game.current_game_player_index == 0
      assert [%{type: :next_player_turn}, %{type: :player_out_for_word} | _] = game.events

      assert {:ok, game} = GameLogic.guess(game, survivor.id, "d")
      assert {:ok, game} = GameLogic.guess(game, survivor.id, "o")
      assert {:ok, game} = GameLogic.guess(game, survivor.id, "g")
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
      assert {:ok, game} = GameLogic.guess(game, p1.id, "c")
      assert {:ok, game} = GameLogic.guess(game, p1.id, "a")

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
          assert {:ok, updated} = GameLogic.guess(state, pid, letter)
          updated
        end)

      assert %{status: :out_for_word, lives: 0, score: 20} = game.game_players[0]
      assert %{status: :alive, lives: 1, score: 0} = game.game_players[1]
      assert %{status: :alive, lives: 1, score: 0} = game.game_players[2]
      assert game.current_game_player_index == 1
      assert GameLogic.guess(game, p1.id, "t") == {:error, :not_player_turn}
      assert [%{type: :next_player_turn}, %{type: :player_out_for_word} | _] = game.events

      # P2 closes word 1 ("t") -> P2 heals to 6, P1 returns to :alive with 6 tries and 20 pts,
      # P3 (still :alive) keeps 1 life untouched (D-04)
      assert {:ok, game} = GameLogic.guess(game, p2.id, "t")
      assert game.status == :playing
      assert game.current_game_word_index == 1
      assert game.current_game_player_index == 1
      assert %{status: :alive, lives: 6, score: 20} = game.game_players[0]
      assert %{status: :alive, lives: 6, score: 40} = game.game_players[1]
      assert %{status: :alive, lives: 1, score: 0} = game.game_players[2]

      # P2 misses, P3 misses (out for word 2), turn returns to P1 who scores on word 2 ("dog")
      assert {:ok, game} = GameLogic.guess(game, p2.id, "z")
      assert {:ok, game} = GameLogic.guess(game, p3.id, "x")
      assert %{status: :out_for_word, lives: 0} = game.game_players[2]
      assert game.current_game_player_index == 0
      assert {:ok, game} = GameLogic.guess(game, p1.id, "d")
      assert game.game_players[0].score == 30
    end

    test "all ropes out ends word unsolved and advances next word", %{
      game_state: game,
      player1: first,
      player2: second
    } do
      # First scores 20 ('c', 'a') on word 0 ("cat"), then both take 6 misses -> word 0 unsolved
      assert {:ok, game} = GameLogic.guess(game, first.id, "c")
      assert {:ok, game} = GameLogic.guess(game, first.id, "a")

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
          assert {:ok, updated} = GameLogic.guess(state, player_id, letter)
          updated
        end)

      assert game.status == :playing
      assert game.current_game_word_index == 1
      # Next seat after second (seat 1) is first (seat 0)
      assert game.current_game_player_index == 0
      assert %{status: :alive, lives: 6, score: 20} = game.game_players[0]
      assert %{status: :alive, lives: 6, score: 0} = game.game_players[1]
      assert game.game_words[0].finished_by_id == nil

      assert [
               %{type: :next_player_turn, payload: %{player_id: first_id}},
               %{type: :moved_to_next_word},
               %{
                 type: :word_unsolved,
                 payload: %{word: "cat", category: "animals", next_player_id: next_id}
               },
               %{type: :player_out_for_word},
               %{type: :player_guessed}
               | _
             ] = game.events

      assert first_id == first.id
      assert next_id == first.id

      # Both players can score on word 1 ("dog")
      assert {:ok, game} = GameLogic.guess(game, first.id, "d")
      assert game.game_players[0].score == 30
    end

    test "all ropes out on final word finishes the match", %{
      game_state: game,
      player1: first,
      player2: second
    } do
      # Single-word match: cut to word 0 ("cat") after start_game
      game = %{game | game_words: Map.take(game.game_words, [0])}
      assert {:ok, game} = GameLogic.guess(game, first.id, "c")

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
          assert {:ok, updated} = GameLogic.guess(state, player_id, letter)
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
      # 3 seats: [p1 (0), p2 (1), p3 (2)]. P2 gives up (:dead). P1 takes 6 misses, P3 takes 6 misses last.
      # Next non-gave-up seat after P3 (2) wraps to P1 (0).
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
          assert {:ok, updated} = GameLogic.guess(state, pid, letter)
          updated
        end)

      assert game.status == :playing
      assert game.current_game_word_index == 1
      assert game.current_game_player_index == 0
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
                  {:ok, next} = GameLogic.guess(s, actor.id, l)
                  next
                end)

              :unsolved ->
                Enum.reduce(~w(z x v b n m q w e r y u), acc, fn l, s ->
                  actor = GameLogic.get_current_player(s)
                  {:ok, next} = GameLogic.guess(s, actor.id, l)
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
      {:error, :not_player_turn} = GameLogic.guess(game_with_dead_player, player1.id, "a")

      # Try to guess with player 2
      assert {:ok, _game_} = GameLogic.guess(game_with_dead_player, player2.id, "a")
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
