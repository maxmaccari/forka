defmodule ForkaWeb.RoomDirectoryWindow do
  @moduledoc """
  The rooms one open room list has loaded, kept as places in the directory order.

  The list streams its cards, so the server keeps only each room's cursor, newest first.
  This module decides which rooms a loaded page or a live event adds, updates or removes, and
  at which position. It is pure: the LiveView reads the pages and applies the `t:changes/0`.

  `cursor` is where the next page starts, `nil` once every room is loaded. A live event for a
  room past it is ignored: that room arrives with its page. While only the first page is
  loaded the list stays at `limit` rooms, and the cursor moves up with each room it drops, so
  the next page brings that room back.

  With a `search`, an event also adds or removes a room as its name starts or stops matching.

  A page and the events that arrived while it was read are merged before anything is
  streamed. A stream keeps an insert that a delete follows in the same render, so inserting a
  stale row and then deleting it would leave its card on the screen.
  """

  alias Forka.Games.RoomListItem

  @enforce_keys [:limit]
  defstruct [:limit, search: "", keys: [], cursor: nil, paged?: false]

  @type t :: %__MODULE__{
          keys: [RoomListItem.cursor()],
          cursor: RoomListItem.cursor() | nil,
          paged?: boolean(),
          limit: pos_integer(),
          search: String.t()
        }

  @typedoc "Ids to delete, then rooms to insert or update by ascending position."
  @type changes :: %{
          delete: [Ecto.UUID.t()],
          insert: [{non_neg_integer(), RoomListItem.t()}]
        }

  @doc "Returns how many rooms the list shows."
  @spec count(t()) :: non_neg_integer()
  def count(%__MODULE__{keys: keys}), do: length(keys)

  @doc "Returns true while older rooms are still to be loaded."
  @spec more?(t()) :: boolean()
  def more?(%__MODULE__{cursor: cursor}), do: cursor != nil

  @doc "Starts a list from its first page and the events that arrived while it was read."
  @spec first_page(t(), map(), [RoomListItem.t()]) :: {t(), changes()}
  def first_page(%__MODULE__{} = window, %{rooms: rooms, next_cursor: cursor}, events) do
    window = %__MODULE__{limit: window.limit, search: window.search, cursor: cursor}
    merge(window, rooms, events)
  end

  @doc "Adds an older page. From here on a new room drops no other room."
  @spec next_page(t(), map(), [RoomListItem.t()]) :: {t(), changes()}
  def next_page(%__MODULE__{} = window, %{rooms: rooms, next_cursor: cursor}, events),
    do: merge(%{window | cursor: cursor, paged?: true}, rooms, events)

  @doc "Applies live events, oldest first."
  @spec apply_events(t(), [RoomListItem.t()]) :: {t(), changes()}
  def apply_events(%__MODULE__{} = window, events), do: merge(window, [], events)

  # The last event of a room wins over its earlier ones and over its row in the page.
  defp merge(window, rooms, events) do
    latest = Map.new(events, &{&1.id, &1})
    {shown, gone} = latest |> Map.values() |> Enum.split_with(&listed?/1)
    rooms = Enum.reject(rooms, &is_map_key(latest, &1.id)) ++ shown

    old_ids = MapSet.new(window.keys, &elem(&1, 1))

    keys =
      window.keys
      |> without(gone)
      |> Enum.concat(new_keys(window, old_ids, rooms))
      |> Enum.sort(&RoomListItem.newer?/2)

    window = keep_limit(%{window | keys: keys})
    {window, changes(window, old_ids, rooms)}
  end

  defp without(keys, gone) do
    gone_ids = MapSet.new(gone, & &1.id)
    Enum.reject(keys, fn {_at, id} -> id in gone_ids end)
  end

  defp new_keys(window, old_ids, rooms) do
    for room <- rooms, room.id not in old_ids, not past_cursor?(window, room) do
      RoomListItem.cursor(room)
    end
  end

  # Only events are checked: the query already chose the page's rows.
  defp listed?(room) do
    RoomListItem.visible_status?(room.status) and
      room.directory_match?
  end

  defp past_cursor?(%{cursor: nil}, _room), do: false

  defp past_cursor?(%{cursor: cursor}, room),
    do: RoomListItem.newer?(cursor, RoomListItem.cursor(room))

  defp keep_limit(%{paged?: false, keys: keys, limit: limit} = window)
       when length(keys) > limit do
    kept = Enum.take(keys, limit)
    %{window | keys: kept, cursor: List.last(kept)}
  end

  defp keep_limit(window), do: window

  defp changes(window, old_ids, rooms) do
    positions =
      window.keys |> Enum.with_index() |> Map.new(fn {{_at, id}, index} -> {id, index} end)

    %{
      delete: Enum.reject(old_ids, &is_map_key(positions, &1)),
      insert:
        for(room <- rooms, is_map_key(positions, room.id), do: {positions[room.id], room})
        |> Enum.sort_by(&elem(&1, 0))
    }
  end
end
