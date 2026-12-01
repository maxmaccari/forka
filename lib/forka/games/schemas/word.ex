defmodule Forka.Games.Schemas.Word do
  @moduledoc """
  This module represents a word in the Forka game, providing functionality to manage words,
  check letters, and track game progress.

  Each word has:
  - A word value (required)
  - A category (required)
  - An optional hint

  The module handles special characters and accents in words automatically.
  """

  use Ecto.Schema

  alias Forka.WordText

  # This module is implemented as an embedded schema because it's designed to be stored
  # as a snapshot within `Forka.Games.Schemas.GameWord` entities. This approach ensures that any changes to the
  # original word in the database won't affect ongoing games where players are already
  # making guesses on that word.

  # By embedding the word data directly, we create an immutable record of the word as it
  # was when the game started, preserving the integrity of the game state regardless of
  # future word modifications.

  embedded_schema do
    field :text, :string
    field :hint, :string
    field :category, :string
    field :language, :string, default: "en"
  end

  @type t :: %__MODULE__{
          id: Ecto.UUID.t() | nil,
          text: String.t() | nil,
          hint: String.t() | nil,
          category: String.t() | nil,
          language: String.t() | nil
        }

  import Ecto.Changeset

  @doc false
  @spec changeset(t(), map()) :: Ecto.Changeset.t(t())
  def changeset(word, attrs) do
    # Used internally by Ecto when persisting through cast_embedded
    # This function won't be called directly in application code
    word
    |> cast(attrs, [:text, :category, :hint, :language])
    |> validate_required([:text, :category])
    |> update_change(:text, &normalize_stored_text/1)
  end

  @doc false
  @spec to_map(t()) :: map()
  def to_map(%__MODULE__{} = word) do
    %{
      text: word.text,
      category: word.category,
      hint: word.hint,
      language: word.language
    }
  end

  @doc """
  Creates a new Word struct.

  ## Parameters
    - word: The word to be guessed
    - category: The category the word belongs to
    - hint: Optional hint for the word

  ## Examples
      iex> Word.new("elixir", "programming")
      #Word<elixir (programming)>

      iex> Word.new("café", "food", "Hot beverage")
      #Word<café (food)>
  """
  @spec new(String.t(), String.t(), String.t() | nil, String.t()) :: t()
  def new(text, category, hint \\ nil, language \\ "en") do
    %__MODULE__{
      text: normalize_stored_text(text),
      category: category,
      hint: hint,
      language: language
    }
  end

  @doc """
  Creates a Word struct from a map containing word data.

  ## Parameters
    - map: A map containing at least :text and :category keys, with optional :hint and :language keys

  ## Examples
      iex> Word.from_map(%{text: "elixir", category: "programming"})
      #Word<elixir (programming)>

      iex> Word.from_map(%{text: "café", category: "food", hint: "Hot beverage", language: "pt"})
      #Word<café (food)>
  """
  @spec from_map(%{
          required(:text) => String.t(),
          required(:category) => String.t(),
          optional(atom()) => term()
        }) :: t()
  def from_map(%{text: text, category: category} = map) do
    hint = Map.get(map, :hint)
    language = Map.get(map, :language, "en")

    new(text, category, hint, language)
  end

  defp normalize_stored_text(text) do
    text
    |> String.normalize(:nfc)
    |> String.trim()
    |> sanitize_text()
    |> String.downcase()
  end

  defp sanitize_text(text) do
    text
    # Replace multiple spaces with a single space
    |> String.replace(~r/\s{2,}/u, " ")
    # Replace multiple hyphens with a single hyphen
    |> String.replace(~r/-{2,}/u, "-")
    # Remove special characters
    |> String.replace(~r/[^\p{L}\s\-]+/u, "")
  end

  @doc """
  Checks which letters from the given list are present in the word.
  Returns a list of tuples indicating if each letter was found in the word or hidden.

  The function considers letters in a case-insensitive manner and treats spaces and hyphens as found characters.

  ## Parameters
    - word: Word struct
    - letters: List of letters to check

  ## Examples
      iex> word = Word.new("hello", "greeting")
      iex> Word.check_word_letters(word, ["h", "x", "l"])
      [{:found, "h"}, :hidden, {:found, "l"}, {:found, "l"}, :hidden]

      iex> word = Word.new("café", "food")
      iex> Word.check_word_letters(word, ["c", "a", "f", "e", "x"])
      [{:found, "c"}, {:found, "a"}, {:found, "f"}, {:found, "é"}]
  """
  @spec check_word_letters(t(), [String.t()]) :: [{:found, String.t()} | :hidden]
  def check_word_letters(%__MODULE__{text: text}, letters) when is_list(letters) do
    guessed = MapSet.new(letters, &String.downcase/1)
    normalized_text = text |> normalized_text() |> String.graphemes()
    displayable_text = String.graphemes(text)

    for {letter, display_letter} <- Enum.zip(normalized_text, displayable_text) do
      if MapSet.member?(guessed, letter) or letter in [" ", "-"] do
        {:found, display_letter}
      else
        :hidden
      end
    end
  end

  @doc """
  Checks if a letter is present in the word.

  ## Parameters
    - word: Word struct
    - letter: Single letter to check

  ## Examples
      iex> word = Word.new("hello", "greeting")
      iex> Word.contain_letter?(word, "h")
      true
      iex> Word.contain_letter?(word, "x")
      false
  """
  @spec contain_letter?(t(), String.t()) :: boolean()
  def contain_letter?(%__MODULE__{text: text}, letter) when is_binary(letter),
    do: String.downcase(letter) in unique_letters(text)

  @doc """
  Checks if all letters in the word have been guessed.

  ## Parameters
    - word: Word struct
    - guessed_letters: List of letters that have been guessed

  ## Examples
      iex> word = Word.new("hi", "greeting")
      iex> Word.finished?(word, ["h", "i"])
      true
      iex> Word.finished?(word, ["h"])
      false
  """
  @spec finished?(t(), [String.t()]) :: boolean()
  def finished?(%__MODULE__{text: text}, guessed_letters) when is_list(guessed_letters) do
    text
    |> remove_spaces_and_hyphens()
    |> unique_letters()
    |> Enum.all?(&(&1 in guessed_letters))
  end

  defp remove_spaces_and_hyphens(text), do: String.replace(text, ~r/[\s\-]+/u, "")

  @doc """
  Counts how many times a letter appears in a word.

  ## Parameters
    - word: Word struct
    - letter: Single letter to count occurrences of

  ## Examples
      iex> word = Word.new("hello", "greeting")
      iex> Word.letters_count_in_word(word, "l")
      2
      iex> Word.letters_count_in_word(word, "x")
      0
  """
  @spec letters_count_in_word(t(), String.t()) :: non_neg_integer()
  def letters_count_in_word(%__MODULE__{text: text}, letter) when is_binary(letter) do
    downcase_letter = String.downcase(letter)

    text
    |> normalized_text()
    |> String.graphemes()
    |> Enum.filter(&(&1 == downcase_letter))
    |> length()
  end

  @doc """
  Returns the length of the word's text.

  ## Parameters
    - word: Word struct

  ## Examples
      iex> word = Word.new("hello", "greeting")
      iex> Word.letters_count(word)
      5
  """
  @spec letters_count(t()) :: non_neg_integer()
  def letters_count(%__MODULE__{text: text}),
    do: text |> remove_spaces_and_hyphens() |> String.length()

  @doc """
  Returns the category of the word.

  ## Parameters
    - word: Word struct

  ## Examples
      iex> word = Word.new("hello", "greeting")
      iex> Word.category(word)
      "greeting"
  """
  @spec category(t()) :: String.t() | nil
  def category(%__MODULE__{category: category}), do: category

  @doc """
  Returns the hint for the word.

  ## Parameters
    - word: Word struct

  ## Examples
      iex> word = Word.new("hello", "greeting", "A common salutation")
      iex> Word.hint(word)
      "A common salutation"
  """
  @spec hint(t()) :: String.t() | nil
  def hint(%__MODULE__{hint: hint}), do: hint

  @doc """
  Returns the language of the word.

  ## Parameters
    - word: Word struct

  ## Examples
      iex> word = %Word{text: "hello", category: "greeting", language: "en"}
      iex> Word.language(word)
      "en"
  """
  @spec language(t()) :: String.t() | nil
  def language(%__MODULE__{language: language}), do: language

  @doc """
  Returns true when the word contains at least one guessable letter after normalization.
  """
  @spec playable?(t() | nil) :: boolean()
  def playable?(%__MODULE__{text: text}), do: WordText.playable_text?(text)
  def playable?(nil), do: false

  @doc """
  Returns the normalized distinctness key (case and accents folded) for the word.
  """
  @spec normalized_key(t()) :: String.t()
  def normalized_key(%__MODULE__{text: text}), do: WordText.normalize_text(text)

  # Helpers

  defp normalized_text(text) do
    text
    |> String.normalize(:nfd)
    |> String.replace(~r/[^\p{L}\s\-]/u, "")
    |> String.normalize(:nfc)
  end

  defp unique_letters(text) do
    text
    |> normalized_text()
    |> String.graphemes()
    |> Enum.uniq()
    |> Enum.sort()
  end
end

defimpl String.Chars, for: Forka.Games.Schemas.Word do
  def to_string(%Forka.Games.Schemas.Word{text: text}), do: text
end

defimpl Inspect, for: Forka.Games.Schemas.Word do
  import Inspect.Algebra

  def inspect(%Forka.Games.Schemas.Word{text: text, category: category}, _opts) do
    concat(["#Word<", text, " (", category, ")>"])
  end
end
