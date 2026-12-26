defmodule Forka.Games.Schemas.GamePlayerTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Forka.Games.Schemas.Event
  alias Forka.Games.Schemas.GamePlayer
  alias Forka.Games.Schemas.Player

  import Ecto.Changeset, only: [get_field: 2]

  defp build_game_player(attrs \\ %{}) do
    player = %Player{id: UUID.uuid4(), username: "Lia"}
    Map.merge(GamePlayer.new(player), attrs)
  end

  defp errors_on(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end

  describe "decrement_lives/1" do
    test "sixth miss sets out_for_word and keeps score unlocked" do
      gp = build_game_player() |> GamePlayer.add_score(40)
      assert gp.lives == 6
      assert gp.status == :alive
      assert GamePlayer.alive?(gp)
      assert GamePlayer.in_match?(gp)
      refute GamePlayer.out_for_word?(gp)
      refute GamePlayer.died?(gp)

      {trace, after_five} =
        Enum.map_reduce(1..5, gp, fn _miss, acc ->
          next = GamePlayer.decrement_lives(acc)
          {{next.lives, next.status}, next}
        end)

      assert trace == [{5, :alive}, {4, :alive}, {3, :alive}, {2, :alive}, {1, :alive}]
      assert after_five.lives == 1
      assert after_five.status == :alive

      sat_out = GamePlayer.decrement_lives(after_five)
      assert sat_out.lives == 0
      assert sat_out.status == :out_for_word
      assert sat_out.score == 40
      assert GamePlayer.out_for_word?(sat_out)
      assert GamePlayer.in_match?(sat_out)
      refute GamePlayer.died?(sat_out)
      refute GamePlayer.alive?(sat_out)

      # Further misses while sitting out are a no-op
      assert GamePlayer.decrement_lives(sat_out) == sat_out

      # Returning on the next word restores 6 tries and score keeps counting
      returned = GamePlayer.reset_lives(sat_out)
      assert %{status: :alive, lives: 6, score: 40} = returned
      assert GamePlayer.add_score(returned, 30).score == 70
    end

    test "non-positive alive lives transition to out_for_word" do
      at_zero = build_game_player(%{status: :alive, lives: 0})
      assert %{status: :out_for_word, lives: 0} = GamePlayer.decrement_lives(at_zero)

      negative = build_game_player(%{status: :alive, lives: -1})
      assert %{status: :out_for_word, lives: 0} = GamePlayer.decrement_lives(negative)
    end
  end

  describe "add_score/2, give_up/1, and reset_lives/1" do
    test "give_up locks score from alive or out_for_word" do
      given_up_alive = build_game_player(%{score: 30}) |> GamePlayer.give_up()
      assert %{status: :dead, lives: 0, score: 30} = given_up_alive
      assert GamePlayer.died?(given_up_alive)
      refute GamePlayer.in_match?(given_up_alive)
      assert GamePlayer.add_score(given_up_alive, 50).score == 30

      sat_out = build_game_player(%{status: :out_for_word, lives: 0, score: 40})
      given_up_sat_out = GamePlayer.give_up(sat_out)
      assert %{status: :dead, lives: 0, score: 40} = given_up_sat_out
      assert GamePlayer.died?(given_up_sat_out)
      refute GamePlayer.in_match?(given_up_sat_out)
      assert GamePlayer.add_score(given_up_sat_out, 50).score == 40
    end
  end

  describe "restore_lives/2" do
    test "adds the tries up to 5 of 6 and keeps a rope at 5 or 6" do
      for {lives, count, expected} <- [
            {3, 1, 4},
            {1, 3, 4},
            {3, 4, 5},
            {4, 0, 4},
            {5, 2, 5},
            {6, 3, 6}
          ] do
        game_player = build_game_player(%{lives: lives, score: 30})

        assert GamePlayer.restore_lives(game_player, count) == %{game_player | lives: expected},
               "#{lives} tries and #{count} letters"
      end
    end

    test "leaves a player who sat out or gave up as they are" do
      for status <- [:out_for_word, :dead] do
        game_player = build_game_player(%{status: status, lives: 0})
        assert GamePlayer.restore_lives(game_player, 3) == game_player
      end
    end
  end

  describe "changeset/2" do
    test "changeset validates out_for_word rope state" do
      player_id = UUID.uuid4()

      for lives <- 1..6 do
        changeset =
          GamePlayer.changeset(%GamePlayer{}, %{
            player_id: player_id,
            status: :alive,
            lives: lives,
            score: 20
          })

        assert changeset.valid?
        assert get_field(changeset, :lives) == lives
        assert get_field(changeset, :status) == :alive
      end

      for status <- [:out_for_word, :dead] do
        valid_cs =
          GamePlayer.changeset(%GamePlayer{}, %{
            player_id: player_id,
            status: status,
            lives: 0,
            score: 40
          })

        assert valid_cs.valid?
        assert get_field(valid_cs, :lives) == 0
        assert get_field(valid_cs, :status) == status

        invalid_cs =
          GamePlayer.changeset(%GamePlayer{}, %{
            player_id: player_id,
            status: status,
            lives: 2,
            score: 0
          })

        refute invalid_cs.valid?
        assert errors_on(invalid_cs) == %{lives: ["must be 0 when player is eliminated"]}
      end

      alive_zero =
        GamePlayer.changeset(%GamePlayer{}, %{
          player_id: player_id,
          status: :alive,
          lives: 0,
          score: 0
        })

      refute alive_zero.valid?
      assert errors_on(alive_zero) == %{lives: ["must be greater than 0 while player is alive"]}

      too_many_lives =
        GamePlayer.changeset(%GamePlayer{}, %{
          player_id: player_id,
          status: :alive,
          lives: 7,
          score: 0
        })

      refute too_many_lives.valid?
      assert errors_on(too_many_lives) == %{lives: ["must be less than or equal to 6"]}

      negative_lives =
        GamePlayer.changeset(%GamePlayer{}, %{
          player_id: player_id,
          status: :dead,
          lives: -1,
          score: 0
        })

      refute negative_lives.valid?
      assert errors_on(negative_lives) == %{lives: ["must be greater than or equal to 0"]}

      negative_score =
        GamePlayer.changeset(%GamePlayer{}, %{
          player_id: player_id,
          status: :alive,
          lives: 6,
          score: -10
        })

      refute negative_score.valid?
      assert errors_on(negative_score) == %{score: ["must be greater than or equal to 0"]}
    end

    test "event accepts player_out_for_word and word_unsolved" do
      for type <- [:player_out_for_word, :word_unsolved] do
        cs =
          Event.changeset(%Event{}, %{
            type: type,
            tick: 5,
            at: DateTime.utc_now(),
            payload: %{}
          })

        assert cs.valid?, "expected event type #{inspect(type)} to be valid"
      end
    end
  end

  describe "rope state invariants (property)" do
    property "rope invariants hold for alive, out_for_word, and dead" do
      op_gen =
        StreamData.one_of([
          StreamData.constant(:miss),
          StreamData.map(StreamData.integer(0..100), &{:score, &1}),
          StreamData.constant(:give_up),
          StreamData.constant(:reset),
          StreamData.map(StreamData.integer(0..12), &{:restore, &1})
        ])

      check all ops <- StreamData.list_of(op_gen, max_length: 25) do
        initial = build_game_player()

        final =
          Enum.reduce(ops, initial, fn op, gp ->
            next =
              case op do
                :miss -> GamePlayer.decrement_lives(gp)
                {:score, pts} -> GamePlayer.add_score(gp, pts)
                :give_up -> GamePlayer.give_up(gp)
                :reset -> GamePlayer.reset_lives(gp)
                {:restore, count} -> GamePlayer.restore_lives(gp, count)
              end

            assert (next.status == :alive and next.lives in 1..6) or
                     (next.status in [:out_for_word, :dead] and next.lives == 0)

            if gp.status == :dead and match?({:score, _}, op) do
              assert next.score == gp.score
            end

            next
          end)

        changeset =
          GamePlayer.changeset(%GamePlayer{}, %{
            player_id: final.player_id,
            status: final.status,
            lives: final.lives,
            score: final.score
          })

        assert changeset.valid?
      end
    end
  end
end
