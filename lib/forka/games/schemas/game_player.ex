defmodule Forka.Games.Schemas.GamePlayer do
  @moduledoc """
  This module represents a player within a specific game session.

  Each game player has:
  - A player struct containing the base player information (required)
  - A status indicating if the player is alive or dead (defaults to :alive)
  - Lives remaining in the game (defaults to 6)
  - A connection status indicating if connected/disconnected (defaults to :disconnected)
  - A score that tracks points earned in the current game (defaults to 0)

  The GamePlayer wraps the base Player struct with game-specific attributes like lives, status, and score,
  allowing the same player to participate in multiple games with different states.
  """

  use Ecto.Schema

  alias Forka.Games.Schemas.Game
  alias Forka.Games.Schemas.Player

  import Ecto.Changeset

  # Player in hangman starts with 6 lives
  @initial_lives 6
  # Letters found in a word someone else closed never bring the rope above this (MAX-80)
  @max_restored_lives 5

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "game_players" do
    belongs_to :game, Game
    # References Players by id only; `player` is filled on load (`Repository.put_players/1`
    # for an account seat, `restore_player/1` for a guest seat).
    field :player_id, :binary_id
    field :player, :any, virtual: true
    field :guest_id, :binary_id
    field :guest_name, :string
    field :guest_browser_hash, :binary, redact: true
    field :status, Ecto.Enum, values: [:alive, :out_for_word, :dead], default: :alive
    field :lives, :integer, default: @initial_lives
    field :score, :integer, default: 0
    field :position, :integer, default: 0

    timestamps(type: :utc_datetime)
  end

  @type t :: %__MODULE__{
          id: Ecto.UUID.t() | nil,
          game_id: Ecto.UUID.t() | nil,
          game: Game.t() | Ecto.Association.NotLoaded.t(),
          player_id: Ecto.UUID.t() | nil,
          player: Player.t() | nil,
          guest_id: Ecto.UUID.t() | nil,
          guest_name: String.t() | nil,
          guest_browser_hash: binary() | nil,
          status: :alive | :out_for_word | :dead | nil,
          lives: integer() | nil,
          score: integer() | nil,
          position: non_neg_integer() | nil,
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  @doc "Casts attributes for a player participating in a game."
  @spec changeset(t(), map()) :: Ecto.Changeset.t(t())
  def changeset(game_player, attrs) do
    game_player
    |> cast(attrs, [
      :player_id,
      :guest_id,
      :guest_name,
      :guest_browser_hash,
      :status,
      :lives,
      :score
    ])
    |> validate_required([:status, :lives, :score])
    |> validate_identity()
    |> validate_number(:lives, greater_than_or_equal_to: 0, less_than_or_equal_to: @initial_lives)
    |> validate_number(:score, greater_than_or_equal_to: 0)
    |> validate_rope_state()
    |> foreign_key_constraint(:player_id)
    |> check_constraint(:player_id, name: :game_players_one_identity)
    |> unique_constraint(:guest_id)
    |> unique_constraint(:guest_browser_hash,
      name: :game_players_game_id_guest_browser_hash_index
    )
  end

  @doc false
  @spec new(Player.t()) :: t()
  def new(%Player{} = player), do: %__MODULE__{player: player, player_id: player.id}

  @doc false
  @spec new_guest(Ecto.UUID.t(), String.t(), binary()) :: t()
  def new_guest(guest_id, name, browser_hash)
      when is_binary(guest_id) and is_binary(name) and is_binary(browser_hash) do
    %__MODULE__{
      player: Player.guest(guest_id, name),
      guest_id: guest_id,
      guest_name: name,
      guest_browser_hash: browser_hash
    }
  end

  @doc "Fills the in-memory participant of a guest seat from its stored columns."
  @spec restore_player(t()) :: t()
  def restore_player(%__MODULE__{guest_id: guest_id, guest_name: name} = game_player)
      when is_binary(guest_id) and is_binary(name),
      do: %{game_player | player: Player.guest(guest_id, name)}

  def restore_player(%__MODULE__{} = game_player), do: game_player

  @doc false
  @spec decrement_lives(t()) :: t()
  def decrement_lives(%__MODULE__{status: :alive, lives: lives} = game_player) when lives > 1,
    do: %{game_player | lives: lives - 1}

  @doc false
  def decrement_lives(%__MODULE__{status: :alive, lives: lives} = game_player)
      when lives <= 1,
      do: %{game_player | lives: 0, status: :out_for_word}

  @doc false
  def decrement_lives(%__MODULE__{} = game_player), do: game_player

  @doc false
  @spec reset_lives(t()) :: t()
  def reset_lives(%__MODULE__{} = game_player),
    do: %{game_player | lives: @initial_lives, status: :alive}

  @doc """
  Gives back up to `count` tries to a player still playing the word, never above 5 of 6.
  A player who already has 5 or 6 tries, sat the word out or gave up is unchanged.
  """
  @spec restore_lives(t(), non_neg_integer()) :: t()
  def restore_lives(%__MODULE__{status: :alive, lives: lives} = game_player, count)
      when is_integer(count) and count >= 0 and lives < @max_restored_lives,
      do: %{game_player | lives: min(lives + count, @max_restored_lives)}

  def restore_lives(%__MODULE__{} = game_player, count) when is_integer(count) and count >= 0,
    do: game_player

  @doc false
  @spec give_up(t()) :: t()
  def give_up(%__MODULE__{} = game_player),
    do: %{game_player | status: :dead, lives: 0}

  @doc false
  @spec add_score(t(), integer()) :: t()
  def add_score(%__MODULE__{status: :alive, score: score} = game_player, points)
      when is_integer(points) do
    %{game_player | score: score + points}
  end

  def add_score(%__MODULE__{} = game_player, points) when is_integer(points), do: game_player

  @doc false
  @spec died?(t()) :: boolean()
  def died?(%__MODULE__{status: :dead}), do: true
  def died?(%__MODULE__{}), do: false

  @doc false
  @spec alive?(t()) :: boolean()
  def alive?(%__MODULE__{status: :alive}), do: true
  def alive?(%__MODULE__{}), do: false

  @doc false
  @spec out_for_word?(t()) :: boolean()
  def out_for_word?(%__MODULE__{status: :out_for_word}), do: true
  def out_for_word?(%__MODULE__{}), do: false

  @doc false
  @spec in_match?(t()) :: boolean()
  def in_match?(%__MODULE__{status: status}) when status in [:alive, :out_for_word], do: true
  def in_match?(%__MODULE__{}), do: false

  defp validate_identity(changeset) do
    guest_fields = [:guest_id, :guest_name, :guest_browser_hash]

    if Enum.all?(guest_fields, &is_nil(get_field(changeset, &1))) do
      validate_required(changeset, [:player_id])
    else
      changeset
      |> validate_required(guest_fields)
      |> validate_change(:player_id, fn :player_id, _id ->
        [player_id: "must be empty for a guest seat"]
      end)
    end
  end

  defp validate_rope_state(changeset) do
    status = get_field(changeset, :status)
    lives = get_field(changeset, :lives)

    cond do
      status == :alive and lives == 0 ->
        add_error(changeset, :lives, "must be greater than 0 while player is alive")

      status in [:dead, :out_for_word] and is_integer(lives) and lives > 0 ->
        add_error(changeset, :lives, "must be 0 when player is eliminated")

      true ->
        changeset
    end
  end
end
