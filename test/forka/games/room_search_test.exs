defmodule Forka.Games.RoomSearchTest do
  use Forka.DataCase
  use ExUnitProperties

  alias Forka.Games
  alias Forka.Games.Schemas.Game

  defp insert_rooms(names, owner \\ insert(:player)) do
    for name <- names, do: insert(:game, owner: owner, name: name)
  end

  defp found(search) do
    [search: search]
    |> Games.list_directory_rooms_page()
    |> Map.fetch!(:rooms)
    |> Enum.map(& &1.name)
    |> Enum.sort()
  end

  test "finds the rooms whose name contains the text, in any letter case" do
    insert_rooms(["Turma do RPG", "A TURMA", "Família"])

    assert found("turma") == ["A TURMA", "Turma do RPG"]
    assert found("  Turma do  ") == ["Turma do RPG"]
    assert found("xadrez") == []
    assert length(found("")) == 3
  end

  test "accents count" do
    insert_rooms(["Sessão", "Sessao"])

    assert found("SESSÃO") == ["Sessão"]
    assert found("sessao") == ["Sessao"]
  end

  test "does not search by owner name" do
    insert_rooms(["Família"], insert(:player, username: "turma"))

    assert found("turma") == []
  end

  test "percent, underscore and backslash match only themselves" do
    insert_rooms(["100% nós", "a_b", "c\\d", "abc"])

    assert found("%") == ["100% nós"]
    assert found("_") == ["a_b"]
    assert found("\\") == ["c\\d"]
  end

  test "SQL in the text is only text" do
    insert_rooms(["Família"])

    assert found("' OR 1=1 --") == []
    assert Repo.aggregate(Game, :count) == 1
  end

  test "the cursor pages through the matches only" do
    owner = insert(:player)
    noon = ~U[2026-12-01 12:00:00Z]

    [third, _other, second, first] =
      for {name, n} <- Enum.with_index(["Turma 3", "Família", "Turma 2", "Turma 1"]) do
        insert(:game, owner: owner, name: name, inserted_at: DateTime.add(noon, n))
      end

    page = Games.list_directory_rooms_page(search: "turma", limit: 2)
    assert Enum.map(page.rooms, & &1.id) == [first.id, second.id]

    last = Games.list_directory_rooms_page(search: "turma", limit: 2, after: page.next_cursor)
    assert Enum.map(last.rooms, & &1.id) == [third.id]
    refute last.has_more?
  end

  test "normalize_room_search/1 trims, cuts to the limit and refuses what is not text" do
    max = Games.room_search_max_length()

    assert Games.normalize_room_search("  turma \n") == "turma"
    assert Games.normalize_room_search("tur\0ma") == "turma"

    assert Games.normalize_room_search(String.duplicate("é", max + 1)) ==
             String.duplicate("é", max)

    assert Games.normalize_room_search(String.duplicate("a", 8_192)) ==
             String.duplicate("a", max)

    assert Games.normalize_room_search(String.duplicate("a", 8_193)) == ""

    assert Games.normalize_room_search(<<255>>) == ""
    assert Games.normalize_room_search(%{"x" => "y"}) == ""
    assert Games.normalize_room_search(nil) == ""
  end

  property "LAW: room_directory_matching_names/2 agrees with the directory query" do
    owner = insert(:player)

    text =
      string([?a, ?A, ?b, ?%, ?_, ?\\, ?ã, ?Ã, ?İ, ?Σ, ?σ, ?ς, ?\s],
        min_length: 1,
        max_length: 4
      )

    check all(names <- list_of(text, min_length: 1, max_length: 5), search <- text) do
      search = Games.normalize_room_search(search)
      insert_rooms(names, owner)

      matches = Games.room_directory_matching_names(names, search)
      expected = Enum.filter(names, &MapSet.member?(matches, &1))

      assert found(search) == Enum.sort(expected)
      Repo.delete_all(Game)
    end
  end
end
