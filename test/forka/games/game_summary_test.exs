defmodule Forka.Games.GameSummaryTest do
  use ExUnit.Case, async: true
  alias Forka.Games.Core
  alias Forka.Games.GameSummary
  alias Forka.Games.Schemas.GameWord
  alias Forka.Games.Schemas.Word

  import Forka.TestHelpers

  setup do
    # Create Owner
    owner = build_games_player("owner")

    # Create a new game
    game = Core.new(owner, "Test Game", 4)

    # Add players
    player1 = build_games_player("Player 1")
    player2 = build_games_player("Player 2")
    {:ok, game_with_player1} = Core.join_game(game, player1)
    {:ok, game_with_players} = Core.join_game(game_with_player1, player2)

    # Set words
    words = [
      Word.new("cat", "animals", "Meows"),
      Word.new("dog", "animals", "Barks"),
      Word.new("fox", "animals", "Clever"),
      Word.new("owl", "animals", "Hoots")
    ]

    game_with_words = Core.set_words(game_with_players, words)
    {:ok, initialized_game} = Core.start_game(game_with_words, owner.id)

    {:ok, lobby_game: game_with_words, initialized_game: initialized_game}
  end

  test "creates a game summary from lobby state", %{lobby_game: game_state} do
    summary = GameSummary.from_game_state(game_state)

    assert %GameSummary{} = summary
    assert summary.players == game_state.game_players
    assert summary.owner == game_state.owner
    assert summary.current_player_id == nil
    assert summary.guesses == []
    assert summary.remaining_words == nil
    assert summary.current_word_summary == nil
    assert summary.current_word_letters == nil
    assert summary.game_status == :lobby
    assert summary.word_options == [language: "en"]

    assert is_list(summary.last_events)
    assert Enum.all?(summary.last_events, fn event -> event.tick == game_state.tick end)
  end

  test "creates a game summary from playing state", %{initialized_game: game_state} do
    summary = GameSummary.from_game_state(game_state)

    assert %GameSummary{} = summary
    assert summary.players == game_state.game_players
    assert summary.owner == game_state.owner

    assert summary.current_player_id ==
             game_state.game_players[game_state.current_game_player_index].player.id

    assert summary.guesses == game_state.game_words[game_state.current_game_word_index].guesses

    assert summary.remaining_words ==
             map_size(game_state.game_words) - game_state.current_game_word_index

    assert summary.current_word_summary.letters ==
             Word.letters_count(game_state.game_words[game_state.current_game_word_index].word)

    assert summary.current_word_summary.category ==
             game_state.game_words[game_state.current_game_word_index].word.category

    assert summary.current_word_letters ==
             GameWord.display_word_letters(
               game_state.game_words[game_state.current_game_word_index]
             )

    assert summary.game_status == :playing
    assert summary.word_options == [language: "en"]

    assert is_list(summary.last_events)
    assert Enum.all?(summary.last_events, fn event -> event.tick == game_state.tick end)
  end

  test "creates a game summary and skips dead player", %{initialized_game: game_state} do
    # Mark the current player as dead
    current_player_index = game_state.current_game_player_index
    current_player = Map.get(game_state.game_players, current_player_index)
    dead_player = %{current_player | status: :dead, lives: 0}

    game_state = %{
      game_state
      | game_players: Map.put(game_state.game_players, current_player_index, dead_player)
    }

    # Create a game summary
    summary = GameSummary.from_game_state(game_state)

    # Ensure the summary skips the dead player and selects the next player
    next_player_index = rem(current_player_index + 1, map_size(game_state.game_players))
    next_player = Map.get(game_state.game_players, next_player_index)

    assert %GameSummary{} = summary
    assert summary.players == game_state.game_players
    assert summary.current_player_id == next_player.player.id
    assert summary.guesses == game_state.game_words[game_state.current_game_word_index].guesses

    assert summary.remaining_words ==
             map_size(game_state.game_words) - game_state.current_game_word_index

    assert summary.current_word_summary.letters ==
             Word.letters_count(game_state.game_words[game_state.current_game_word_index].word)

    assert summary.current_word_summary.category ==
             Word.category(game_state.game_words[game_state.current_game_word_index].word)

    assert summary.current_word_letters ==
             GameWord.display_word_letters(
               game_state.game_words[game_state.current_game_word_index]
             )

    assert summary.game_status == :playing
  end

  test "creates a game summary for game_over state", %{initialized_game: game_state} do
    # Set game to game_over state
    game_over_state = %{
      game_state
      | status: :game_over,
        current_game_player_index: nil,
        current_game_word_index: nil
    }

    summary = GameSummary.from_game_state(game_over_state)

    assert %GameSummary{} = summary
    assert summary.players == game_over_state.game_players
    assert summary.owner == game_over_state.owner
    assert summary.current_player_id == nil
    assert summary.game_status == :game_over
  end

  test "creates a game summary for finished state", %{initialized_game: game_state} do
    # Set game to finished state
    finished_state = %{
      game_state
      | status: :finished,
        current_game_player_index: nil,
        current_game_word_index: nil
    }

    summary = GameSummary.from_game_state(finished_state)

    assert %GameSummary{} = summary
    assert summary.players == finished_state.game_players
    assert summary.owner == finished_state.owner
    assert summary.current_player_id == nil
    assert summary.game_status == :finished
  end

  test "creates a game summary for archived state", %{initialized_game: game_state} do
    # Set game to archived state
    archived_state = %{game_state | status: :archived}

    summary = GameSummary.from_game_state(archived_state)

    assert %GameSummary{} = summary
    assert summary.players == archived_state.game_players
    assert summary.owner == archived_state.owner
    assert summary.game_status == :archived
  end

  test "loads all events when load_all_events option is set to true", %{
    initialized_game: game_state
  } do
    # Add some events to the game state
    events = [
      %{type: "player_joined", payload: %{player_id: "player1"}, tick: 1},
      %{type: "game_started", payload: %{}, tick: 2},
      %{type: "letter_guessed", payload: %{letter: "a"}, tick: 3}
    ]

    game_state_with_events = %{game_state | events: events, tick: 3}

    # Get summary with default options (only current tick events)
    default_summary = GameSummary.from_game_state(game_state_with_events)

    # Get summary with load_all_events option
    all_events_summary =
      GameSummary.from_game_state(game_state_with_events, load_all_events: true)

    # Default should only have events from current tick (3)
    assert length(default_summary.last_events) ==
             Enum.count(events, fn event -> event.tick == 3 end)

    # With load_all_events, should have all events
    assert length(all_events_summary.last_events) == length(events)
    assert all_events_summary.last_events == events
  end

  describe "match_events" do
    test "includes only current-match guess and score events, empty in lobby, excludes prior restarted match" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")

      {:ok, lobby} = Core.new(owner, "Lances", 4) |> Core.join_game(owner)
      {:ok, lobby} = Core.join_game(lobby, guest)

      assert GameSummary.from_game_state(lobby).match_events == []

      words = for w <- ~w(sol mar lua ceu), do: Word.new(w, "Natureza", "Dica secreta", "pt")

      {:ok, playing} =
        lobby
        |> Core.set_words(words)
        |> Core.shuffle_players([owner.id, guest.id])
        |> Core.start_game(owner.id)

      assert GameSummary.from_game_state(playing).match_events == []

      {:ok, after_hit} = Core.guess(playing, owner.id, "s", ~U[2026-01-02 03:04:05Z])
      {:ok, after_miss} = Core.guess(after_hit, owner.id, "z", ~U[2026-01-02 03:04:05Z])

      summary = GameSummary.from_game_state(after_miss)
      types = Enum.map(summary.match_events, & &1.type)
      assert Enum.sort(types) == [:player_guessed, :player_guessed, :player_scored]
      assert Enum.all?(summary.match_events, &(&1.tick > playing.tick))
      # last_events remains latest-tick-only
      assert Enum.all?(summary.last_events, &(&1.tick == after_miss.tick))

      # End match, restart, and start a fresh match -> prior match events are excluded
      {:ok, s} = Core.give_up_game(after_miss, owner.id)
      {:ok, ended} = Core.give_up_game(s, guest.id)
      {:ok, restarted} = Core.restart_game(ended, owner.id, %{}, DateTime.utc_now())
      assert GameSummary.from_game_state(restarted).match_events == []

      {:ok, second_match} =
        restarted
        |> Core.set_words(words)
        |> Core.shuffle_players([guest.id, owner.id])
        |> Core.start_game(owner.id)

      assert GameSummary.from_game_state(second_match).match_events == []

      {:ok, second_guess} = Core.guess(second_match, guest.id, "s", ~U[2026-01-02 03:04:05Z])
      second_summary = GameSummary.from_game_state(second_guess)
      assert Enum.all?(second_summary.match_events, &(&1.tick == second_guess.tick))
      assert length(second_summary.match_events) == 2
    end
  end

  describe "completed_words and eliminations" do
    test "projects completed words in play order on :finished and stays empty while :playing or in :lobby" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")
      {:ok, lobby} = Core.new(owner, "Final", 4) |> Core.join_game(owner)
      {:ok, lobby} = Core.join_game(lobby, guest)

      words = [
        Word.new("sol", "Clima", "Dica secreta 1", "pt"),
        Word.new("mar", "Clima", "Dica secreta 2", "pt"),
        Word.new("lua", "Clima", nil, "pt"),
        Word.new("céu", "Clima", nil, "pt")
      ]

      {:ok, playing} =
        lobby
        |> Core.set_words(words)
        |> Core.shuffle_players([owner.id, guest.id])
        |> Core.start_game(owner.id)

      assert GameSummary.from_game_state(lobby).completed_words == []
      assert GameSummary.from_game_state(lobby).eliminations == %{}
      assert GameSummary.from_game_state(playing).completed_words == []
      assert GameSummary.from_game_state(playing).eliminations == %{}

      # Lia completes "sol", Bruno opens and completes "mar", Lia misses 'z' on "lua",
      # Bruno completes "lua" and opens & completes "céu"
      {:ok, s} = Core.guess(playing, owner.id, "s", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "o", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "l", ~U[2026-01-02 03:04:05Z])
      assert GameSummary.from_game_state(s).completed_words == []

      {:ok, s} = Core.guess(s, guest.id, "m", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, guest.id, "a", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, guest.id, "r", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "z", ~U[2026-01-02 03:04:05Z])

      finished =
        Enum.reduce(~w(l u a c e u), s, fn letter, acc ->
          {:ok, next} = Core.guess(acc, guest.id, letter, ~U[2026-01-02 03:04:05Z])
          next
        end)

      assert finished.status == :finished
      summary = GameSummary.from_game_state(finished)

      assert summary.completed_words == [
               %{position: 1, text: "sol", category: "Clima", finished_by_id: owner.id},
               %{position: 2, text: "mar", category: "Clima", finished_by_id: guest.id},
               %{position: 3, text: "lua", category: "Clima", finished_by_id: guest.id},
               %{position: 4, text: "céu", category: "Clima", finished_by_id: guest.id}
             ]

      assert summary.eliminations == %{}
      refute inspect(summary.completed_words) =~ "Dica secreta"
    end

    test "on :game_over includes only completed words (never uncompleted), records elimination word and reason across JSONB string keys, and ignores prior restarted match" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")
      {:ok, lobby} = Core.new(owner, "Todos caem", 4) |> Core.join_game(owner)
      {:ok, lobby} = Core.join_game(lobby, guest)

      words = [
        Word.new("sol", "Clima", "Dica 1", "pt"),
        Word.new("trovão", "Clima", "Dica 2", "pt"),
        Word.new("nuvem", "Clima", "Dica 3", "pt"),
        Word.new("vento", "Clima", "Dica 4", "pt")
      ]

      {:ok, playing} =
        lobby
        |> Core.set_words(words)
        |> Core.shuffle_players([owner.id, guest.id])
        |> Core.start_game(owner.id)

      # First match: owner gives up on word 1, guest gives up -> restart
      {:ok, s0} = Core.give_up_game(playing, owner.id)
      {:ok, ended1} = Core.give_up_game(s0, guest.id)
      {:ok, restarted} = Core.restart_game(ended1, owner.id, %{}, DateTime.utc_now())

      {:ok, playing2} =
        restarted
        |> Core.set_words(words)
        |> Core.shuffle_players([owner.id, guest.id])
        |> Core.start_game(owner.id)

      # Match 2: Lia completes word 1 ("sol"), then on word 2 ("trovão", opened by Bruno)
      # Bruno misses 6 times and Lia gives up
      {:ok, s} = Core.guess(playing2, owner.id, "s", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "o", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "l", ~U[2026-01-02 03:04:05Z])

      misses = [
        {guest.id, "b"},
        {owner.id, "c"},
        {guest.id, "d"},
        {owner.id, "f"},
        {guest.id, "g"},
        {owner.id, "h"},
        {guest.id, "j"},
        {owner.id, "k"},
        {guest.id, "m"},
        {owner.id, "p"},
        {guest.id, "q"}
      ]

      after_bruno_sat_out =
        Enum.reduce(misses, s, fn {pid, l}, acc ->
          {:ok, next} = Core.guess(acc, pid, l, ~U[2026-01-02 03:04:05Z])
          next
        end)

      # Lia gives up on word 2 while Bruno sits out -> word 2 ends unsolved and moves to word 3
      {:ok, on_word_3} = Core.give_up_game(after_bruno_sat_out, owner.id)
      assert on_word_3.status == :playing
      assert on_word_3.current_game_word_index == 2

      # Bruno gives up on word 3 -> nobody left -> :game_over
      {:ok, game_over} = Core.give_up_game(on_word_3, guest.id)
      assert game_over.status == :game_over

      summary = GameSummary.from_game_state(game_over)

      # Only word 1 ("sol") was completed; uncompleted words never appear
      assert summary.completed_words == [
               %{position: 1, text: "sol", category: "Clima", finished_by_id: owner.id}
             ]

      refute inspect(summary.completed_words) =~ "trovão"
      refute inspect(summary.completed_words) =~ "nuvem"
      refute inspect(summary.completed_words) =~ "vento"

      assert summary.eliminations == %{
               owner.id => %{reason: :gave_up, word_number: 2},
               guest.id => %{reason: :gave_up, word_number: 3}
             }

      # Simulate PostgreSQL JSONB reload with string keys and reversed event order
      stringified_events =
        game_over.events
        |> Enum.reverse()
        |> Enum.map(fn ev ->
          case ev.payload do
            %{} = map -> %{ev | payload: Map.new(map, fn {k, v} -> {to_string(k), v} end)}
            other -> %{ev | payload: other}
          end
        end)

      reloaded_summary = GameSummary.from_game_state(%{game_over | events: stringified_events})
      assert reloaded_summary.completed_words == summary.completed_words
      assert reloaded_summary.eliminations == summary.eliminations
    end

    test "counts sit-outs and correct letters across JSONB keys" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")
      {:ok, lobby} = Core.new(owner, "Fase 2", 4) |> Core.join_game(owner)
      {:ok, lobby} = Core.join_game(lobby, guest)

      words = [
        Word.new("sol", "Clima", nil, "pt"),
        Word.new("mar", "Clima", nil, "pt"),
        Word.new("lua", "Clima", nil, "pt"),
        Word.new("céu", "Clima", nil, "pt")
      ]

      {:ok, playing} =
        lobby
        |> Core.set_words(words)
        |> Core.shuffle_players([owner.id, guest.id])
        |> Core.start_game(owner.id)

      # First match: both give up -> rematch (prior match events must be ignored)
      {:ok, s0} = Core.give_up_game(playing, owner.id)
      {:ok, ended1} = Core.give_up_game(s0, guest.id)
      {:ok, restarted} = Core.restart_game(ended1, owner.id, %{}, DateTime.utc_now())

      {:ok, playing2} =
        restarted
        |> Core.set_words(words)
        |> Core.shuffle_players([owner.id, guest.id])
        |> Core.start_game(owner.id)

      # Trim match 2 to 2 words ("sol", "mar") after start_game validation
      playing2 = %{playing2 | game_words: Map.take(playing2.game_words, [0, 1])}

      # While playing, sit_outs and correct_letters stay empty
      assert GameSummary.from_game_state(playing2).sit_outs == %{}
      assert GameSummary.from_game_state(playing2).correct_letters == %{}

      # Word 1 ("sol"): Lia hits 's', then sits out (6 misses); Bruno finishes 'o', 'l'
      {:ok, s} = Core.guess(playing2, owner.id, "s", ~U[2026-01-02 03:04:05Z])

      s =
        Enum.reduce(
          [
            {owner.id, "b"},
            {guest.id, "c"},
            {owner.id, "d"},
            {guest.id, "f"},
            {owner.id, "g"},
            {guest.id, "h"},
            {owner.id, "j"},
            {guest.id, "k"},
            {owner.id, "m"},
            {guest.id, "n"},
            {owner.id, "p"}
          ],
          s,
          fn {pid, l}, acc ->
            {:ok, next} = Core.guess(acc, pid, l, ~U[2026-01-02 03:04:05Z])
            next
          end
        )

      {:ok, s} = Core.guess(s, guest.id, "o", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, guest.id, "l", ~U[2026-01-02 03:04:05Z])

      # Word 2 ("mar"): Bruno hits 'm', misses 'z'; Lia returns and hits 'a', 'r' -> :finished
      {:ok, s} = Core.guess(s, guest.id, "m", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, guest.id, "z", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "a", ~U[2026-01-02 03:04:05Z])
      {:ok, finished} = Core.guess(s, owner.id, "r", ~U[2026-01-02 03:04:05Z])
      assert finished.status == :finished

      summary = GameSummary.from_game_state(finished)
      assert summary.sit_outs == %{owner.id => 1}
      assert summary.correct_letters == %{owner.id => 3, guest.id => 3}

      # Verify JSONB string-key parity for events
      stringified_events =
        Enum.map(finished.events, fn
          %{payload: %{} = map} = ev ->
            %{ev | payload: Map.new(map, fn {k, v} -> {to_string(k), v} end)}

          ev ->
            ev
        end)

      reloaded = GameSummary.from_game_state(%{finished | events: stringified_events})
      assert reloaded.sit_outs == summary.sit_outs
      assert reloaded.correct_letters == summary.correct_letters
    end
  end
end
