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
               %{id: guest.id, username: "bruno"},
               %{id: owner.id, username: "lia"}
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
end
