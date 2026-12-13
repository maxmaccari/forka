defmodule Forka.Games.Schemas.GameTest do
  use ExUnit.Case, async: true

  alias Forka.Games.Core.GameLogic
  alias Forka.Games.Schemas.Event
  alias Forka.Games.Schemas.Game
  alias Forka.Games.Schemas.GamePlayer
  alias Forka.Games.Schemas.GameWord
  alias Forka.Games.Schemas.Word

  import Forka.TestHelpers

  describe "insert_changeset/3" do
    test "counts the name maximum in graphemes, not code points" do
      name = String.duplicate("a\u0301", 40)
      changeset = Game.insert_changeset(%Game{owner_id: UUID.uuid4()}, %{name: name})
      refute Keyword.has_key?(changeset.errors, :name)
    end
  end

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

  describe "turn time limit mapping" do
    test "to_game_state/1 and from_game_state/1 carry the turn limit, nil meaning no limit" do
      for seconds <- [nil, 30, 60, 90] do
        game = %Game{
          id: Ecto.UUID.generate(),
          name: "Sala",
          max_players: 4,
          status: :lobby,
          owner: nil,
          owner_id: nil,
          code: "KX742Q",
          turn_seconds: seconds,
          game_players: [],
          game_words: [],
          events: []
        }

        state = Game.to_game_state(game)
        assert state.turn_seconds == seconds
        assert Game.from_game_state(state).turn_seconds == seconds
        assert state.code == game.code
        assert Game.from_game_state(state).code == game.code
      end
    end

    test "to_game_state/1 and from_game_state/1 carry the turn deadline" do
      deadline = ~U[2030-01-01 12:00:30Z]

      game = %Game{
        id: Ecto.UUID.generate(),
        name: "Sala",
        max_players: 4,
        status: :playing,
        owner: nil,
        owner_id: nil,
        turn_seconds: 30,
        turn_deadline_at: deadline,
        game_players: [],
        game_words: [],
        events: []
      }

      state = Game.to_game_state(game)
      assert state.turn_deadline_at == deadline
      assert Game.from_game_state(state).turn_deadline_at == deadline
    end

    test "insert_changeset/3 casts a listed limit or no limit and refuses any other value" do
      owner_id = Ecto.UUID.generate()
      base = %{name: "Sala", max_players: 4}

      assert Ecto.Changeset.get_field(
               Game.insert_changeset(%Game{owner_id: owner_id}, base),
               :turn_seconds
             ) == 60

      for {input, expected} <- [{30, 30}, {"90", 90}, {"", nil}, {"off", nil}, {nil, nil}] do
        changeset =
          Game.insert_changeset(%Game{owner_id: owner_id}, Map.put(base, :turn_seconds, input))

        assert changeset.valid?
        assert Ecto.Changeset.get_field(changeset, :turn_seconds) == expected
      end

      for input <- [45, "abc", %{"x" => "1"}] do
        changeset =
          Game.insert_changeset(%Game{owner_id: owner_id}, Map.put(base, :turn_seconds, input))

        refute changeset.valid?
        assert {"is invalid", _} = changeset.errors[:turn_seconds]
      end
    end

    test "update_changeset/3 keeps no limit as nil and refuses a limit outside 30, 60 and 90" do
      game = %Game{
        name: "Sala",
        max_players: 4,
        status: :lobby,
        owner: nil,
        owner_id: Ecto.UUID.generate(),
        turn_seconds: 30,
        game_players: [],
        game_words: [],
        events: []
      }

      assert {"is invalid", _} =
               Game.update_changeset(game, %{turn_seconds: 45}).errors[:turn_seconds]

      assert Ecto.Changeset.get_field(
               Game.update_changeset(game, %{turn_seconds: ""}),
               :turn_seconds
             ) == nil
    end

    test "a blank turn limit is refused on insert and update instead of becoming 60" do
      owner_id = Ecto.UUID.generate()

      for blank <- [" ", "  ", "\t"] do
        changeset =
          Game.insert_changeset(%Game{owner_id: owner_id}, %{
            name: "Sala",
            max_players: 4,
            turn_seconds: blank
          })

        refute changeset.valid?
        assert {"is invalid", _} = changeset.errors[:turn_seconds]

        untimed = %Game{
          name: "Sala",
          max_players: 4,
          status: :lobby,
          owner: nil,
          owner_id: owner_id,
          turn_seconds: nil,
          game_players: [],
          game_words: [],
          events: []
        }

        updated = Game.update_changeset(untimed, %{turn_seconds: blank})
        assert {"is invalid", _} = updated.errors[:turn_seconds]
      end
    end

    test "the back-office changeset ignores a submitted deadline and the state changeset sets it" do
      game = %Game{
        name: "Sala",
        max_players: 4,
        status: :playing,
        owner: nil,
        owner_id: Ecto.UUID.generate(),
        turn_seconds: 30,
        turn_deadline_at: ~U[2030-01-01 12:00:30Z],
        game_players: [],
        game_words: [],
        events: []
      }

      forged = Game.update_changeset(game, %{turn_deadline_at: ~U[2031-01-01 00:00:00Z]})
      refute Map.has_key?(forged.changes, :turn_deadline_at)

      cleared = Game.update_changeset(game, %{turn_deadline_at: nil})
      refute Map.has_key?(cleared.changes, :turn_deadline_at)

      state = %{Game.to_game_state(game) | turn_deadline_at: ~U[2030-01-01 12:01:00Z]}

      assert Ecto.Changeset.get_change(Game.state_changeset(game, state), :turn_deadline_at) ==
               ~U[2030-01-01 12:01:00Z]

      paused = %{state | turn_deadline_at: nil}

      assert Ecto.Changeset.fetch_field!(Game.state_changeset(game, paused), :turn_deadline_at) ==
               nil
    end
  end
end
