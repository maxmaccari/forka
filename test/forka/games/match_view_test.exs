defmodule Forka.Games.MatchViewTest do
  use ExUnit.Case, async: true

  import Forka.TestHelpers

  alias Forka.Games.Core
  alias Forka.Games.MatchView
  alias Forka.Games.Schemas.Word
  alias Forka.Players.Player, as: AuthPlayer
  alias Forka.Scope

  defp scope_for(games_player) do
    Scope.for_player(%AuthPlayer{id: games_player.id, username: games_player.username})
  end

  describe "from_game_summary/4" do
    test "MAX-25: projects drawn order, turn, and masked first word without leaking word text" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")

      {:ok, state} =
        Core.new(owner, "Noite de palavras", 4, word_options: [language: "pt", category_ids: []])
        |> Core.join_game(owner)

      {:ok, state} = Core.join_game(state, guest)

      words = [
        Word.new("guarda-chuva", "Clima", "Protege da chuva", "pt"),
        Word.new("vento", "Clima", nil, "pt"),
        Word.new("nuvem", "Clima", nil, "pt"),
        Word.new("trovão", "Clima", nil, "pt")
      ]

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([guest.id, owner.id])
        |> Core.start_game(owner.id)

      summary = Core.to_game_summary(playing)

      guest_view = MatchView.from_game_summary(scope_for(guest), state.id, summary, ["Clima"])
      owner_view = MatchView.from_game_summary(scope_for(owner), state.id, summary, ["Clima"])

      assert guest_view.id == state.id
      assert guest_view.name == "Noite de palavras"
      assert guest_view.status == :playing
      assert guest_view.player_count == 2
      assert guest_view.max_players == 4
      assert guest_view.category_names == ["Clima"]
      assert guest_view.total_words == 4
      assert guest_view.word_number == 1
      assert guest_view.current_word_category == "Clima"
      assert guest_view.current_word_letter_count == 11
      assert guest_view.current_player_id == guest.id
      assert guest_view.current_player_username == "bruno"
      assert guest_view.your_turn? == true
      assert owner_view.your_turn? == false

      assert guest_view.players == [
               %{id: guest.id, username: "bruno", score: 0, lives: 6, status: :alive},
               %{id: owner.id, username: "lia", score: 0, lives: 6, status: :alive}
             ]

      assert owner_view.players == guest_view.players
      assert owner_view.current_word_letters == guest_view.current_word_letters
      assert {:found, "-"} in guest_view.current_word_letters

      refute inspect(guest_view) =~ "guarda"
      refute inspect(guest_view) =~ "chuva"
      refute inspect(guest_view) =~ "Protege"
    end

    test "MAX-25: handles finished/game_over summary without crashing" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")
      {:ok, state} = Core.new(owner, "Fim", 4) |> Core.join_game(owner)
      {:ok, state} = Core.join_game(state, guest)
      words = for w <- ~w(alpha beta gamma delta), do: Word.new(w, "Letters")

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([owner.id, guest.id])
        |> Core.start_game(owner.id)

      {:ok, after_owner} = Core.give_up_game(playing, owner.id)
      {:ok, ended} = Core.give_up_game(after_owner, guest.id)

      view =
        MatchView.from_game_summary(scope_for(owner), state.id, Core.to_game_summary(ended), [])

      assert view.status == :game_over
      assert view.word_number == nil
      assert view.current_word_letters == []
      assert view.current_player_id == nil
      assert view.your_turn? == false
    end
  end

  describe "scores, lives, status, and payload/2 -> from_payload/2" do
    test "AC-01 & AC-02: projects live score, lives, status, viewer rope, and never leaks unguessed answer" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")

      {:ok, state} =
        Core.new(owner, "Noite de palavras", 4, word_options: [language: "pt", category_ids: []])
        |> Core.join_game(owner)

      {:ok, state} = Core.join_game(state, guest)

      words = [
        Word.new("coração", "Corpo", "Bate no peito", "pt"),
        Word.new("vento", "Clima", nil, "pt"),
        Word.new("nuvem", "Clima", nil, "pt"),
        Word.new("trovão", "Clima", nil, "pt")
      ]

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([guest.id, owner.id])
        |> Core.start_game(owner.id)

      # Bruno guesses "c" (+20 pts for c and ç, stays on turn), then misses "z" (5 lives, turn passes to Lia)
      {:ok, after_hit} = Core.guess(playing, guest.id, "c")
      {:ok, after_miss} = Core.guess(after_hit, guest.id, "z")

      payload = MatchView.payload(after_miss, ["Corpo"])

      # Payload is a plain map with no Ecto structs, no unguessed letters, and no hint
      refute inspect(payload) =~ "coração"
      refute inspect(payload) =~ "ração"
      refute inspect(payload) =~ "Bate no peito"
      refute Map.has_key?(payload, :hint)

      assert {:ok, guest_view} = MatchView.from_payload(scope_for(guest), payload)
      assert {:ok, owner_view} = MatchView.from_payload(scope_for(owner), payload)

      expected_players = [
        %{id: guest.id, username: "bruno", score: 20, lives: 5, status: :alive},
        %{id: owner.id, username: "lia", score: 0, lives: 6, status: :alive}
      ]

      assert guest_view.players == expected_players
      assert owner_view.players == expected_players
      assert guest_view.viewer_lives == 5
      assert guest_view.viewer_status == :alive
      assert owner_view.viewer_lives == 6
      assert owner_view.viewer_status == :alive
      assert guest_view.current_player_id == owner.id
      assert owner_view.your_turn? == true
      assert guest_view.your_turn? == false

      assert guest_view.current_word_letters == [
               {:found, "c"},
               :hidden,
               :hidden,
               :hidden,
               {:found, "ç"},
               :hidden,
               :hidden
             ]

      # Summary projection matches payload projection identically
      summary_view =
        MatchView.from_game_summary(
          scope_for(owner),
          state.id,
          Core.to_game_summary(after_miss),
          ["Corpo"]
        )

      assert summary_view == owner_view

      # Non-participant is rejected when projecting from payload
      outsider = build_games_player("caio")
      assert {:error, :not_a_participant} = MatchView.from_payload(scope_for(outsider), payload)
    end

    test "MAX-54: projects guessed letter states and last_revealed_letter across hits, misses, and next word" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")

      {:ok, state} =
        Core.new(owner, "Noite de palavras", 4, word_options: [language: "pt", category_ids: []])
        |> Core.join_game(owner)

      {:ok, state} = Core.join_game(state, guest)

      words = [
        Word.new("lição", "Escola", "Dica secreta", "pt"),
        Word.new("vento", "Clima", nil, "pt"),
        Word.new("nuvem", "Clima", nil, "pt"),
        Word.new("trovão", "Clima", nil, "pt")
      ]

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([guest.id, owner.id])
        |> Core.start_game(owner.id)

      # Initial state: empty guesses and nil last_revealed_letter
      {:ok, initial} =
        MatchView.from_payload(scope_for(guest), MatchView.payload(playing, ["Escola"]))

      assert initial.guesses == %{}
      assert initial.last_revealed_letter == nil

      # Hit "c" -> guesses has "C" => :correct, last_revealed_letter is "C"
      {:ok, after_c} = Core.guess(playing, guest.id, "c")
      hit_payload = MatchView.payload(after_c, ["Escola"])
      refute inspect(hit_payload) =~ "lição"
      refute inspect(hit_payload) =~ "Dica secreta"
      assert hit_payload.guesses == %{"C" => :correct}
      assert hit_payload.last_revealed_letter == "C"

      {:ok, hit_view} = MatchView.from_payload(scope_for(guest), hit_payload)
      assert hit_view.guesses == %{"C" => :correct}
      assert hit_view.last_revealed_letter == "C"

      summary_hit =
        MatchView.from_game_summary(scope_for(guest), state.id, Core.to_game_summary(after_c), [
          "Escola"
        ])

      assert summary_hit == hit_view

      # Miss "z" -> guesses adds "Z" => :wrong, last_revealed_letter clears to nil
      {:ok, after_z} = Core.guess(after_c, guest.id, "z")

      {:ok, miss_view} =
        MatchView.from_payload(scope_for(owner), MatchView.payload(after_z, ["Escola"]))

      assert miss_view.guesses == %{"C" => :correct, "Z" => :wrong}
      assert miss_view.last_revealed_letter == nil

      # Closing word 1 ("lição") advances to word 2 ("vento") with fresh empty guesses
      {:ok, s} = Core.guess(after_z, owner.id, "l")
      {:ok, s} = Core.guess(s, owner.id, "i")
      {:ok, s} = Core.guess(s, owner.id, "a")
      {:ok, next_word_state} = Core.guess(s, owner.id, "o")

      {:ok, next_word_view} =
        MatchView.from_payload(scope_for(owner), MatchView.payload(next_word_state, ["Escola"]))

      assert next_word_view.word_number == 2
      assert next_word_view.guesses == %{}
      assert next_word_view.last_revealed_letter == nil
    end

    test "MAX-31: projects word_completion on mid-match and final word completion, handles string JSONB keys, clears on next guess, and never leaks next word" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")

      {:ok, state} =
        Core.new(owner, "Noite de palavras", 4, word_options: [language: "pt", category_ids: []])
        |> Core.join_game(owner)

      {:ok, state} = Core.join_game(state, guest)

      words = [
        Word.new("sinfônico", "Música", "Orquestra", "pt"),
        Word.new("vento", "Clima", "Dica secreta 2", "pt"),
        Word.new("nuvem", "Clima", nil, "pt"),
        Word.new("céu", "Clima", nil, "pt")
      ]

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([guest.id, owner.id])
        |> Core.start_game(owner.id)

      # Wear bruno's rope to 5, then reveal all letters of "sinfônico" except "c"
      {:ok, s} = Core.guess(playing, guest.id, "z")
      {:ok, s} = Core.guess(s, owner.id, "x")

      s =
        Enum.reduce(~w(s i n f o), s, fn l, acc ->
          {:ok, next} = Core.guess(acc, guest.id, l)
          next
        end)

      # Still mid-word -> word_completion is nil
      assert MatchView.payload(s, ["Música"]).word_completion == nil

      # Closing guess "c" completes word 1 ("sinfônico", 9 letters)
      {:ok, completed_w1} = Core.guess(s, guest.id, "c")
      payload = MatchView.payload(completed_w1, ["Música"])

      # Never leaks word 2 or any hint
      refute inspect(payload) =~ "vento"
      refute inspect(payload) =~ "Dica secreta 2"
      refute inspect(payload) =~ "Orquestra"

      assert {:ok, guest_view} = MatchView.from_payload(scope_for(guest), payload)
      assert {:ok, owner_view} = MatchView.from_payload(scope_for(owner), payload)

      expected_completion = %{
        tick: completed_w1.tick,
        word: "sinfônico",
        letters: [
          {:found, "s"},
          {:found, "i"},
          {:found, "n"},
          {:found, "f"},
          {:found, "ô"},
          {:found, "n"},
          {:found, "i"},
          {:found, "c"},
          {:found, "o"}
        ],
        category: "Música",
        letter: "C",
        letter_count: 9,
        letter_points: 10,
        bonus_points: 90,
        total_points: 100,
        closer_id: guest.id,
        closer_username: "bruno",
        closer_position: 1,
        closer_score: 180,
        rope_renewed?: true,
        next_word_number: 2,
        total_words: 4,
        final_word?: false
      }

      assert guest_view.word_completion == expected_completion
      assert owner_view.word_completion == expected_completion
      assert guest_view.word_number == 2
      assert guest_view.your_turn? == true
      assert guest_view.viewer_lives == 6

      # Summary projection matches payload projection identically
      summary_view =
        MatchView.from_game_summary(
          scope_for(owner),
          state.id,
          Core.to_game_summary(completed_w1),
          ["Música"]
        )

      assert summary_view == owner_view

      # String-keyed event payload (as returned after Postgres JSONB reload) projects identically
      stringified_events =
        Enum.map(completed_w1.events, fn ev ->
          case ev.payload do
            %{} = map -> %{ev | payload: Map.new(map, fn {k, v} -> {to_string(k), v} end)}
            other -> %{ev | payload: other}
          end
        end)

      stringified_payload =
        MatchView.payload(%{completed_w1 | events: stringified_events}, ["Música"])

      assert stringified_payload.word_completion == expected_completion

      # Next guess on word 2 clears word_completion to nil
      {:ok, on_w2} = Core.guess(completed_w1, guest.id, "v")
      assert MatchView.payload(on_w2, ["Música"]).word_completion == nil

      # Complete remaining words -> final word ("céu") sets final_word?: true and status: :finished
      final_state =
        Enum.reduce(~w(e n t o n u v e m c e u), on_w2, fn l, acc ->
          {:ok, next} = Core.guess(acc, guest.id, l)
          next
        end)

      final_payload = MatchView.payload(final_state, ["Música"])
      assert {:ok, final_view} = MatchView.from_payload(scope_for(owner), final_payload)
      assert final_view.status == :finished
      assert final_view.word_number == nil
      assert final_view.word_completion.word == "céu"
      assert final_view.word_completion.letter == "U"
      assert final_view.word_completion.letter_count == 3
      assert final_view.word_completion.letter_points == 10
      assert final_view.word_completion.bonus_points == 30
      assert final_view.word_completion.total_points == 40
      assert final_view.word_completion.final_word? == true
      assert final_view.word_completion.next_word_number == nil
      assert final_view.word_completion.total_words == 4

      # Non-participant is still rejected on completion payload
      outsider = build_games_player("caio")

      assert {:error, :not_a_participant} =
               MatchView.from_payload(scope_for(outsider), final_payload)
    end
  end
end
