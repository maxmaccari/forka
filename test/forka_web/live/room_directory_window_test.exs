defmodule ForkaWeb.RoomDirectoryWindowTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Forka.Games.RoomListItem
  alias ForkaWeb.RoomDirectoryWindow, as: Window

  @noon ~U[2026-12-01 12:00:00Z]

  # A room `n` seconds after noon: a higher number is a newer room.
  defp room(n, attrs \\ []) do
    id = "00000000-0000-4000-8000-" <> String.pad_leading("#{n}", 12, "0")
    struct!(%RoomListItem{id: id, inserted_at: DateTime.add(@noon, n), name: "Sala #{n}"}, attrs)
  end

  defp id(n), do: room(n).id

  # What the database would answer for the page after `cursor`.
  defp page(rooms, limit, cursor) do
    older =
      rooms
      |> Enum.sort_by(&RoomListItem.cursor/1, &RoomListItem.newer?/2)
      |> Enum.filter(&(cursor == nil or RoomListItem.newer?(cursor, RoomListItem.cursor(&1))))

    {shown, rest} = Enum.split(older, limit)

    %{
      rooms: shown,
      next_cursor: if(rest != [], do: shown |> List.last() |> RoomListItem.cursor())
    }
  end

  defp open(rooms, limit) do
    {window, _changes} = Window.first_page(%Window{limit: limit}, page(rooms, limit, nil), [])
    window
  end

  defp ids(window), do: Enum.map(window.keys, &elem(&1, 1))

  test "on the first page a new room drops the oldest one, and the next page brings it back" do
    rooms = [room(1), room(2), room(3)]
    window = open(rooms, 2)
    assert ids(window) == [id(3), id(2)]

    {window, changes} = Window.apply_events(window, [room(4)])
    assert ids(window) == [id(4), id(3)]
    assert changes == %{delete: [id(2)], insert: [{0, room(4)}]}

    {window, changes} =
      Window.next_page(window, page([room(4) | rooms], 2, window.cursor), [])

    assert ids(window) == [id(4), id(3), id(2), id(1)]
    assert changes == %{delete: [], insert: [{2, room(2)}, {3, room(1)}]}
    refute Window.more?(window)
  end

  test "after a second page a new room drops nothing" do
    rooms = for n <- 1..5, do: room(n)
    window = open(rooms, 2)
    {window, _changes} = Window.next_page(window, page(rooms, 2, window.cursor), [])
    {window, changes} = Window.apply_events(window, [room(6)])

    assert ids(window) == [id(6), id(5), id(4), id(3), id(2)]
    assert changes == %{delete: [], insert: [{0, room(6)}]}
    assert Window.more?(window)
  end

  test "an event for a room that is not loaded yet changes nothing" do
    rooms = for n <- 1..5, do: room(n)
    window = open(rooms, 2)
    {window, _changes} = Window.next_page(window, page(rooms, 2, window.cursor), [])
    assert ids(window) == [id(5), id(4), id(3), id(2)]

    assert Window.apply_events(window, [room(1, player_count: 3)]) ==
             {window, %{delete: [], insert: []}}

    assert Window.apply_events(window, [room(1, status: :archived)]) ==
             {window, %{delete: [], insert: []}}
  end

  test "an event for an unknown room among the loaded ones puts it in its place" do
    window = open([room(1), room(5)], 60)
    {window, changes} = Window.apply_events(window, [room(3)])

    assert ids(window) == [id(5), id(3), id(1)]
    assert changes == %{delete: [], insert: [{1, room(3)}]}
  end

  test "a room archived while its page is read is not inserted, and a newer event wins over the row" do
    rooms = for n <- 1..4, do: room(n)
    window = open(rooms, 2)

    events = [room(2, player_count: 2), room(2, status: :archived), room(1, player_count: 4)]
    {window, changes} = Window.next_page(window, page(rooms, 2, window.cursor), events)

    assert ids(window) == [id(4), id(3), id(1)]
    assert changes == %{delete: [], insert: [{2, room(1, player_count: 4)}]}
  end

  test "a same-second create inside the page boundary remains reachable after an archive" do
    rooms = for n <- [6, 5, 4, 2, 1], do: room(n, inserted_at: @noon)
    [_, _, archived | _] = rooms
    created = room(3, inserted_at: @noon)
    window = open(rooms, 2)
    in_flight = page(rooms, 2, window.cursor)

    {window, changes} =
      Window.next_page(window, in_flight, [%{archived | status: :archived}, created])

    assert ids(window) == [id(6), id(5), id(3), id(2)]
    assert changes == %{delete: [], insert: [{2, created}, {3, Enum.at(rooms, 3)}]}
    {window, _changes} = Window.next_page(window, page(rooms, 2, window.cursor), [])
    assert ids(window) == [id(6), id(5), id(3), id(2), id(1)]
  end

  test "a first page never lists a room both to delete and to insert" do
    first = page([room(1), room(2), room(3)], 2, nil)
    events = [room(4), room(2, player_count: 2)]
    {window, changes} = Window.first_page(%Window{limit: 2}, first, events)

    assert ids(window) == [id(4), id(3)]
    assert changes == %{delete: [], insert: [{0, room(4)}, {1, room(3)}]}
  end

  test "with a search an event adds, keeps or removes a room by its name" do
    window = %Window{limit: 60, search: "turma"}
    {window, _changes} = Window.first_page(window, page([room(1, name: "Turma")], 60, nil), [])

    {window, changes} =
      Window.apply_events(window, [room(3, name: "Família", directory_match?: false)])

    assert changes == %{delete: [], insert: []}

    {window, changes} = Window.apply_events(window, [room(2, name: "A TURMA")])
    assert changes == %{delete: [], insert: [{0, room(2, name: "A TURMA")}]}

    {window, changes} =
      Window.apply_events(window, [room(1, name: "Família", directory_match?: false)])

    assert changes == %{delete: [id(1)], insert: []}
    assert ids(window) == [id(2)]
  end

  property "LAW: whatever is created or archived meanwhile, paging to the end shows every open room once" do
    step =
      one_of([
        tuple({constant(:create), boolean()}),
        tuple({constant(:archive), boolean(), integer(0..20)}),
        constant(:next_page)
      ])

    check all(count <- integer(0..8), limit <- integer(1..3), steps <- list_of(step)) do
      rooms = for n <- 1..count//1, do: room(n)
      state = %{rooms: rooms, window: open(rooms, limit), limit: limit, next: count + 1, late: []}
      state = steps |> Enum.reduce(state, &step/2) |> load_all()

      expected = state.rooms |> Enum.map(& &1.id) |> Enum.sort(:desc)
      assert ids(state.window) == expected
    end
  end

  # `late?` events wait for the next page, read before they happened.
  defp step({:create, late?}, state) do
    room = room(state.next)

    %{state | next: state.next + 1}
    |> event(room, late?, [room | state.rooms])
  end

  defp step({:archive, _late?, _pick}, %{rooms: []} = state), do: state

  defp step({:archive, late?, pick}, state) do
    room = Enum.at(state.rooms, rem(pick, length(state.rooms)))
    event(state, %{room | status: :archived}, late?, List.delete(state.rooms, room))
  end

  defp step(:next_page, state), do: load_next(state, state.rooms)

  defp event(state, room, true, rooms_after) do
    state |> load_next(state.rooms, [room]) |> Map.put(:rooms, rooms_after)
  end

  defp event(state, room, false, rooms_after) do
    {window, _changes} = Window.apply_events(state.window, [room])
    %{state | window: window, rooms: rooms_after}
  end

  defp load_next(state, rooms, events \\ []) do
    {window, changes} =
      if Window.more?(state.window),
        do: Window.next_page(state.window, page(rooms, state.limit, state.window.cursor), events),
        else: Window.apply_events(state.window, events)

    assert MapSet.disjoint?(
             MapSet.new(changes.delete),
             MapSet.new(changes.insert, fn {_at, room} -> room.id end)
           )

    %{state | window: window}
  end

  defp load_all(state) do
    if Window.more?(state.window), do: state |> load_next(state.rooms) |> load_all(), else: state
  end
end
