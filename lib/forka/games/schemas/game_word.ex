defmodule Forka.Games.Schemas.GameWord do
  @moduledoc """
  This module represents a word being played in a game session, tracking guesses and game state.

  Each GameWord has:
  - A Word struct containing the actual word and metadata
  - A list of guesses made by players
  - The ID of the player who finished guessing the word (if completed)

  This module handles all game logic related to guessing letters, checking word completion,
  and managing the game state for a single word.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias Forka.Games.Schemas.Game
  alias Forka.Games.Schemas.Guess
  alias Forka.Games.Schemas.Word

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "game_words" do
    belongs_to :game, Game
    embeds_one :word, Word
    embeds_many :guesses, Guess

    field :finished_by_id, :binary_id
    field :finished_by_guest_id, :binary_id
    field :base_word_id, :binary_id
    field :position, :integer, default: 0

    timestamps()
  end

  @type t :: %__MODULE__{
          id: Ecto.UUID.t() | nil,
          game_id: Ecto.UUID.t() | nil,
          game: Game.t() | Ecto.Association.NotLoaded.t(),
          word: Word.t() | nil,
          guesses: [Guess.t()],
          finished_by_id: Ecto.UUID.t() | nil,
          finished_by_guest_id: Ecto.UUID.t() | nil,
          base_word_id: Ecto.UUID.t() | nil,
          position: non_neg_integer() | nil,
          inserted_at: NaiveDateTime.t() | nil,
          updated_at: NaiveDateTime.t() | nil
        }

  @doc false
  @spec changeset(t(), map()) :: Ecto.Changeset.t(t())
  def changeset(game_word, attrs) do
    game_word
    |> cast(attrs, [:finished_by_id, :finished_by_guest_id, :base_word_id, :position])
    |> cast_embed(:word)
    |> cast_embed(:guesses)
    |> foreign_key_constraint(:base_word_id)
    |> check_constraint(:finished_by_id, name: :game_words_at_most_one_finisher)
  end

  @doc "Converts the game word and its embedded word to a map."
  @spec to_map(t()) :: map()
  def to_map(%__MODULE__{} = game_word) do
    %{
      id: game_word.id,
      word: Word.to_map(game_word.word),
      finished_by_id: game_word.finished_by_id
    }
  end

  @doc """
  Creates a new GameWord struct for the given Word.

  ## Parameters
    - word: A Word struct containing the word to be guessed

  ## Examples
      iex> word = Word.new("hello", "greeting")
      iex> GameWord.new(word)
      #GameWord<word: #Word<hello (greeting)>, guesses: [], display: "_____", finished?: false>
  """
  @spec new(Word.t()) :: t()
  def new(%Word{} = word), do: %__MODULE__{word: word, base_word_id: word.id}

  @doc """
  Processes a letter guess from a player.

  ## Parameters
    - game_word: The current GameWord struct
    - letter: The canonical letter being guessed (already normalized by `Forka.Games.guess/3`)
    - guessed_by_player_id: ID of the player making the guess

  ## Returns
    - `{:ok, updated_game_word, guess}` if the guess was valid, where guess is the new Guess struct
    - `{:error, :letter_already_guessed}` if the letter was already guessed

  ## Examples
      iex> game_word = GameWord.new(Word.new("hello", "greeting"))
      iex> {:ok, _game_word, guess} = GameWord.guess(game_word, "h", "player1")
      iex> Map.put(guess, :guessed_at, nil)
      %Forka.Games.Schemas.Guess{letter: \"h\", guessed_by_player_id: \"player1\", correct?: true}
  """
  @spec guess(t(), String.t(), Ecto.UUID.t()) ::
          {:ok, t(), Guess.t()} | {:error, :letter_already_guessed}
  def guess(%__MODULE__{guesses: guesses, word: word} = game_word, letter, guessed_by_player_id) do
    if can_guess_letter?(guesses, letter) do
      correct? = Word.contain_letter?(word, letter)
      guess = Guess.new(letter, guessed_by_player_id, correct?)
      new_guesses = [guess | guesses]

      {:ok, check_finished(%{game_word | guesses: new_guesses}, guessed_by_player_id), guess}
    else
      {:error, :letter_already_guessed}
    end
  end

  @doc """
  Returns a list showing which letters of the word have been found.

  ## Parameters
    - game_word: The GameWord struct to check

  ## Returns
  List of tuples in the format `{:found, letter}` or `:hidden`

  ## Examples
      iex> game_word = GameWord.new(Word.new("hello", "greeting"))
      iex> {:ok, game_word, _guess} = GameWord.guess(game_word, "h", "player1")
      iex> GameWord.display_word_letters(game_word)
      [{:found, "h"}, :hidden, :hidden, :hidden, :hidden]
  """
  @spec display_word_letters(t()) :: [{:found, String.t()} | :hidden]
  def display_word_letters(%__MODULE__{word: word, guesses: guesses}),
    do: Word.check_word_letters(word, guessed_letters(guesses))

  @doc """
  Checks if the word has been completely guessed.

  ## Parameters
    - game_word: The GameWord struct to check

  ## Returns
  Boolean indicating if all letters have been guessed
  """
  @spec finished?(t()) :: boolean()
  def finished?(%__MODULE__{word: word, guesses: guesses}),
    do: Word.finished?(word, guessed_letters(guesses))

  @doc """
  Returns all guesses made by a specific player.

  ## Parameters
    - game_word: The GameWord struct to check
    - player_id: The ID of the player

  ## Returns
  List of Guess structs made by the player
  """
  @spec guesses_from_player(t(), Ecto.UUID.t()) :: [Guess.t()]
  def guesses_from_player(%__MODULE__{guesses: guesses}, player_id),
    do: Enum.filter(guesses, &(&1.guessed_by_player_id == player_id))

  defp can_guess_letter?([], _), do: true

  defp can_guess_letter?(guesses, letter),
    do: !Enum.any?(guesses, &(&1.letter == String.downcase(letter)))

  defp check_finished(%__MODULE__{guesses: guesses, word: word} = game_word, finished_by_id) do
    if Word.finished?(word, guessed_letters(guesses)) do
      %{game_word | finished_by_id: finished_by_id}
    else
      game_word
    end
  end

  defp guessed_letters(guesses), do: Enum.map(guesses, & &1.letter)
end

defimpl Inspect, for: Forka.Games.Schemas.GameWord do
  import Inspect.Algebra

  alias Forka.Games.Schemas.GameWord

  def inspect(%GameWord{word: word, guesses: guesses} = game_word, opts) do
    # Computed fields
    word_letters = GameWord.display_word_letters(game_word)
    finished? = GameWord.finished?(game_word)

    word_display =
      word_letters
      |> Enum.map_join("", fn
        {:found, letter} -> letter
        :hidden -> "_"
      end)

    concat([
      "#GameWord<",
      # Stored fields
      "word: ",
      to_doc(word, opts),
      ", guesses: ",
      to_doc(guesses, opts),
      # Computed fields
      ", display: \"",
      word_display,
      "\"",
      ", finished?: ",
      to_doc(finished?, opts),
      ">"
    ])
  end
end
