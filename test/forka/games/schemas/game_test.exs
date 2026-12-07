defmodule Forka.Games.Schemas.GameTest do
  use ExUnit.Case, async: true

  alias Forka.Games.Core.GameLogic
  alias Forka.Games.Schemas.Event
  alias Forka.Games.Schemas.Game
  alias Forka.Games.Schemas.GamePlayer
  alias Forka.Games.Schemas.GameWord
  alias Forka.Games.Schemas.Word

  import Forka.TestHelpers

  describe "to_game_state/1" do
    test "maps removed opener at 0 with seats 1 and 2 to predecessor" do
      removed_a = build_games_player("ana")
      p_b = build_games_player("bruno")
      p_c = build_games_player("caio")

      game = %Game{
        id: UUID.uuid4(),
        name: "Sala",
        status: :playing,
        max_players: 4,
        tick: 4,
        current_game_word_index: 0,
        current_game_player_index: 1,
        owner: p_b,
        owner_id: p_b.id,
        game_players: [
          %{GamePlayer.new(p_b) | player_id: p_b.id, position: 1},
          %{GamePlayer.new(p_c) | player_id: p_c.id, position: 2}
        ],
        game_words: [
          %{GameWord.new(Word.new("sol", "Clima", nil, "pt")) | position: 0},
          %{GameWord.new(Word.new("mar", "Clima", nil, "pt")) | position: 1}
        ],
        events: [
          Event.new(
            :game_started,
            4,
            %{opener_id: removed_a.id, opener_index: 0},
            ~U[2026-01-02 03:04:05Z]
          )
        ]
      }

      state = Game.to_game_state(game)

      assert state.current_word_opener_index == 1

      # Solving word 0 advances opener from wrapped predecessor C (1) to B (0)
      {:ok, s} = GameLogic.guess(state, p_b.id, "s", ~U[2026-01-02 03:04:05Z])
      {:ok, s} = GameLogic.guess(s, p_b.id, "o", ~U[2026-01-02 03:04:05Z])
      {:ok, w2} = GameLogic.guess(s, p_b.id, "l", ~U[2026-01-02 03:04:05Z])

      assert w2.current_word_opener_index == 0
      assert GameLogic.get_current_player(w2).id == p_b.id
    end
  end
end
