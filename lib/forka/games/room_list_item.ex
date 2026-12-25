defmodule Forka.Games.RoomListItem do
  @moduledoc """
  Read model for a room displayed in the public live room directory.

  Contains only non-sensitive summary fields safe to display to any visitor.
  """

  alias Forka.Games.Core.GameState
  alias Forka.Games.Schemas.Game
  alias Forka.Games.Schemas.WordOptions

  @visible_statuses [:lobby, :playing, :finished, :game_over]

  @type availability :: :open | :full | :playing | :ended

  @typedoc "A room's place in the directory: newest first, and by id within one second."
  @type cursor :: {DateTime.t(), Ecto.UUID.t()}

  @type t :: %__MODULE__{
          id: Ecto.UUID.t(),
          inserted_at: DateTime.t() | nil,
          directory_match?: boolean(),
          name: String.t(),
          status: GameState.status(),
          player_count: non_neg_integer(),
          max_players: pos_integer(),
          owner_username: String.t() | nil,
          language: String.t(),
          category_names: [String.t()]
        }

  defstruct id: nil,
            inserted_at: nil,
            directory_match?: true,
            name: "",
            status: :lobby,
            player_count: 0,
            max_players: 2,
            owner_username: nil,
            language: "en",
            category_names: []

  @doc "Returns the statuses visible in the live room directory."
  @spec visible_statuses() :: [GameState.status()]
  def visible_statuses, do: @visible_statuses

  @doc "Returns true when a room with the given status should appear in the room directory."
  @spec visible_status?(GameState.status()) :: boolean()
  def visible_status?(status), do: status in @visible_statuses

  @doc "Returns the room's place in the directory order."
  @spec cursor(t()) :: cursor()
  def cursor(%__MODULE__{inserted_at: %DateTime{} = inserted_at, id: id}), do: {inserted_at, id}

  @doc """
  Returns true when the first cursor comes before the second in the directory. It is the
  order of the directory query: PostgreSQL compares UUIDs byte by byte, as their text does.
  """
  @spec newer?(cursor(), cursor()) :: boolean()
  def newer?({inserted_at, id}, {other_inserted_at, other_id}) do
    case DateTime.compare(inserted_at, other_inserted_at) do
      :gt -> true
      :lt -> false
      :eq -> id > other_id
    end
  end

  @doc "Returns true when a room is in the lobby and still has at least one open seat."
  @spec joinable?(t()) :: boolean()
  def joinable?(%__MODULE__{status: :lobby, player_count: count, max_players: max}),
    do: count < max

  def joinable?(%__MODULE__{}), do: false

  @doc "Classifies room availability for directory presentation."
  @spec availability_state(t()) :: availability()
  def availability_state(%__MODULE__{status: :lobby, player_count: count, max_players: max})
      when count < max,
      do: :open

  def availability_state(%__MODULE__{status: :lobby}), do: :full
  def availability_state(%__MODULE__{status: :playing}), do: :playing
  def availability_state(%__MODULE__{}), do: :ended

  @doc "Builds a RoomListItem from a persisted Game schema, player count, owner username, and category lookup map."
  @spec from_game(Game.t(), non_neg_integer(), String.t() | nil, %{Ecto.UUID.t() => String.t()}) ::
          t()
  def from_game(%Game{} = game, player_count, owner_username, categories_by_id)
      when is_integer(player_count) and player_count >= 0 and is_map(categories_by_id) do
    {language, category_ids} = extract_word_options(game.word_options)

    category_names =
      category_ids
      |> Enum.map(&Map.get(categories_by_id, &1))
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.sort()

    %__MODULE__{
      id: game.id,
      inserted_at: game.inserted_at,
      name: game.name || "",
      status: game.status,
      player_count: player_count,
      max_players: game.max_players,
      owner_username: owner_username,
      language: language,
      category_names: category_names
    }
  end

  @doc "Builds a RoomListItem from a `:game_list_updated` broadcast payload."
  @spec from_event(map()) :: t()
  def from_event(%{id: id, name: name, status: status, inserted_at: inserted_at} = payload) do
    owner_username =
      Map.get(payload, :owner_username) ||
        case Map.get(payload, :owner) do
          %{username: username} when is_binary(username) -> username
          _ -> nil
        end

    %__MODULE__{
      id: id,
      inserted_at: inserted_at,
      name: name || "",
      status: status,
      player_count: Map.get(payload, :player_count, 0),
      max_players: Map.get(payload, :max_players, 2),
      owner_username: owner_username,
      language: Map.get(payload, :language) || "en",
      category_names: Map.get(payload, :category_names, [])
    }
  end

  defp extract_word_options(%WordOptions{language: lang, category_ids: ids}) do
    {lang || "en", ids || []}
  end

  defp extract_word_options(nil), do: {"en", []}
end
