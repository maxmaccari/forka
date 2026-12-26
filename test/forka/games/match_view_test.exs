defmodule Forka.Games.MatchViewTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Forka.TestHelpers

  alias Forka.Games.Core
  alias Forka.Games.Core.GameLogic
  alias Forka.Games.MatchView
  alias Forka.Games.Schemas.Word
  alias Forka.Players.Player, as: AuthPlayer
  alias Forka.Scope

  defp scope_for(games_player) do
    Scope.for_player(%AuthPlayer{id: games_player.id, username: games_player.username})
  end

  defp offline_view do
    %MatchView{
      id: "g1",
      players: [
        %{id: "p1", username: "bruno", score: 10, lives: 6, status: :alive, offline?: false},
        %{id: "p2", username: "lia", score: 0, lives: 0, status: :out_for_word, offline?: false},
        %{id: "p3", username: "caio", score: 0, lives: 0, status: :dead, offline?: true}
      ]
    }
  end

  defp without_offline(players), do: Enum.map(players, &Map.delete(&1, :offline?))

  describe "from_game_summary/4" do
    test "projects drawn order, turn, and masked first word without leaking word text" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")

      {:ok, state} =
        Core.new(owner, "Noite de palavras", 4, word_options: [language: "pt", category_ids: []])
        |> Core.join_game(owner)

      {:ok, state} = Core.join_game(state, guest)

      words = [
        Word.new("guarda-chuva", "Clima", "Abre quando cai água", "pt"),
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
      assert guest_view.current_word_clue == %{category: "Clima", hint: "Abre quando cai água"}
      assert guest_view.current_word_letter_count == 11
      assert guest_view.current_player_id == guest.id
      assert guest_view.current_player_username == "bruno"
      assert guest_view.your_turn? == true
      assert owner_view.your_turn? == false

      assert guest_view.players == [
               %{
                 id: guest.id,
                 username: "bruno",
                 score: 0,
                 lives: 6,
                 status: :alive,
                 offline?: false
               },
               %{
                 id: owner.id,
                 username: "lia",
                 score: 0,
                 lives: 6,
                 status: :alive,
                 offline?: false
               }
             ]

      assert owner_view.players == guest_view.players
      assert owner_view.current_word_letters == guest_view.current_word_letters
      assert {:found, "-"} in guest_view.current_word_letters

      refute inspect(guest_view) =~ "guarda"
      refute inspect(guest_view) =~ "chuva"
    end

    test "handles finished/game_over summary without crashing" do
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
    test "projects live score, lives, status, viewer rope, and never leaks unguessed answer" do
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
      {:ok, after_hit} = Core.guess(playing, guest.id, "c", ~U[2026-01-02 03:04:05Z])
      {:ok, after_miss} = Core.guess(after_hit, guest.id, "z", ~U[2026-01-02 03:04:05Z])

      payload = MatchView.payload(after_miss, ["Corpo"])

      # Payload is a plain map with no Ecto structs, no unguessed letters, and no hint
      refute inspect(payload) =~ "coração"
      refute inspect(payload) =~ "ração"
      assert payload.current_word_clue == %{category: "Corpo", hint: "Bate no peito"}
      refute Map.has_key?(payload, :hint)

      assert {:ok, guest_view} = MatchView.from_payload(scope_for(guest), payload)
      assert {:ok, owner_view} = MatchView.from_payload(scope_for(owner), payload)

      expected_players = [
        %{id: guest.id, username: "bruno", score: 20, lives: 5, status: :alive, offline?: false},
        %{id: owner.id, username: "lia", score: 0, lives: 6, status: :alive, offline?: false}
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

    test "projects guessed letter states and last_revealed_letter across hits, misses, and next word" do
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
      {:ok, after_c} = Core.guess(playing, guest.id, "c", ~U[2026-01-02 03:04:05Z])
      hit_payload = MatchView.payload(after_c, ["Escola"])
      refute inspect(hit_payload) =~ "lição"
      assert hit_payload.current_word_clue == %{category: "Escola", hint: "Dica secreta"}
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
      {:ok, after_z} = Core.guess(after_c, guest.id, "z", ~U[2026-01-02 03:04:05Z])

      {:ok, miss_view} =
        MatchView.from_payload(scope_for(owner), MatchView.payload(after_z, ["Escola"]))

      assert miss_view.guesses == %{"C" => :correct, "Z" => :wrong}
      assert miss_view.last_revealed_letter == nil

      # Closing word 1 ("lição") advances to word 2 ("vento") with fresh empty guesses
      {:ok, s} = Core.guess(after_z, owner.id, "l", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "i", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "a", ~U[2026-01-02 03:04:05Z])
      {:ok, next_word_state} = Core.guess(s, owner.id, "o", ~U[2026-01-02 03:04:05Z])

      {:ok, next_word_view} =
        MatchView.from_payload(scope_for(owner), MatchView.payload(next_word_state, ["Escola"]))

      assert next_word_view.word_number == 2
      assert next_word_view.guesses == %{}
      assert next_word_view.last_revealed_letter == nil
    end

    test "projects word_completion on mid-match and final word completion, handles string JSONB keys, clears on next guess, and never leaks next word" do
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
      {:ok, s} = Core.guess(playing, guest.id, "z", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "x", ~U[2026-01-02 03:04:05Z])

      s =
        Enum.reduce(~w(s i n f o), s, fn l, acc ->
          {:ok, next} = Core.guess(acc, guest.id, l, ~U[2026-01-02 03:04:05Z])
          next
        end)

      # Still mid-word -> word_completion is nil
      assert MatchView.payload(s, ["Música"]).word_completion == nil

      # Closing guess "c" completes word 1 ("sinfônico", 9 letters)
      {:ok, completed_w1} = Core.guess(s, guest.id, "c", ~U[2026-01-02 03:04:05Z])
      payload = MatchView.payload(completed_w1, ["Música"])

      # Never leaks word 2 or any hint
      refute inspect(payload) =~ "vento"
      assert payload.current_word_clue == %{category: "Clima", hint: "Dica secreta 2"}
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
        tries_restored: %{},
        next_player_id: owner.id,
        next_player_username: "lia",
        next_player_position: 2,
        next_order: [
          %{id: owner.id, username: "lia", position: 2},
          %{id: guest.id, username: "bruno", position: 1}
        ],
        next_word_number: 2,
        total_words: 4,
        final_word?: false
      }

      assert guest_view.word_completion == expected_completion
      assert owner_view.word_completion == expected_completion
      assert guest_view.word_number == 2
      assert guest_view.your_turn? == false
      assert owner_view.your_turn? == true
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
      {:ok, on_w2} = Core.guess(completed_w1, owner.id, "v", ~U[2026-01-02 03:04:05Z])
      assert MatchView.payload(on_w2, ["Música"]).word_completion == nil

      # Complete remaining words (owner closes "vento", guest closes "nuvem", owner closes "céu")
      remaining_guesses =
        Enum.map(~w(e n t o), &{owner.id, &1}) ++
          Enum.map(~w(n u v e m), &{guest.id, &1}) ++
          Enum.map(~w(c e u), &{owner.id, &1})

      final_state =
        Enum.reduce(remaining_guesses, on_w2, fn {pid, l}, acc ->
          {:ok, next} = Core.guess(acc, pid, l, ~U[2026-01-02 03:04:05Z])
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
      assert final_view.word_completion.next_player_id == nil
      assert final_view.word_completion.next_player_username == nil
      assert final_view.word_completion.next_player_position == nil
      assert final_view.word_completion.next_order == []
      assert final_view.word_completion.next_word_number == nil
      assert final_view.word_completion.total_words == 4

      # Non-participant is still rejected on completion payload
      outsider = build_games_player("caio")

      assert {:error, :not_a_participant} =
               MatchView.from_payload(scope_for(outsider), final_payload)
    end

    test "word_completion projects next opener and rotated order" do
      owner = build_games_player("lia")
      p2 = build_games_player("bruno")
      p3 = build_games_player("caio")

      {:ok, state} = Core.new(owner, "Ordem", 4) |> Core.join_game(owner)
      {:ok, state} = Core.join_game(state, p2)
      {:ok, state} = Core.join_game(state, p3)
      words = for w <- ~w(sol mar lua céu paz luz), do: Word.new(w, "Clima", nil, "pt")

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([owner.id, p2.id, p3.id])
        |> Core.start_game(owner.id)

      # bruno gives up (:dead) on word 1; lia closes "sol" -> caio opens word 2, bruno omitted from next_order
      {:ok, s} = Core.give_up_game(playing, p2.id)
      {:ok, s} = Core.guess(s, owner.id, "s", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "o", ~U[2026-01-02 03:04:05Z])
      {:ok, w2} = Core.guess(s, owner.id, "l", ~U[2026-01-02 03:04:05Z])

      payload = MatchView.payload(w2, ["Clima"])
      assert {:ok, view} = MatchView.from_payload(scope_for(owner), payload)

      assert view.word_completion.closer_id == owner.id
      assert view.word_completion.next_player_id == p3.id
      assert view.word_completion.next_player_username == "caio"
      assert view.word_completion.next_player_position == 3

      assert view.word_completion.next_order == [
               %{id: p3.id, username: "caio", position: 3},
               %{id: owner.id, username: "lia", position: 1}
             ]

      # String-keyed JSONB reload projects identically
      stringified_events =
        Enum.map(w2.events, fn
          %{payload: %{} = map} = ev ->
            %{ev | payload: Map.new(map, fn {k, v} -> {to_string(k), v} end)}

          ev ->
            ev
        end)

      reloaded_payload = MatchView.payload(%{w2 | events: stringified_events}, ["Clima"])
      assert reloaded_payload.word_completion == payload.word_completion
    end

    test "word_completion says how many tries each player got back, also from a saved event" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")
      {:ok, state} = Core.new(owner, "Volta", 4) |> Core.join_game(owner)
      {:ok, state} = Core.join_game(state, guest)
      words = for w <- ~w(casa vento nuvem trovão), do: Word.new(w, "Clima", nil, "pt")

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([guest.id, owner.id])
        |> Core.start_game(owner.id)

      # lia misses twice and finds "a" and "s"; bruno closes "casa"
      completed =
        Enum.reduce(
          [{guest, "z"}, {owner, "x"}, {guest, "w"}, {owner, "a"}, {owner, "s"}, {owner, "k"}] ++
            [{guest, "c"}],
          playing,
          fn {player, letter}, acc ->
            {:ok, next} = Core.guess(acc, player.id, letter, ~U[2026-01-02 03:04:05Z])
            next
          end
        )

      completion = MatchView.payload(completed, ["Clima"]).word_completion
      assert completion.tries_restored == %{owner.id => 1}
      assert MatchView.tries_restored(completion, owner.id) == 1
      assert MatchView.tries_restored(completion, guest.id) == 0
      assert MatchView.tries_restored(completion, nil) == 0

      # The payload as Postgres gives it back, and one saved before tries came back
      saved =
        update_completed_payload(completed, &(&1 |> Jason.encode!() |> Jason.decode!()))

      assert MatchView.payload(saved, ["Clima"]).word_completion == completion

      old = update_completed_payload(saved, &Map.delete(&1, "tries_restored"))
      old_completion = MatchView.payload(old, ["Clima"]).word_completion
      assert old_completion == %{completion | tries_restored: %{}}
      assert MatchView.tries_restored(old_completion, owner.id) == 0
    end

    defp update_completed_payload(state, fun) do
      events =
        Enum.map(state.events, fn
          %{type: :word_completed} = event -> %{event | payload: fun.(event.payload)}
          event -> event
        end)

      %{state | events: events}
    end
  end

  describe "elimination and standings" do
    test "projects out_for_word elimination and hides word text" do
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
        |> Core.shuffle_players([owner.id, guest.id])
        |> Core.start_game(owner.id)

      # Lia scores 20 pts ('c', 'a'), then both take 5 alternating misses -> both at 1 life, Lia's turn
      {:ok, s} = Core.guess(playing, owner.id, "c", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "a", ~U[2026-01-02 03:04:05Z])

      s =
        Enum.reduce(
          [
            {owner.id, "z"},
            {guest.id, "x"},
            {owner.id, "b"},
            {guest.id, "d"},
            {owner.id, "f"},
            {guest.id, "g"},
            {owner.id, "h"},
            {guest.id, "j"},
            {owner.id, "k"},
            {guest.id, "m"}
          ],
          s,
          fn {pid, letter}, acc ->
            {:ok, next} = Core.guess(acc, pid, letter, ~U[2026-01-02 03:04:05Z])
            next
          end
        )

      # 6th miss for Lia -> eliminated with 20 pts locked, turn skips to Bruno (1 life left)
      {:ok, after_elim} = Core.guess(s, owner.id, "n", ~U[2026-01-02 03:04:05Z])

      assert Core.guess(after_elim, owner.id, "l", ~U[2026-01-02 03:04:05Z]) ==
               {:error, :not_player_turn}

      payload = MatchView.payload(after_elim, ["Escola"])
      refute inspect(payload) =~ "lição"
      assert payload.current_word_clue == %{category: "Escola", hint: "Dica secreta"}

      assert {:ok, owner_view} = MatchView.from_payload(scope_for(owner), payload)
      assert {:ok, guest_view} = MatchView.from_payload(scope_for(guest), payload)

      expected_elim = %{
        tick: after_elim.tick,
        player_id: owner.id,
        username: "lia",
        score: 20
      }

      assert owner_view.status == :playing
      assert owner_view.elimination == expected_elim
      assert guest_view.elimination == expected_elim
      assert owner_view.viewer_status == :out_for_word
      assert owner_view.viewer_lives == 0
      assert owner_view.your_turn? == false
      assert guest_view.your_turn? == true

      # Simulate PostgreSQL jsonb reload where event payload keys are strings
      stringified_events =
        Enum.map(after_elim.events, fn
          %{type: :player_out_for_word, payload: %{player_id: id}} = ev ->
            %{ev | payload: %{"player_id" => id}}

          ev ->
            ev
        end)

      summary = Core.to_game_summary(%{after_elim | events: stringified_events})
      from_db_view = MatchView.from_game_summary(scope_for(owner), state.id, summary, ["Escola"])
      assert from_db_view == owner_view

      # Next guess by Bruno clears transient elimination on the new tick
      {:ok, after_next} = Core.guess(after_elim, guest.id, "l", ~U[2026-01-02 03:04:05Z])

      {:ok, next_view} =
        MatchView.from_payload(scope_for(owner), MatchView.payload(after_next, ["Escola"]))

      assert next_view.elimination == nil
      assert next_view.viewer_status == :out_for_word
    end

    test "clears elimination on :game_over and computes competition-ranked standings/1" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")
      third = build_games_player("caio")

      {:ok, state} = Core.new(owner, "Todos caem", 4) |> Core.join_game(owner)
      {:ok, state} = Core.join_game(state, guest)
      {:ok, state} = Core.join_game(state, third)

      words = for w <- ~w(sol mar lua ceu paz luz), do: Word.new(w, "Natureza", nil, "pt")

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([guest.id, owner.id, third.id])
        |> Core.start_game(owner.id)

      # Bruno scores 10 ('s'), Lia scores 10 ('o'), Caio scores 0; everyone misses 6 times -> :game_over
      {:ok, s} = Core.guess(playing, guest.id, "s", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, guest.id, "z", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "o", ~U[2026-01-02 03:04:05Z])

      {:ok, s} = Core.give_up_game(s, guest.id)
      {:ok, s} = Core.give_up_game(s, owner.id)
      {:ok, game_over_state} = Core.give_up_game(s, third.id)

      assert game_over_state.status == :game_over

      assert Core.guess(game_over_state, guest.id, "l", ~U[2026-01-02 03:04:05Z]) ==
               {:error, :game_not_playing}

      {:ok, view} =
        MatchView.from_payload(scope_for(owner), MatchView.payload(game_over_state, []))

      assert view.status == :game_over
      assert view.elimination == nil
      assert view.your_turn? == false
      assert view.viewer_status == :dead

      assert MatchView.standings(view) == [
               %{
                 rank: 1,
                 player_index: 1,
                 id: guest.id,
                 username: "bruno",
                 score: 10,
                 lives: 0,
                 status: :dead,
                 completed_words_count: 0,
                 correct_letters_count: 1,
                 words_sat_out_count: 0,
                 elimination_reason: :gave_up,
                 eliminated_on_word: 1
               },
               %{
                 rank: 1,
                 player_index: 2,
                 id: owner.id,
                 username: "lia",
                 score: 10,
                 lives: 0,
                 status: :dead,
                 completed_words_count: 0,
                 correct_letters_count: 1,
                 words_sat_out_count: 0,
                 elimination_reason: :gave_up,
                 eliminated_on_word: 1
               },
               %{
                 rank: 3,
                 player_index: 3,
                 id: third.id,
                 username: "caio",
                 score: 0,
                 lives: 0,
                 status: :dead,
                 completed_words_count: 0,
                 correct_letters_count: 0,
                 words_sat_out_count: 0,
                 elimination_reason: :gave_up,
                 eliminated_on_word: 1
               }
             ]
    end

    test "projects word_unsolved for mid-match and final word" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")
      {:ok, state} = Core.new(owner, "Sem fechar", 4) |> Core.join_game(owner)
      {:ok, state} = Core.join_game(state, guest)

      words = [
        Word.new("lição", "Escola", "Dica secreta", "pt"),
        Word.new("sol", "Clima", nil, "pt"),
        Word.new("mar", "Clima", nil, "pt"),
        Word.new("lua", "Clima", nil, "pt")
      ]

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([owner.id, guest.id])
        |> Core.start_game(owner.id)

      # Trim to 2 words ("lição", "sol") after start_game validation
      playing = %{playing | game_words: Map.take(playing.game_words, [0, 1])}

      misses = [
        {owner.id, "z"},
        {guest.id, "x"},
        {owner.id, "b"},
        {guest.id, "d"},
        {owner.id, "f"},
        {guest.id, "g"},
        {owner.id, "h"},
        {guest.id, "j"},
        {owner.id, "k"},
        {guest.id, "m"},
        {owner.id, "n"},
        {guest.id, "p"}
      ]

      after_unsolved =
        Enum.reduce(misses, playing, fn {pid, l}, acc ->
          {:ok, next} = Core.guess(acc, pid, l, ~U[2026-01-02 03:04:05Z])
          next
        end)

      payload = MatchView.payload(after_unsolved, ["Escola", "Clima"])
      refute inspect(payload) =~ "Dica secreta"
      assert {:ok, view} = MatchView.from_payload(scope_for(owner), payload)

      assert view.status == :playing
      assert view.elimination == nil
      assert view.word_number == 2
      assert view.viewer_status == :alive
      assert view.viewer_lives == 6

      assert view.word_unsolved == %{
               tick: after_unsolved.tick,
               word: "lição",
               letters: [
                 {:found, "l"},
                 {:found, "i"},
                 {:found, "ç"},
                 {:found, "ã"},
                 {:found, "o"}
               ],
               category: "Escola",
               next_player_id: guest.id,
               next_player_username: "bruno",
               next_player_position: 2,
               next_word_number: 2,
               total_words: 2,
               final_word?: false
             }

      # Verify JSONB string-key parity
      stringified_events =
        Enum.map(after_unsolved.events, fn
          %{type: :word_unsolved, payload: %{} = map} = ev ->
            %{ev | payload: Map.new(map, fn {k, v} -> {to_string(k), v} end)}

          ev ->
            ev
        end)

      from_db =
        MatchView.from_game_summary(
          scope_for(owner),
          state.id,
          Core.to_game_summary(%{after_unsolved | events: stringified_events}),
          ["Escola", "Clima"]
        )

      assert from_db == view

      # Both miss 6 times on final word 2 ("sol") -> :finished + final_word?: true
      w2_misses = [
        {guest.id, "z"},
        {owner.id, "x"},
        {guest.id, "b"},
        {owner.id, "d"},
        {guest.id, "f"},
        {owner.id, "g"},
        {guest.id, "h"},
        {owner.id, "j"},
        {guest.id, "k"},
        {owner.id, "m"},
        {guest.id, "n"},
        {owner.id, "p"}
      ]

      final_state =
        Enum.reduce(w2_misses, after_unsolved, fn {pid, l}, acc ->
          {:ok, next} = Core.guess(acc, pid, l, ~U[2026-01-02 03:04:05Z])
          next
        end)

      {:ok, final_view} =
        MatchView.from_payload(
          scope_for(owner),
          MatchView.payload(final_state, ["Escola", "Clima"])
        )

      assert final_view.status == :finished
      assert final_view.elimination == nil

      assert final_view.word_unsolved == %{
               tick: final_state.tick,
               word: "sol",
               letters: [{:found, "s"}, {:found, "o"}, {:found, "l"}],
               category: "Clima",
               next_player_id: nil,
               next_player_username: nil,
               next_player_position: nil,
               next_word_number: nil,
               total_words: 2,
               final_word?: true
             }
    end

    test "projects give_up with word_unsolved on final word" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")

      {:ok, state} = Core.new(owner, "Final", 4) |> Core.join_game(owner)
      {:ok, state} = Core.join_game(state, guest)
      words = for w <- ~w(sol mar ceu lua), do: Word.new(w, "Clima", nil, "pt")

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([owner.id, guest.id])
        |> Core.start_game(owner.id)

      w1_to_w3 =
        Enum.map(~w(s o l), &{owner.id, &1}) ++
          Enum.map(~w(m a r), &{guest.id, &1}) ++
          Enum.map(~w(c e u), &{owner.id, &1})

      s =
        Enum.reduce(w1_to_w3, playing, fn {pid, l}, acc ->
          elem(Core.guess(acc, pid, l, ~U[2026-01-02 03:04:05Z]), 1)
        end)

      # Word 4 ("lua") opens with guest; guest sits out, then owner gives up
      s =
        Enum.reduce(
          [
            {guest.id, "z"},
            {owner.id, "x"},
            {guest.id, "b"},
            {owner.id, "d"},
            {guest.id, "f"},
            {owner.id, "g"},
            {guest.id, "h"},
            {owner.id, "j"},
            {guest.id, "k"},
            {owner.id, "m"},
            {guest.id, "n"}
          ],
          s,
          fn {pid, l}, acc -> elem(Core.guess(acc, pid, l, ~U[2026-01-02 03:04:05Z]), 1) end
        )

      {:ok, ended} = Core.give_up_game(s, owner.id)

      {:ok, view} =
        MatchView.from_payload(scope_for(owner), MatchView.payload(ended, ["Clima"]))

      assert view.status == :finished
      assert view.word_unsolved.final_word? == true
      assert view.give_up == %{tick: ended.tick, player_id: owner.id, username: "lia", score: 120}
    end
  end

  describe "leaders" do
    test "leaders/1 returns the sole leader, or every player tied at rank 1" do
      tied = %MatchView{
        players: [
          %{id: "p1", username: "bruno", score: 10, lives: 0, status: :dead},
          %{id: "p2", username: "lia", score: 10, lives: 0, status: :dead},
          %{id: "p3", username: "caio", score: 0, lives: 0, status: :dead}
        ]
      }

      assert Enum.map(MatchView.leaders(tied), & &1.username) == ["bruno", "lia"]

      single = %MatchView{
        players: [
          %{id: "p1", username: "bruno", score: 50, lives: 0, status: :dead},
          %{id: "p2", username: "lia", score: 20, lives: 0, status: :dead},
          %{id: "p3", username: "caio", score: 0, lives: 0, status: :dead}
        ]
      }

      assert [%{rank: 1, username: "bruno", score: 50}] = MatchView.leaders(single)
      assert MatchView.leaders(%MatchView{players: []}) == []
    end
  end

  describe "viewer_score and give_up" do
    test "projects viewer_score and transient :player_gave_up across atom and DB string keys, clears on next tick and :game_over, and never leaks word" do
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
        |> Core.shuffle_players([owner.id, guest.id])
        |> Core.start_game(owner.id)

      # Lia scores 20 pts ('c', 'a'), then gives up on her turn
      {:ok, s} = Core.guess(playing, owner.id, "c", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "a", ~U[2026-01-02 03:04:05Z])
      {:ok, after_give_up} = Core.give_up_game(s, owner.id)

      payload = MatchView.payload(after_give_up, ["Escola"])
      refute inspect(payload) =~ "lição"
      assert payload.current_word_clue == %{category: "Escola", hint: "Dica secreta"}

      assert {:ok, owner_view} = MatchView.from_payload(scope_for(owner), payload)
      assert {:ok, guest_view} = MatchView.from_payload(scope_for(guest), payload)

      expected_give_up = %{
        tick: after_give_up.tick,
        player_id: owner.id,
        username: "lia",
        score: 20
      }

      assert owner_view.viewer_score == 20
      assert guest_view.viewer_score == 0
      assert owner_view.give_up == expected_give_up
      assert guest_view.give_up == expected_give_up
      assert owner_view.elimination == nil
      assert guest_view.elimination == nil
      assert owner_view.viewer_status == :dead
      assert owner_view.viewer_lives == 0
      assert owner_view.your_turn? == false
      assert guest_view.your_turn? == true

      # PostgreSQL JSONB reload with string key "player_id" projects identically
      stringified_events =
        Enum.map(after_give_up.events, fn
          %{type: :player_gave_up, payload: %{player_id: id}} = ev ->
            %{ev | payload: %{"player_id" => id}}

          ev ->
            ev
        end)

      summary = Core.to_game_summary(%{after_give_up | events: stringified_events})
      from_db_view = MatchView.from_game_summary(scope_for(owner), state.id, summary, ["Escola"])
      assert from_db_view == owner_view

      # Next guess by Bruno clears transient give_up on the new tick
      {:ok, after_guess} = Core.guess(after_give_up, guest.id, "l", ~U[2026-01-02 03:04:05Z])

      {:ok, next_view} =
        MatchView.from_payload(scope_for(owner), MatchView.payload(after_guess, ["Escola"]))

      assert next_view.give_up == nil
      assert next_view.viewer_score == 20
      assert next_view.viewer_status == :dead

      # Last remaining player (Bruno) gives up -> :game_over, give_up is nil, Lia leads
      {:ok, ended} = Core.give_up_game(after_guess, guest.id)

      {:ok, ended_view} =
        MatchView.from_payload(scope_for(guest), MatchView.payload(ended, ["Escola"]))

      assert ended_view.status == :game_over
      assert ended_view.give_up == nil
      assert ended_view.elimination == nil
      assert ended_view.viewer_score == 10
      assert [%{username: "lia", score: 20}] = MatchView.leaders(ended_view)
    end
  end

  describe "moves projection" do
    test "projects newest-first moves across words, atom and DB string keys, parity between summary and payload, ignores removed players, and never leaks answer" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")

      {:ok, state} =
        Core.new(owner, "Noite de palavras", 4, word_options: [language: "pt", category_ids: []])
        |> Core.join_game(owner)

      {:ok, state} = Core.join_game(state, guest)

      words = [
        Word.new("lição", "Escola", "Dica secreta", "pt"),
        Word.new("vento", "Clima", "Segunda dica", "pt"),
        Word.new("nuvem", "Clima", nil, "pt"),
        Word.new("trovão", "Clima", nil, "pt")
      ]

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([guest.id, owner.id])
        |> Core.start_game(owner.id)

      # Initial match has empty moves
      {:ok, initial_view} =
        MatchView.from_payload(scope_for(guest), MatchView.payload(playing, ["Escola"]))

      assert initial_view.moves == []

      # Move 1: bruno hits C (+10) -> keeps turn
      {:ok, s1} = Core.guess(playing, guest.id, "c", ~U[2026-01-02 03:04:05Z])
      # Move 2: bruno misses Z (errou) -> turn passes to lia
      {:ok, s2} = Core.guess(s1, guest.id, "z", ~U[2026-01-02 03:04:05Z])
      # Move 3: lia hits A (+10) -> keeps turn
      {:ok, s3} = Core.guess(s2, owner.id, "a", ~U[2026-01-02 03:04:05Z])
      # Move 4: lia misses X (errou) -> turn passes to bruno
      {:ok, s4} = Core.guess(s3, owner.id, "x", ~U[2026-01-02 03:04:05Z])
      # Complete word 1 ("lição"): bruno hits L (+10), I (+10), O (+10 letter + 50 bonus = +60)
      {:ok, s5} = Core.guess(s4, guest.id, "l", ~U[2026-01-02 03:04:05Z])
      {:ok, s6} = Core.guess(s5, guest.id, "i", ~U[2026-01-02 03:04:05Z])
      {:ok, s7} = Core.guess(s6, guest.id, "o", ~U[2026-01-02 03:04:05Z])
      # Word 2 ("vento"): lia opens and misses Q (errou)
      {:ok, s8} = Core.guess(s7, owner.id, "q", ~U[2026-01-02 03:04:05Z])

      payload = MatchView.payload(s8, ["Escola"])
      refute inspect(payload) =~ "vento"
      refute inspect(payload) =~ "Dica secreta"
      assert payload.current_word_clue == %{category: "Clima", hint: "Segunda dica"}

      {:ok, guest_view} = MatchView.from_payload(scope_for(guest), payload)
      {:ok, owner_view} = MatchView.from_payload(scope_for(owner), payload)

      expected_moves = [
        %{
          tick: s8.tick,
          kind: :wrong,
          player_id: owner.id,
          username: "lia",
          player_index: 2,
          letter: "Q",
          points: 0,
          snapped?: false
        },
        %{
          tick: s7.tick,
          kind: :correct,
          player_id: guest.id,
          username: "bruno",
          player_index: 1,
          letter: "O",
          points: 60,
          snapped?: false
        },
        %{
          tick: s6.tick,
          kind: :correct,
          player_id: guest.id,
          username: "bruno",
          player_index: 1,
          letter: "I",
          points: 10,
          snapped?: false
        },
        %{
          tick: s5.tick,
          kind: :correct,
          player_id: guest.id,
          username: "bruno",
          player_index: 1,
          letter: "L",
          points: 10,
          snapped?: false
        },
        %{
          tick: s4.tick,
          kind: :wrong,
          player_id: owner.id,
          username: "lia",
          player_index: 2,
          letter: "X",
          points: 0,
          snapped?: false
        },
        %{
          tick: s3.tick,
          kind: :correct,
          player_id: owner.id,
          username: "lia",
          player_index: 2,
          letter: "A",
          points: 10,
          snapped?: false
        },
        %{
          tick: s2.tick,
          kind: :wrong,
          player_id: guest.id,
          username: "bruno",
          player_index: 1,
          letter: "Z",
          points: 0,
          snapped?: false
        },
        %{
          tick: s1.tick,
          kind: :correct,
          player_id: guest.id,
          username: "bruno",
          player_index: 1,
          letter: "C",
          points: 10,
          snapped?: false
        }
      ]

      assert guest_view.moves == expected_moves
      assert owner_view.moves == expected_moves

      # Summary projection (initial load / reload) matches payload projection identically
      summary_view =
        MatchView.from_game_summary(
          scope_for(owner),
          state.id,
          Core.to_game_summary(s8),
          ["Escola"]
        )

      assert summary_view == owner_view

      # Simulate PostgreSQL JSONB reload (string keys, reversed same-tick event order)
      stringified_events =
        s8.events
        |> Enum.reverse()
        |> Enum.map(fn ev ->
          case ev.payload do
            %{} = map -> %{ev | payload: Map.new(map, fn {k, v} -> {to_string(k), v} end)}
            other -> %{ev | payload: other}
          end
        end)

      reloaded_summary = Core.to_game_summary(%{s8 | events: stringified_events})

      reloaded_view =
        MatchView.from_game_summary(scope_for(owner), state.id, reloaded_summary, ["Escola"])

      assert reloaded_view.moves == expected_moves

      # Deleted player mid-match: moves by removed player are dropped safely without crashing
      {:changed, after_remove} = Core.remove_player(s8, guest.id)

      {:ok, remaining_view} =
        MatchView.from_payload(scope_for(owner), MatchView.payload(after_remove, ["Escola"]))

      assert Enum.map(remaining_view.moves, &{&1.username, &1.player_index, &1.letter, &1.kind}) ==
               [{"lia", 1, "Q", :wrong}, {"lia", 1, "X", :wrong}, {"lia", 1, "A", :correct}]
    end

    test "MAX-108: snapped? marks only the miss that empties a rope, even when it ends the word" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")
      {:ok, state} = Core.new(owner, "Cordas", 4) |> Core.join_game(owner)
      {:ok, state} = Core.join_game(state, guest)
      words = for w <- ~w(sol mar lua vento), do: Word.new(w, "Clima", nil, "pt")

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([owner.id, guest.id])
        |> Core.start_game(owner.id)

      # Six misses each, in turns: lia's sixth is P; bruno's sixth, Q, also ends the word.
      misses = Enum.zip(Stream.cycle([owner.id, guest.id]), ~w(b c d e f g h i j k p q))

      ended =
        Enum.reduce(misses, playing, fn {player_id, letter}, acc ->
          {:ok, next} = Core.guess(acc, player_id, letter, ~U[2026-01-02 03:04:05Z])
          next
        end)

      {:ok, view} = MatchView.from_payload(scope_for(owner), MatchView.payload(ended, ["Clima"]))

      assert for(%{snapped?: true, letter: letter} <- view.moves, do: letter) == ["Q", "P"]
      assert Enum.count(view.moves, &(&1.snapped? == false)) == 10
      # The word ended and the ropes are new: lives alone would not tell.
      assert view.word_number == 2
      assert Enum.map(view.players, & &1.lives) == [6, 6]
    end

    property "moves are always strictly descending by tick and match total guesses made in the match" do
      check all letters <-
                  list_of(member_of(~w(a b c d e f g h i j k l m n o p q r s t u v w x y z)),
                    max_length: 12
                  ) do
        owner = build_games_player("lia")
        guest = build_games_player("bruno")
        {:ok, state} = Core.new(owner, "Prop", 4) |> Core.join_game(owner)
        {:ok, state} = Core.join_game(state, guest)
        words = for w <- ~w(abcdef ghijkl mnopqr stuvwx), do: Word.new(w, "Letters", nil, "en")

        {:ok, playing} =
          state
          |> Core.set_words(words)
          |> Core.shuffle_players([owner.id, guest.id])
          |> Core.start_game(owner.id)

        {final_state, accepted_count} =
          Enum.reduce(letters, {playing, 0}, fn letter, {acc, count} ->
            case Core.get_current_player(acc) do
              %{id: actor_id} ->
                case Core.guess(acc, actor_id, letter, ~U[2026-01-02 03:04:05Z]) do
                  {:ok, next} -> {next, count + 1}
                  {:error, _reason} -> {acc, count}
                end

              nil ->
                {acc, count}
            end
          end)

        {:ok, view} =
          MatchView.from_payload(scope_for(owner), MatchView.payload(final_state, []))

        ticks = Enum.map(view.moves, & &1.tick)
        assert length(view.moves) == accepted_count
        assert ticks == Enum.sort(ticks, :desc)
        assert length(Enum.uniq(ticks)) == length(ticks)
      end
    end
  end

  describe "server-computed standings and completed_words" do
    test "compute_standings/3 assigns shared competition ranks (1, 1, 3 and 1, 2, 2, 4) in drawn turn order" do
      players = [
        %{id: "p1", username: "bruno", score: 120, lives: 6, status: :alive},
        %{id: "p2", username: "lia", score: 120, lives: 5, status: :alive},
        %{id: "p3", username: "caio", score: 60, lives: 0, status: :dead},
        %{id: "p4", username: "duda", score: 60, lives: 4, status: :alive},
        %{id: "p5", username: "eva", score: 10, lives: 0, status: :dead}
      ]

      completed = [
        %{position: 1, text: "sol", category: "Clima", finished_by_id: "p2"},
        %{position: 2, text: "mar", category: "Clima", finished_by_id: "p2"},
        %{position: 3, text: "lua", category: "Clima", finished_by_id: "p1"}
      ]

      eliminations = %{
        "p3" => %{reason: :rope_snapped, word_number: 2},
        "p5" => %{reason: :gave_up, word_number: 3}
      }

      standings = MatchView.compute_standings(players, completed, eliminations)

      assert Enum.map(standings, &{&1.rank, &1.username, &1.player_index, &1.score}) == [
               {1, "bruno", 1, 120},
               {1, "lia", 2, 120},
               {3, "caio", 3, 60},
               {3, "duda", 4, 60},
               {5, "eva", 5, 10}
             ]

      assert Enum.map(
               standings,
               &{&1.username, &1.completed_words_count, &1.elimination_reason,
                &1.eliminated_on_word}
             ) == [
               {"bruno", 1, nil, nil},
               {"lia", 2, nil, nil},
               {"caio", 0, :rope_snapped, 2},
               {"duda", 0, nil, nil},
               {"eva", 0, :gave_up, 3}
             ]
    end

    test "compute_standings includes sit-outs and correct letters" do
      players = [
        %{id: "p1", username: "lia", score: 340, lives: 6, status: :alive},
        %{id: "p2", username: "duda", score: 90, lives: 6, status: :alive},
        %{id: "p3", username: "caio", score: 40, lives: 0, status: :dead}
      ]

      completed = [
        %{position: 1, text: "sol", category: "Clima", finished_by_id: "p1"},
        %{position: 2, text: "mar", category: "Clima", finished_by_id: "p2"}
      ]

      eliminations = %{"p3" => %{reason: :gave_up, word_number: 2}}

      stats = %{
        correct_letters: %{"p1" => 18, "p2" => 5, "p3" => 4},
        sit_outs: %{"p2" => 2}
      }

      standings = MatchView.compute_standings(players, completed, eliminations, stats)

      assert Enum.map(
               standings,
               &{&1.username, &1.completed_words_count, &1.correct_letters_count,
                &1.words_sat_out_count, &1.elimination_reason}
             ) == [
               {"lia", 1, 18, 0, nil},
               {"duda", 1, 5, 2, nil},
               {"caio", 0, 4, 0, :gave_up}
             ]
    end

    test "projects standings and completed_words identically via payload and summary, and handles deleted closer safely" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")
      third = build_games_player("caio")

      {:ok, state} = Core.new(owner, "Placar", 4) |> Core.join_game(owner)
      {:ok, state} = Core.join_game(state, guest)
      {:ok, state} = Core.join_game(state, third)

      words =
        for w <- ~w(sol mar lua céu paz luz), do: Word.new(w, "Natureza", "Dica secreta", "pt")

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([guest.id, owner.id, third.id])
        |> Core.start_game(owner.id)

      # Bruno closes "sol" (60), Lia opens and closes "mar" (60), Caio opens "lua" and gives up
      {:ok, s} = Core.guess(playing, guest.id, "s", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, guest.id, "o", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, guest.id, "l", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "m", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "a", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.guess(s, owner.id, "r", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = Core.give_up_game(s, third.id)

      # Bruno completes remaining 4 words ("lua", "céu", "paz", "luz") -> :finished
      remaining =
        Enum.map(~w(l u a), &{guest.id, &1}) ++
          Enum.map(~w(c e u), &{guest.id, &1}) ++
          [{owner.id, "x"} | Enum.map(~w(p a z), &{guest.id, &1})] ++
          Enum.map(~w(l u z), &{guest.id, &1})

      finished =
        Enum.reduce(remaining, s, fn {pid, letter}, acc ->
          {:ok, next} = Core.guess(acc, pid, letter, ~U[2026-01-02 03:04:05Z])
          next
        end)

      assert finished.status == :finished

      payload = MatchView.payload(finished, ["Natureza"])
      assert is_list(payload.standings)
      assert is_list(payload.completed_words)
      refute inspect(payload) =~ "Dica secreta"
      assert payload.current_word_clue == %{category: nil, hint: nil}

      {:ok, from_payload} = MatchView.from_payload(scope_for(owner), payload)

      from_summary =
        MatchView.from_game_summary(
          scope_for(owner),
          state.id,
          Core.to_game_summary(finished),
          ["Natureza"]
        )

      assert from_summary == from_payload
      assert MatchView.standings(from_payload) == from_payload.standings

      assert Enum.map(
               from_payload.standings,
               &{&1.rank, &1.username, &1.completed_words_count, &1.status, &1.elimination_reason,
                &1.eliminated_on_word}
             ) == [
               {1, "bruno", 5, :alive, nil, nil},
               {2, "lia", 1, :alive, nil, nil},
               {3, "caio", 0, :dead, :gave_up, 3}
             ]

      assert Enum.map(
               from_payload.completed_words,
               &{&1.position, &1.text, &1.category, &1.closer_username, &1.closer_player_index}
             ) == [
               {1, "sol", "Natureza", "bruno", 1},
               {2, "mar", "Natureza", "lia", 2},
               {3, "lua", "Natureza", "bruno", 1},
               {4, "céu", "Natureza", "bruno", 1},
               {5, "paz", "Natureza", "bruno", 1},
               {6, "luz", "Natureza", "bruno", 1}
             ]

      # A finished match keeps a removed player and their closer attribution (MAX-88)
      assert Core.remove_player(finished, owner.id) == :unchanged

      {:ok, kept_view} =
        MatchView.from_payload(scope_for(guest), MatchView.payload(finished, ["Natureza"]))

      assert Enum.find(kept_view.completed_words, &(&1.text == "mar")).closer_username == "lia"

      # A legacy missing-seat closer still renders safely with closer_username: nil
      without_closer_seat = %{
        finished
        | game_players:
            Map.reject(finished.game_players, fn {_pos, gp} -> gp.player.id == owner.id end)
      }

      {:ok, remaining_view} =
        MatchView.from_payload(
          scope_for(guest),
          MatchView.payload(without_closer_seat, ["Natureza"])
        )

      mar_word = Enum.find(remaining_view.completed_words, &(&1.text == "mar"))
      assert mar_word.closer_username == nil
      assert mar_word.closer_player_index == nil
    end

    property "compute_standings/3 always produces non-increasing scores, valid competition ranks, and preserves turn order on ties" do
      check all scores <- list_of(integer(0..300), min_length: 1, max_length: 6) do
        players =
          scores
          |> Enum.with_index(1)
          |> Enum.map(fn {score, idx} ->
            %{id: "p#{idx}", username: "u#{idx}", score: score, lives: 6, status: :alive}
          end)

        standings = MatchView.compute_standings(players, [], %{})
        assert length(standings) == length(players)

        standings
        |> Enum.with_index(1)
        |> Enum.reduce(nil, fn {entry, pos}, prev ->
          case prev do
            nil ->
              assert entry.rank == 1

            prev_entry ->
              assert prev_entry.score >= entry.score

              if prev_entry.score == entry.score do
                assert entry.rank == prev_entry.rank
                assert prev_entry.player_index < entry.player_index
              else
                assert entry.rank == pos
              end
          end

          entry
        end)
      end
    end
  end

  describe "owner metadata" do
    test "projects owner_id, owner_username, and is_owner? in summary and payload projections" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")
      {:ok, state} = Core.new(owner, "Sala", 4) |> Core.join_game(owner)
      {:ok, state} = Core.join_game(state, guest)
      words = for w <- ~w(sol mar lua céu), do: Word.new(w, "Clima", nil, "pt")

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([owner.id, guest.id])
        |> Core.start_game(owner.id)

      {:ok, s} = Core.give_up_game(playing, owner.id)
      {:ok, ended} = Core.give_up_game(s, guest.id)

      payload = MatchView.payload(ended, ["Clima"])
      assert payload.owner_id == owner.id
      assert payload.owner_username == "lia"

      {:ok, owner_view} = MatchView.from_payload(scope_for(owner), payload)
      {:ok, guest_view} = MatchView.from_payload(scope_for(guest), payload)

      assert owner_view.owner_id == owner.id
      assert owner_view.owner_username == "lia"
      assert owner_view.is_owner? == true

      assert guest_view.owner_id == owner.id
      assert guest_view.owner_username == "lia"
      assert guest_view.is_owner? == false

      summary_view =
        MatchView.from_game_summary(scope_for(guest), ended.id, Core.to_game_summary(ended), [
          "Clima"
        ])

      assert summary_view == guest_view

      # Ownership transfer updates owner metadata
      {:ok, transferred} = Core.transfer_ownership_to_player(ended, owner.id, guest.id)

      {:ok, new_owner_view} =
        MatchView.from_payload(scope_for(guest), MatchView.payload(transferred, ["Clima"]))

      assert new_owner_view.owner_id == guest.id
      assert new_owner_view.owner_username == "bruno"
      assert new_owner_view.is_owner? == true
    end

    test "last_word?/1 checks word_number against total_words" do
      base = %MatchView{
        id: "g1",
        name: "Sala",
        status: :playing,
        max_players: 4,
        player_count: 2,
        players: [],
        category_names: [],
        total_words: 4,
        word_number: 4,
        current_word_letters: [],
        current_word_letter_count: 0,
        your_turn?: false
      }

      assert MatchView.last_word?(base)
      refute MatchView.last_word?(%{base | word_number: 3})
      refute MatchView.last_word?(%{base | word_number: nil, status: :finished})
      refute MatchView.last_word?(%{base | total_words: 0, word_number: 0})
    end
  end

  describe "turn countdown" do
    test "carries the room's limit, the turn's deadline, and who just ran out of time" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")

      {:ok, state} =
        Core.new(owner, "Sala", 4, word_options: [language: "pt", category_ids: []])
        |> Core.join_game(owner)

      {:ok, state} = Core.join_game(state, guest)

      words = [
        Word.new("vento", "Clima", nil, "pt"),
        Word.new("nuvem", "Clima", nil, "pt"),
        Word.new("trovão", "Clima", nil, "pt"),
        Word.new("chuva", "Clima", nil, "pt")
      ]

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([guest.id, owner.id])
        |> Core.start_game(owner.id)

      deadline = ~U[2030-01-01 12:00:30Z]
      playing = %{playing | turn_seconds: 30, turn_deadline_at: deadline}

      view =
        MatchView.from_game_summary(scope_for(owner), state.id, Core.to_game_summary(playing), [
          "Clima"
        ])

      assert view.turn_timer.seconds == 30
      assert view.turn_timer.deadline_at == deadline
      assert view.turn_timer.timeout == nil

      {:ok, timed_out} = GameLogic.time_out_turn(playing, deadline, deadline)

      {:ok, owner_view} =
        MatchView.from_payload(scope_for(owner), MatchView.payload(timed_out, ["Clima"]))

      assert owner_view.turn_timer.timeout.player_id == guest.id
      assert owner_view.turn_timer.timeout.username == "bruno"
      assert owner_view.current_player_id == owner.id
    end
  end

  describe "offline countdown" do
    defp offline_match do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")

      {:ok, state} =
        Core.new(owner, "Sala", 4, word_options: [language: "pt", category_ids: []])
        |> Core.join_game(owner)

      {:ok, state} = Core.join_game(state, guest)

      words = [
        Word.new("vento", "Clima", nil, "pt"),
        Word.new("nuvem", "Clima", nil, "pt"),
        Word.new("trovão", "Clima", nil, "pt"),
        Word.new("chuva", "Clima", nil, "pt")
      ]

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([guest.id, owner.id])
        |> Core.start_game(owner.id)

      %{playing: playing, owner: owner, guest: guest, game_id: state.id}
    end

    defp seat(id, name, status, offline?),
      do: %{id: id, username: name, score: 0, lives: 6, status: status, offline?: offline?}

    test "D-9: a room with no limit shows the offline player's countdown, then the skip and why" do
      %{playing: playing, owner: owner, guest: guest, game_id: game_id} = offline_match()
      deadline = ~U[2030-01-01 12:00:30Z]
      away = %{Core.put_offline_players(playing, [owner.id]) | turn_deadline_at: deadline}

      view =
        MatchView.from_game_summary(scope_for(owner), game_id, Core.to_game_summary(away), [
          "Clima"
        ])

      assert view.turn_timer == %{seconds: 30, deadline_at: deadline, timeout: nil}

      {:ok, skipped} = GameLogic.time_out_turn(away, deadline, deadline)

      {:ok, owner_view} =
        MatchView.from_payload(
          scope_for(owner),
          MatchView.payload(%{skipped | turn_deadline_at: nil}, ["Clima"])
        )

      assert owner_view.turn_timer.deadline_at == nil
      assert owner_view.turn_timer.timeout.player_id == guest.id
      assert owner_view.turn_timer.timeout.username == "bruno"
      assert owner_view.turn_timer.timeout.offline? == true
    end

    test "D-9: the missed turn of a player who was online is not an offline skip" do
      %{playing: playing, owner: owner} = offline_match()
      deadline = ~U[2030-01-01 12:00:30Z]
      timed = %{playing | turn_seconds: 30, turn_deadline_at: deadline}

      {:ok, timed_out} = GameLogic.time_out_turn(timed, deadline, deadline)

      {:ok, view} =
        MatchView.from_payload(scope_for(owner), MatchView.payload(timed_out, ["Clima"]))

      assert view.turn_timer.timeout.offline? == false
    end

    test "D-9: names the offline player on turn and the next player who can play" do
      view = %MatchView{
        status: :playing,
        current_player_id: "p2",
        players: [
          seat("p1", "lia", :alive, false),
          seat("p2", "bruno", :alive, true),
          seat("p3", "caio", :dead, false)
        ]
      }

      assert MatchView.offline_turn(view) == %{name: "bruno", next: "lia"}

      nobody_else = %{
        view
        | players: [
            seat("p1", "lia", :out_for_word, false),
            seat("p2", "bruno", :alive, true),
            seat("p3", "caio", :dead, false)
          ]
      }

      assert MatchView.offline_turn(nobody_else) == %{name: "bruno", next: nil}
      assert MatchView.offline_turn(%{view | current_player_id: "p1"}) == nil
      assert MatchView.offline_turn(%{view | status: :finished}) == nil
    end

    test "D-9: the countdown ring of an offline turn counts 30 s, whatever the limit" do
      view = %MatchView{
        status: :playing,
        current_player_id: "p2",
        players: [seat("p1", "lia", :alive, false), seat("p2", "bruno", :alive, true)],
        turn_timer: %{seconds: 90, deadline_at: nil, timeout: nil}
      }

      assert MatchView.countdown_seconds(view) == 30
      assert MatchView.countdown_seconds(%{view | current_player_id: "p1"}) == 90
      assert MatchView.countdown_seconds(%{view | turn_timer: nil}) == nil
    end
  end

  describe "current_word_clue" do
    defp clue_match(words) do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")

      {:ok, state} =
        Core.new(owner, "Sala", 4, word_options: [language: "pt", category_ids: []])
        |> Core.join_game(owner)

      {:ok, state} = Core.join_game(state, guest)

      {:ok, playing} =
        state
        |> Core.set_words(words)
        |> Core.shuffle_players([guest.id, owner.id])
        |> Core.start_game(owner.id)

      %{playing: playing, owner: owner, guest: guest, game_id: state.id}
    end

    test "carries the category and hint of the word in play, never another word's hint" do
      %{playing: playing, owner: owner, guest: guest, game_id: game_id} =
        clue_match([
          Word.new("sol", "Clima", "Brilha de dia", "pt"),
          Word.new("lua", "Espaço", "Aparece à noite", "pt"),
          Word.new("mar", "Clima", nil, "pt"),
          Word.new("céu", "Clima", nil, "pt")
        ])

      categories = ["Clima", "Espaço"]
      first = MatchView.payload(playing, categories)

      assert first.current_word_clue == %{category: "Clima", hint: "Brilha de dia"}
      refute inspect(first) =~ "Aparece à noite"

      assert {:ok, first_view} = MatchView.from_payload(scope_for(owner), first)
      assert first_view.current_word_clue == %{category: "Clima", hint: "Brilha de dia"}

      summary_view =
        MatchView.from_game_summary(
          scope_for(guest),
          game_id,
          Core.to_game_summary(playing),
          categories
        )

      assert summary_view.current_word_clue == first_view.current_word_clue

      now = ~U[2026-01-02 03:04:05Z]
      {:ok, after_s} = Core.guess(playing, guest.id, "s", now)
      {:ok, after_o} = Core.guess(after_s, guest.id, "o", now)
      {:ok, closed} = Core.guess(after_o, guest.id, "l", now)

      second = MatchView.payload(closed, categories)

      assert second.word_number == 2
      assert second.current_word_clue == %{category: "Espaço", hint: "Aparece à noite"}
      refute inspect(second) =~ "Brilha de dia"

      assert {:ok, second_view} = MatchView.from_payload(scope_for(guest), second)
      assert second_view.current_word_clue == %{category: "Espaço", hint: "Aparece à noite"}
    end

    test "a blank hint reads as no hint and a padded one is trimmed" do
      for {raw, expected} <- [{"   ", nil}, {"", nil}, {"  Brilha de dia \n", "Brilha de dia"}] do
        %{playing: playing} =
          clue_match([
            Word.new("sol", "Clima", raw, "pt"),
            Word.new("lua", "Clima", nil, "pt"),
            Word.new("mar", "Clima", nil, "pt"),
            Word.new("céu", "Clima", nil, "pt")
          ])

        assert MatchView.payload(playing, ["Clima"]).current_word_clue ==
                 %{category: "Clima", hint: expected},
               "hint #{inspect(raw)}"
      end
    end
  end

  describe "put_offline/2" do
    test "DONE-1: marks the listed players offline and every other player online" do
      view = MatchView.put_offline(offline_view(), MapSet.new(["p2"]))

      assert Enum.map(view.players, &{&1.id, &1.offline?}) ==
               [{"p1", false}, {"p2", true}, {"p3", false}]

      assert without_offline(view.players) == without_offline(offline_view().players)
    end

    property "LAW-1: only the players in the set are offline, and nothing else changes" do
      check all offline <-
                  uniq_list_of(member_of(["p1", "p2", "p3", "p9"]),
                    max_length: 4,
                    max_tries: 1_000
                  ) do
        set = MapSet.new(offline)
        view = MatchView.put_offline(offline_view(), set)

        for player <- view.players,
            do: assert(player.offline? == MapSet.member?(set, player.id))

        assert %{view | players: []} == %{offline_view() | players: []}
        assert without_offline(view.players) == without_offline(offline_view().players)
      end
    end
  end
end
