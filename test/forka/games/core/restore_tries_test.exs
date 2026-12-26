defmodule Forka.Games.Core.RestoreTriesTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  import Forka.TestHelpers, only: [build_games_player: 1]

  alias Forka.Games.Core
  alias Forka.Games.Core.GameLogic
  alias Forka.Games.Schemas.Word

  @now ~U[2026-01-02 03:04:05Z]

  setup do
    {:ok, helper: build_games_player("lia"), closer: build_games_player("bruno")}
  end

  # A match in play on `text`; `seats` is the turn order.
  defp start_match(text, [owner | others] = seats, next_words \\ ~w(vento nuvem trovao)) do
    {:ok, game} = Core.new(owner, "Sala", 6) |> Core.join_game(owner)

    game =
      Enum.reduce(others, game, fn player, acc ->
        {:ok, joined} = Core.join_game(acc, player)
        joined
      end)

    {:ok, playing} =
      game
      |> Core.set_words(for w <- [text | next_words], do: Word.new(w, "Clima", nil, "pt"))
      |> Core.shuffle_players(Enum.map(seats, & &1.id))
      |> Core.start_game(owner.id)

    playing
  end

  defp play(game, guesses) do
    Enum.reduce(guesses, game, fn {player, letter}, acc ->
      assert {:ok, next} = GameLogic.guess(acc, player.id, letter, @now)
      next
    end)
  end

  defp seat(game, player) do
    game.game_players |> Map.values() |> Enum.find(&(&1.player.id == player.id))
  end

  defp set_lives(game, index, lives),
    do: put_in(game.game_players[index], %{game.game_players[index] | lives: lives})

  defp tick_event(game, type),
    do: Enum.find(game.events, &(&1.tick == game.tick and &1.type == type))

  test "three misses and one letter start the next word at 4 of 6", %{helper: lia, closer: bruno} do
    before =
      start_match("casa", [bruno, lia])
      |> play([{bruno, "z"}, {lia, "x"}, {bruno, "w"}, {lia, "k"}, {bruno, "v"}])
      |> play([{lia, "s"}, {lia, "y"}, {bruno, "c"}])

    assert %{lives: 3, score: 10} = seat(before, lia)
    completed = play(before, [{bruno, "a"}])

    assert completed.current_game_word_index == 1
    assert GameLogic.get_current_player(completed).id == lia.id
    assert %{lives: 4, status: :alive, score: 10} = seat(completed, lia)
    # Points as before: 10 for "c", 20 for "a" and 40 for the 4 letters
    assert %{lives: 6, status: :alive, score: 70} = seat(completed, bruno)

    assert tick_event(completed, :word_completed).payload.tries_restored == %{lia.id => 1}
    assert tick_event(completed, :player_scored).payload == %{player_id: bruno.id, score: 60}
  end

  test "a letter that appears twice counts once", %{helper: lia, closer: bruno} do
    completed =
      start_match("casa", [lia, bruno])
      |> set_lives(0, 3)
      |> play([{lia, "a"}, {lia, "z"}, {bruno, "c"}, {bruno, "s"}])

    assert seat(completed, lia).lives == 3
    assert tick_event(completed, :word_completed).payload.tries_restored == %{lia.id => 1}
  end

  test "the rope stops at 5 and only the tries really given back count", %{
    helper: lia,
    closer: bruno
  } do
    completed =
      start_match("vidro", [lia, bruno])
      |> set_lives(0, 4)
      |> play([{lia, "v"}, {lia, "i"}, {lia, "d"}, {lia, "r"}, {lia, "z"}, {bruno, "o"}])

    assert seat(completed, lia).lives == 5
    assert tick_event(completed, :word_completed).payload.tries_restored == %{lia.id => 2}
  end

  test "a rope at 5 or 6 stays as it is and is not in the event", %{helper: lia, closer: bruno} do
    for lives <- [5, 6] do
      found = start_match("casa", [lia, bruno]) |> set_lives(0, lives) |> play([{lia, "a"}])
      completed = play(%{found | current_game_player_index: 1}, [{bruno, "c"}, {bruno, "s"}])

      assert seat(completed, lia).lives == lives
      assert tick_event(completed, :word_completed).payload.tries_restored == %{}
    end
  end

  test "a player who found no letter gets nothing back", %{helper: lia, closer: bruno} do
    completed =
      start_match("casa", [lia, bruno])
      |> play([{lia, "z"}, {bruno, "c"}, {bruno, "a"}, {bruno, "s"}])

    assert seat(completed, lia).lives == 5
    assert tick_event(completed, :word_completed).payload.tries_restored == %{}
  end

  test "letters found in an earlier word do not count", %{helper: lia, closer: bruno} do
    completed =
      start_match("casa", [lia, bruno], ~w(sol nuvem trovao))
      |> set_lives(0, 2)
      |> play([{lia, "a"}, {lia, "z"}, {bruno, "c"}, {bruno, "s"}])
      |> play([{bruno, "z"}, {lia, "x"}, {bruno, "s"}, {bruno, "o"}, {bruno, "l"}])

    # 2 - 1 miss + 1 letter on word 1, then 1 miss and no letter on word 2
    assert completed.current_game_word_index == 2
    assert seat(completed, lia).lives == 1
    assert tick_event(completed, :word_completed).payload.tries_restored == %{}
  end

  test "a snapped rope comes back new and a player who gave up stays out", %{
    helper: lia,
    closer: bruno
  } do
    caio = build_games_player("caio")
    start = start_match("casa", [lia, caio, bruno], ~w(vento nuvem trovao sol mar))

    {:ok, game} =
      start
      |> set_lives(0, 1)
      |> play([{lia, "a"}, {lia, "z"}, {caio, "c"}])
      |> GameLogic.give_up_game(caio.id)

    assert %{status: :out_for_word, lives: 0} = seat(game, lia)
    completed = play(game, [{bruno, "s"}])

    assert %{status: :alive, lives: 6} = seat(completed, lia)
    assert %{status: :dead, lives: 0} = seat(completed, caio)
    assert tick_event(completed, :word_completed).payload.tries_restored == %{}
  end

  test "an offline player still in the word gets the tries back", %{helper: lia, closer: bruno} do
    game =
      start_match("casa", [lia, bruno]) |> set_lives(0, 3) |> play([{lia, "a"}, {lia, "z"}])

    completed =
      play(%{game | offline_ids: MapSet.new([lia.id])}, [{bruno, "c"}, {bruno, "s"}])

    assert seat(completed, lia).lives == 3
    assert tick_event(completed, :word_completed).payload.tries_restored == %{lia.id => 1}
  end

  test "the last word gives nothing back", %{helper: lia, closer: bruno} do
    game = start_match("casa", [lia, bruno])

    finished =
      %{game | game_words: Map.take(game.game_words, [0])}
      |> set_lives(0, 3)
      |> play([{lia, "a"}, {lia, "z"}, {bruno, "c"}, {bruno, "s"}])

    assert finished.status == :finished
    assert seat(finished, lia).lives == 2
    assert tick_event(finished, :word_completed).payload.tries_restored == %{}
  end

  property "each helper ends at min(tries + letters found, 5), never below the tries they had" do
    check all pool <- shuffle(~w(a b c d e f g h i l m n)),
              letters <- map(integer(2..9), &Enum.take(pool, &1)),
              repeated <- list_of(member_of(letters), max_length: 4),
              lia_found <- integer(0..(length(letters) - 1)),
              caio_found <- integer(0..(length(letters) - 1 - lia_found)),
              lia_lives <- integer(1..6),
              caio_lives <- integer(1..6) do
      [lia, bruno, caio] = Enum.map(~w(lia bruno caio), &build_games_player/1)
      {for_lia, rest} = Enum.split(letters, lia_found)
      {for_caio, for_bruno} = Enum.split(rest, caio_found)

      before_close =
        start_match(
          Enum.join(letters ++ repeated),
          [lia, bruno, caio],
          ~w(vento nuvem trovao sol mar)
        )
        |> set_lives(0, lia_lives)
        |> set_lives(2, caio_lives)
        |> play(Enum.map(for_lia, &{lia, &1}))
        |> Map.put(:current_game_player_index, 2)
        |> play(Enum.map(for_caio, &{caio, &1}))
        |> Map.put(:current_game_player_index, 1)

      completed = play(before_close, Enum.map(for_bruno, &{bruno, &1}))

      gained =
        for {player, lives, found} <- [
              {lia, lia_lives, lia_found},
              {caio, caio_lives, caio_found}
            ],
            expected = max(lives, min(lives + found, 5)),
            reduce: %{} do
          acc ->
            assert seat(completed, player).lives == expected
            assert seat(completed, player).score == seat(before_close, player).score
            if expected > lives, do: Map.put(acc, player.id, expected - lives), else: acc
        end

      assert seat(completed, bruno).lives == 6
      assert tick_event(completed, :word_completed).payload.tries_restored == gained
    end
  end
end
