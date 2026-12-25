defmodule Forka.Games.RoomDirectoryPageTest do
  use Forka.DataCase
  use ExUnitProperties

  alias Forka.Games
  alias Forka.Games.RoomListItem
  alias Forka.Games.Schemas.Game

  @noon ~U[2026-12-01 12:00:00Z]

  defp insert_room(owner, seconds, attrs \\ []) do
    insert(:game, [owner: owner, inserted_at: DateTime.add(@noon, seconds, :second)] ++ attrs)
  end

  # Reads every page, following the cursor, and returns the ids of each page.
  defp read_pages(opts, cursor \\ nil) do
    page = Games.list_directory_rooms_page([after: cursor] ++ opts)
    ids = Enum.map(page.rooms, & &1.id)
    assert page.has_more? == (page.next_cursor != nil)

    if page.next_cursor, do: [ids | read_pages(opts, page.next_cursor)], else: [ids]
  end

  test "the cursor walks every page newest first and ends with nil" do
    owner = insert(:player)
    rooms = for seconds <- 5..1//-1, do: insert_room(owner, seconds)
    [first, second, third, fourth, fifth] = Enum.map(rooms, & &1.id)

    assert read_pages(limit: 2) == [[first, second], [third, fourth], [fifth]]
    assert read_pages(limit: 5) == [[first, second, third, fourth, fifth]]
  end

  test "two rooms created in the same second are split between pages, neither lost nor repeated" do
    owner = insert(:player)
    twins = for _ <- 1..2, do: insert_room(owner, 0).id
    [higher, lower] = Enum.sort(twins, :desc)

    assert read_pages(limit: 1) == [[higher], [lower]]
  end

  test "the cursor still works after its own room is archived" do
    owner = insert(:player)
    newest = insert_room(owner, 3)
    middle = insert_room(owner, 2)
    oldest = insert_room(owner, 1)

    page = Games.list_directory_rooms_page(limit: 2)
    assert Enum.map(page.rooms, & &1.id) == [newest.id, middle.id]
    assert page.next_cursor == {middle.inserted_at, middle.id}

    middle |> Ecto.Changeset.change(status: :archived) |> Repo.update!()

    assert %{rooms: [%RoomListItem{id: id}], has_more?: false, next_cursor: nil} =
             Games.list_directory_rooms_page(limit: 2, after: page.next_cursor)

    assert id == oldest.id
  end

  property "LAW: the pages hold every open room once, in the order RoomListItem.newer?/2 gives" do
    owner = insert(:player)

    check all(
            seconds <- list_of(integer(0..2), max_length: 9),
            limit <- integer(1..4),
            max_runs: 30
          ) do
      rooms = for offset <- seconds, do: insert_room(owner, offset)

      expected =
        rooms
        |> Enum.map(&{&1.inserted_at, &1.id})
        |> Enum.sort(&RoomListItem.newer?/2)
        |> Enum.map(&elem(&1, 1))

      assert List.flatten(read_pages(limit: limit)) == expected
      Repo.delete_all(Game)
    end
  end

  test "the room list events carry when the room was created" do
    :ok = Games.subscribe_to_game_list()
    owner = insert(:player)

    {:ok, %{id: id, inserted_at: inserted_at}} =
      Games.create_game(owner.id, %{name: "Sala", max_players: 4})

    assert_receive {:game_list_updated, %{id: ^id, action: :created, inserted_at: ^inserted_at}}

    {:ok, :joined} = Games.join_room(Forka.Scope.for_player(insert(:player)), id)
    assert_receive {:game_list_updated, %{id: ^id, action: :updated, inserted_at: ^inserted_at}}
  end
end
