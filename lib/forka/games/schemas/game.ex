defmodule Forka.Games.Schemas.Game do
  @moduledoc """
  Database schema for game records.

  This schema defines the database structure for persisting games in the Forka application.
  It handles the mapping between database records and Elixir structs, including:

  - Basic game information (name, max players)
  - Game configuration (word options)
  - Current game state (status, indices)
  - Relationships (players, words, events)

  Game records can have the following statuses:
  - `:lobby` - Initial state where players can join
  - `:playing` - Active gameplay
  - `:finished` - Game completed normally
  - `:game_over` - Game ended prematurely
  - `:archived` - Game no longer active

  This schema is used internally by the Games context and should not be used directly
  by other contexts. All game interactions should go through the Games context module.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias Forka.Games.Core.GameState
  alias Forka.Games.Core.TurnTimer
  alias Forka.Games.Schemas.Event
  alias Forka.Games.Schemas.GamePlayer
  alias Forka.Games.Schemas.GameWord
  alias Forka.Games.Schemas.Player
  alias Forka.Games.Schemas.WordOptions

  import Forka.Games.Core, only: [min_players_allowed: 0, max_players_allowed: 0]

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "games" do
    field :name, :string
    field :code, :string
    field :max_players, :integer
    field :turn_seconds, :integer, default: 60
    field :turn_deadline_at, :utc_datetime
    embeds_one :word_options, WordOptions, on_replace: :delete

    # The owner's id references Players by id only; `owner` is filled on load by
    # `Repository.put_players/1`, and `owner_username` only by the back office list.
    field :owner_id, :binary_id
    field :owner, :any, virtual: true
    field :owner_username, :string, virtual: true
    field :owner_guest_id, :binary_id

    has_one :guest_owner_seat, GamePlayer,
      foreign_key: :guest_id,
      references: :owner_guest_id

    field :status, Ecto.Enum,
      values: [:lobby, :playing, :finished, :archived, :game_over],
      default: :lobby

    field :current_game_word_index, :integer
    field :current_game_player_index, :integer
    field :tick, :integer, default: 0

    has_many :game_words, GameWord,
      foreign_key: :game_id,
      preload_order: [asc: :position],
      on_replace: :delete

    has_many :game_players, GamePlayer,
      foreign_key: :game_id,
      preload_order: [asc: :position],
      on_replace: :delete

    has_many :events, Event,
      foreign_key: :game_id,
      preload_order: [desc: :tick, desc: :at]

    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{
          id: Ecto.UUID.t() | nil,
          name: String.t() | nil,
          code: String.t() | nil,
          code: String.t() | nil,
          max_players: integer() | nil,
          turn_seconds: pos_integer() | nil,
          turn_deadline_at: DateTime.t() | nil,
          word_options: WordOptions.t() | keyword() | nil,
          owner_id: Ecto.UUID.t() | nil,
          owner_guest_id: Ecto.UUID.t() | nil,
          owner: Player.t() | nil,
          owner_username: String.t() | nil,
          status: GameState.status() | nil,
          current_game_word_index: non_neg_integer() | nil,
          current_game_player_index: non_neg_integer() | nil,
          tick: non_neg_integer(),
          game_words: [GameWord.t()] | Ecto.Association.NotLoaded.t(),
          game_players: [GamePlayer.t()] | Ecto.Association.NotLoaded.t(),
          events: [Event.t()] | Ecto.Association.NotLoaded.t(),
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  @doc false
  @spec insert_changeset(t(), map(), keyword()) :: Ecto.Changeset.t(t())
  def insert_changeset(game, attrs, opts \\ []) do
    wo_opts = Keyword.take(opts, [:allowed_category_ids])

    changeset =
      game
      |> cast(attrs, [:name, :max_players, :tick])
      |> cast_turn_seconds(attrs)
      |> update_change(:name, fn
        nil -> nil
        name when is_binary(name) -> String.trim(name)
      end)
      |> validate_required([:owner_id, :name, :max_players])
      |> validate_length(:name, max: 60, count: :graphemes)
      |> validate_number(:max_players,
        greater_than_or_equal_to: min_players_allowed(),
        less_than_or_equal_to: max_players_allowed(),
        message: "must be between #{min_players_allowed()} and #{max_players_allowed()} players"
      )
      |> foreign_key_constraint(:owner_id)
      |> unique_constraint(:code)
      |> check_constraint(:code, name: :code_must_be_six_crockford_characters)
      |> validate_turn_seconds()
      |> cast_embed(:word_options,
        with: fn wo, wo_attrs ->
          WordOptions.settings_changeset(wo, wo_attrs, wo_opts)
        end
      )
      |> validate_number(:tick, greater_than_or_equal_to: 0)

    if Keyword.get(opts, :auto_join_owner, false) do
      put_assoc(changeset, :game_players, [%GamePlayer{player_id: game.owner_id, position: 0}])
    else
      changeset
    end
  end

  @doc "Builds the changeset for game updates from the back office."
  @spec update_changeset(t(), map(), keyword()) :: Ecto.Changeset.t(t())
  def update_changeset(game, attrs, _opts \\ []) do
    update_game_changeset(game, attrs, &GamePlayer.changeset/2)
  end

  @doc false
  @spec state_changeset(t(), GameState.t()) :: Ecto.Changeset.t(t())
  def state_changeset(game, %GameState{} = state) do
    attrs = state |> from_game_state() |> to_map()

    game
    |> update_game_changeset(attrs, fn player, %{position: position} = player_attrs ->
      player
      |> GamePlayer.changeset(player_attrs)
      |> put_change(:position, position)
    end)
    |> put_change(:turn_deadline_at, state.turn_deadline_at)
    |> append_events(game.events, state.events)
  end

  # The history only grows: every saved event goes back exactly as it was loaded, so Ecto
  # writes nothing for it, and only an event with no id yet is inserted. A state that does
  # not know a saved event (it is stale) cannot delete it.
  defp append_events(changeset, saved_events, state_events) do
    new_events =
      for %Event{id: nil} = event <- state_events,
          do: Event.changeset(%Event{}, Event.to_map(event))

    put_assoc(changeset, :events, new_events ++ saved_events)
  end

  # The limit is cast on its own with no empty values: Ecto would turn a blank string into the
  # default of 60. A no-limit input ("" or "off") is made nil first.
  defp cast_turn_seconds(changeset, attrs),
    do: cast(changeset, TurnTimer.normalize_no_limit(attrs), [:turn_seconds], empty_values: [])

  defp update_game_changeset(game, attrs, player_changeset) do
    game
    |> cast(attrs, [
      :name,
      :max_players,
      :owner_id,
      :owner_guest_id,
      :status,
      :current_game_word_index,
      :current_game_player_index,
      :tick
    ])
    |> cast_turn_seconds(attrs)
    |> validate_required([:status])
    |> common_changeset(player_changeset)
    |> validate_status_update(game.status)
  end

  defp common_changeset(changeset, player_changeset) do
    changeset
    |> validate_owner_required()
    |> validate_settings()
    |> validate_turn_seconds()
    |> foreign_key_constraint(:owner_id)
    |> check_constraint(:owner_id, name: :games_at_most_one_owner)
    |> cast_assoc(:game_words)
    |> cast_assoc(:game_players, with: player_changeset)
    |> cast_embed(:word_options)
    |> validate_number(:tick, greater_than_or_equal_to: 0)
  end

  defp validate_owner_required(changeset) do
    if get_field(changeset, :status) == :archived do
      changeset
    else
      validate_owner_present(changeset)
    end
  end

  defp validate_owner_present(changeset) do
    if is_nil(get_field(changeset, :owner_guest_id)),
      do: validate_required(changeset, [:owner_id]),
      else: changeset
  end

  defp validate_settings(changeset) do
    changeset
    |> validate_required([:name, :max_players])
    |> validate_number(:max_players,
      greater_than_or_equal_to: min_players_allowed(),
      less_than_or_equal_to: max_players_allowed(),
      message: "must be between #{min_players_allowed()} and #{max_players_allowed()} players"
    )
  end

  defp validate_turn_seconds(changeset) do
    changeset
    |> validate_inclusion(:turn_seconds, TurnTimer.limits())
    |> check_constraint(:turn_seconds, name: :turn_seconds_must_be_a_listed_limit)
  end

  defp validate_status_update(changeset, current_status) do
    case current_status do
      :archived ->
        add_error(changeset, :status, "cannot update an archived game")

      _ ->
        changeset
    end
  end

  # Conversion functions
  @doc false
  @spec from_game_state(GameState.t()) :: t()
  def from_game_state(%GameState{} = game_state) do
    # Convert GameState to Game schema
    {owner_id, owner_guest_id} = split_owner(game_state.owner)
    guest_ids = guest_ids(game_state.game_players)

    %__MODULE__{
      id: game_state.id,
      name: game_state.name,
      code: game_state.code,
      status: game_state.status,
      max_players: game_state.max_players,
      turn_seconds: game_state.turn_seconds,
      turn_deadline_at: game_state.turn_deadline_at,
      tick: game_state.tick,
      current_game_word_index: game_state.current_game_word_index,
      current_game_player_index: game_state.current_game_player_index,
      word_options: game_state.word_options,
      owner_id: owner_id,
      owner_guest_id: owner_guest_id,
      game_words:
        game_state.game_words |> map_to_list_with_position() |> split_finishers(guest_ids),
      game_players: map_to_list_with_position(game_state.game_players),
      events: game_state.events
    }
  end

  @doc false
  @dialyzer {:no_opaque, to_game_state: 1}
  @spec to_game_state(t()) :: GameState.t()
  def to_game_state(%__MODULE__{} = game) do
    sorted_players =
      game.game_players
      |> Enum.map(&GamePlayer.restore_player/1)
      |> Enum.sort_by(&{&1.position, &1.id})

    %GameState{
      id: game.id,
      name: game.name,
      code: game.code,
      status: game.status,
      max_players: game.max_players,
      turn_seconds: game.turn_seconds,
      turn_deadline_at: game.turn_deadline_at,
      tick: game.tick,
      inserted_at: game.inserted_at,
      current_game_word_index: game.current_game_word_index,
      current_game_player_index:
        resolve_current_player_index(game.current_game_player_index, sorted_players),
      current_word_opener_index: resolve_word_opener_index(game, sorted_players),
      word_options: game.word_options,
      owner: resolve_owner(game, sorted_players),
      game_words: game.game_words |> Enum.map(&overlay_finisher/1) |> list_to_map(),
      game_players: indexed_map(sorted_players),
      events: game.events
    }
  end

  # Helper functions for conversion
  defp split_owner(%{guest?: true, id: id}), do: {nil, id}
  defp split_owner(%{id: id}), do: {id, nil}
  defp split_owner(_owner), do: {nil, nil}

  defp guest_ids(game_players) do
    for {_pos, %{player: %{guest?: true, id: id}}} <- game_players, into: MapSet.new(), do: id
  end

  defp split_finishers(words, guest_ids) do
    Enum.map(words, fn
      %{finished_by_id: id} = word when is_binary(id) ->
        if MapSet.member?(guest_ids, id),
          do: %{word | finished_by_id: nil, finished_by_guest_id: id},
          else: %{word | finished_by_guest_id: nil}

      word ->
        %{word | finished_by_guest_id: nil}
    end)
  end

  defp overlay_finisher(%{finished_by_guest_id: id} = word) when is_binary(id),
    do: %{word | finished_by_id: id, finished_by_guest_id: nil}

  defp overlay_finisher(word), do: word

  defp resolve_owner(%__MODULE__{owner_guest_id: guest_id}, sorted_players)
       when is_binary(guest_id) do
    Enum.find_value(sorted_players, fn
      %{player: %{id: ^guest_id} = player} -> player
      _seat -> nil
    end)
  end

  defp resolve_owner(%__MODULE__{owner: owner}, _sorted_players), do: owner

  defp map_to_list_with_position(map) when is_map(map) do
    Enum.map(map, fn {index, item} -> %{item | position: index} end)
  end

  defp list_to_map(list) when is_list(list) do
    list
    |> Enum.sort_by(& &1.position)
    |> indexed_map()
  end

  defp indexed_map(list) when is_list(list) do
    list
    |> Enum.with_index()
    |> Map.new(fn {v, k} -> {k, v} end)
  end

  defp resolve_current_player_index(nil, _sorted_players), do: nil
  defp resolve_current_player_index(_saved_index, []), do: nil

  defp resolve_current_player_index(saved_index, sorted_players) when is_integer(saved_index) do
    if distinct_positions?(sorted_players) do
      resolve_from_persisted_positions(saved_index, Enum.with_index(sorted_players))
    else
      if saved_index >= 0 and saved_index < length(sorted_players), do: saved_index, else: 0
    end
  end

  defp resolve_from_persisted_positions(saved_index, indexed_players) do
    find_exact_position(indexed_players, saved_index) ||
      find_next_alive_after(indexed_players, saved_index) ||
      find_first_alive(indexed_players) ||
      find_next_after(indexed_players, saved_index) ||
      0
  end

  defp find_exact_position(indexed_players, saved_index) do
    Enum.find_value(indexed_players, fn
      {%{position: ^saved_index}, idx} -> idx
      _ -> nil
    end)
  end

  defp find_next_alive_after(indexed_players, saved_index) do
    Enum.find_value(indexed_players, fn
      {%{position: pos, status: :alive}, idx} when pos > saved_index -> idx
      _ -> nil
    end)
  end

  defp find_first_alive(indexed_players) do
    Enum.find_value(indexed_players, fn
      {%{status: :alive}, idx} -> idx
      _ -> nil
    end)
  end

  defp find_next_after(indexed_players, saved_index) do
    Enum.find_value(indexed_players, fn
      {%{position: pos}, idx} when pos > saved_index -> idx
      _ -> nil
    end)
  end

  defp distinct_positions?(sorted_players) do
    positions = Enum.map(sorted_players, & &1.position)
    Enum.all?(positions, &is_integer/1) and length(Enum.uniq(positions)) == length(positions)
  end

  defp resolve_word_opener_index(%__MODULE__{status: :playing} = game, [_ | _] = sorted_players) do
    case latest_word_opener_event(game.events) do
      %{payload: %{} = payload} ->
        resolve_opener_from_payload(payload, sorted_players, game.current_game_word_index)

      _other ->
        Integer.mod(game.current_game_word_index || 0, length(sorted_players))
    end
  end

  defp resolve_word_opener_index(_game, _sorted_players), do: nil

  defp resolve_opener_from_payload(payload, sorted_players, word_index) do
    opener_id = event_field(payload, :opener_id, "opener_id")
    opener_index = event_field(payload, :opener_index, "opener_index")

    find_player_index_by_id(sorted_players, opener_id) ||
      resolve_opener_by_position(opener_index, sorted_players) ||
      Integer.mod(word_index || 0, length(sorted_players))
  end

  defp latest_word_opener_event(events) when is_list(events) do
    start_tick =
      events
      |> Enum.filter(&(&1.type == :game_started and is_integer(&1.tick)))
      |> Enum.map(& &1.tick)
      |> Enum.max(fn -> nil end)

    events
    |> Enum.filter(&word_opener_event?(&1, start_tick))
    |> Enum.max_by(
      fn event -> {event.tick, opener_event_rank(event.type)} end,
      fn -> nil end
    )
  end

  defp latest_word_opener_event(_events), do: nil

  defp word_opener_event?(event, start_tick) do
    is_integer(event.tick) and
      (is_nil(start_tick) or event.tick >= start_tick) and
      (event.type in [:game_started, :moved_to_next_word] or
         (event.type == :player_left and
            is_integer(event_field(event.payload, :opener_index, "opener_index"))))
  end

  defp opener_event_rank(:moved_to_next_word), do: 2
  defp opener_event_rank(:player_left), do: 1
  defp opener_event_rank(_type), do: 0

  defp event_field(%{} = payload, atom_key, string_key) do
    Map.get(payload, atom_key, Map.get(payload, string_key))
  end

  defp event_field(_payload, _atom_key, _string_key), do: nil

  defp find_player_index_by_id(sorted_players, opener_id) when is_binary(opener_id) do
    Enum.find_index(sorted_players, fn gp ->
      (gp.player_id || (gp.player && gp.player.id)) == opener_id
    end)
  end

  defp find_player_index_by_id(_sorted_players, _opener_id), do: nil

  defp resolve_opener_by_position(opener_index, sorted_players)
       when is_integer(opener_index) and sorted_players != [] do
    if distinct_positions?(sorted_players) do
      count =
        Enum.count(sorted_players, fn gp ->
          is_integer(gp.position) and gp.position <= opener_index
        end)

      Integer.mod(count - 1, length(sorted_players))
    else
      if opener_index >= 0 and opener_index < length(sorted_players), do: opener_index
    end
  end

  defp resolve_opener_by_position(_opener_index, _sorted_players), do: nil

  @doc """
  Converts a Game schema struct to a plain map.

  This function removes Ecto metadata and virtual fields, and processes nested associations
  to ensure they are also converted to plain maps. It's useful for serialization or when
  preparing data for database operations.

  ## Parameters

    * `game` - The Game schema struct to convert

  ## Returns

  A map representation of the Game with all Ecto metadata and associations properly processed.
  """
  @spec to_map(t()) :: map()
  def to_map(%__MODULE__{} = game) do
    # Then convert the Game schema to a map, removing the __struct__ and other Ecto metadata
    game_params = Map.from_struct(game)

    # Clean up any virtual fields or associations that might cause issues
    game_params
    |> Map.drop([:__meta__, :owner, :guest_owner_seat, :events, :inserted_at, :updated_at])
    |> Map.update(:game_words, [], fn words -> Enum.map(words, &game_word_params/1) end)
    |> Map.update(:game_players, [], fn game_players ->
      Enum.map(game_players, fn game_player ->
        game_player
        |> Map.from_struct()
        |> Map.drop([:__meta__, :player, :game, :game_id, :inserted_at, :updated_at])
      end)
    end)
    |> Map.update(:word_options, nil, fn word_options ->
      if word_options do
        word_options
        |> Map.from_struct()
        |> Map.drop([:__meta__])
      else
        %{}
      end
    end)
  end

  defp game_word_params(game_word) do
    game_word
    |> Map.from_struct()
    |> Map.update(:word, nil, &(&1 |> Map.from_struct() |> Map.drop([:__meta__])))
    |> Map.drop([:__meta__, :game, :game_id, :inserted_at, :updated_at])
    |> Map.update(:guesses, [], fn guesses -> Enum.map(guesses, &Map.from_struct/1) end)
  end
end
