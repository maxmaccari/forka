defmodule Forka.Games.CatalogReplacementTest do
  # Not async: replacing the catalog locks its tables, and the match draw is app config.
  use Forka.DataCase

  import Forka.TestHelpers, only: [fix_match_draw: 1]

  alias Forka.Games
  alias Forka.Games.Repository
  alias Forka.Games.Schemas.GameWord
  alias Forka.Games.Schemas.Word
  alias Forka.Scope
  alias Forka.Words

  @new_words ~w(heron lynx moose otter)

  setup do
    owner = insert(:player)
    guest = insert(:player)
    old = insert(:category, name: "Physics", language: "en")
    for text <- ~w(cat dog fox owl), do: insert(:word, text: text, category: old)

    %{
      owner: owner,
      old: old,
      owner_scope: Scope.for_player(owner),
      guest_scope: Scope.for_player(guest),
      guest: guest
    }
  end

  test "AC-04: a match in play goes on with its words", %{owner: owner, guest: guest} = ctx do
    game = create_room(owner, [ctx.old.id])
    {:ok, :joined} = Games.join_room(ctx.guest_scope, game.id)
    fix_match_draw(player_order: [owner.id, guest.id], word_order: ~w(cat dog fox owl))
    :ok = Games.start_game(ctx.owner_scope, game.id)
    :ok = Games.guess(ctx.owner_scope, game.id, "c")

    replace_catalog()

    assert drawn_words(game.id) == for(text <- ~w(cat dog fox owl), do: {text, "Physics"})
    {:ok, persisted} = Repository.get_game_state(game.id)
    assert Enum.map(persisted.game_words[0].guesses, & &1.letter) == ["c"]

    assert :ok = Games.guess(ctx.owner_scope, game.id, "a")
    assert drawn_words(game.id) == for(text <- ~w(cat dog fox owl), do: {text, "Physics"})
    {:ok, state} = Repository.get_game_state(game.id)
    assert Enum.map(state.game_words[0].guesses, & &1.letter) |> Enum.sort() == ["a", "c"]
  end

  test "AC-04: a finished match keeps its words", %{owner: owner} do
    word = %GameWord{word: Word.new("cat", "Physics", "Meows"), position: 0}
    game = insert(:game, owner: owner, status: :finished, game_words: [word])

    replace_catalog()

    assert drawn_words(game.id) == [{"cat", "Physics"}]
  end

  defp create_room(owner, category_ids) do
    word_options = %{language: "en", category_ids: category_ids}

    {:ok, game} =
      Games.create_game(owner.id, %{name: "Sala", max_players: 2, word_options: word_options})

    game
  end

  defp replace_catalog do
    rows = for text <- @new_words, do: %{category: "Animals", language: "en", name: text}
    assert Words.replace_words(rows) == {:ok, :replaced}
  end

  defp drawn_words(game_id) do
    {:ok, state} = Repository.get_game_state(game_id)
    Enum.sort(for {_position, %{word: word}} <- state.game_words, do: {word.text, word.category})
  end
end
