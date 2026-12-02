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
  end
end
