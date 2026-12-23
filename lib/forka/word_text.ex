defmodule Forka.WordText do
  @moduledoc """
  Pure text rules for dictionary words, shared by the `Forka.Words` and `Forka.Games`
  Contexts: normalization for distinctness (case and accents folded), supported input
  letters, playability, and the rules a dictionary word follows (`check_text/1`).
  """

  @typedoc "The rule a dictionary word's text breaks."
  @type broken_rule :: :blank | :characters | :separators

  @supported_letters Enum.map(?A..?Z, &<<&1>>)
  @supported_normalized_letters MapSet.new(@supported_letters, &String.downcase/1)

  @doc """
  Returns the canonical list of uppercase letters supported by the game input.
  """
  @spec supported_letters() :: [String.t()]
  def supported_letters, do: @supported_letters

  @doc """
  Normalizes a single guessed letter to its lowercase ASCII base letter (`"a"`..`"z"`).

  Folds case and diacritics (e.g. `"A"` -> `{:ok, "a"}`, `"Ç"` -> `{:ok, "c"}`,
  `"ã"` -> `{:ok, "a"}`). Returns `:error` for empty strings, spaces, hyphens, digits,
  multi-character strings, oversized payloads, or unsupported letters.
  """
  @spec normalize_letter(term()) :: {:ok, String.t()} | :error
  def normalize_letter(letter) when is_binary(letter) and byte_size(letter) <= 16 do
    case String.next_grapheme(letter) do
      {grapheme, ""} ->
        folded =
          grapheme
          |> String.normalize(:nfd)
          |> String.replace(~r/\p{Mn}/u, "")
          |> String.downcase()

        if MapSet.member?(@supported_normalized_letters, folded) do
          {:ok, folded}
        else
          :error
        end

      _other ->
        :error
    end
  end

  def normalize_letter(_other), do: :error

  @doc """
  Cleans `text` and checks it against the rules every dictionary word follows.

  Cleaning composes accents (NFC), trims spaces at both ends and downcases. Then every
  letter must fold to `a`..`z`, and only single spaces or hyphens may stand between letters.
  """
  @spec check_text(String.t() | nil) :: {:ok, String.t()} | {:error, broken_rule()}
  def check_text(nil), do: {:error, :blank}

  def check_text(text) when is_binary(text) do
    text = text |> String.normalize(:nfc) |> String.trim(" ") |> String.downcase()

    cond do
      text == "" -> {:error, :blank}
      not only_allowed_characters?(text) -> {:error, :characters}
      String.match?(text, ~r/\A-|-\z|[ -]{2}/) -> {:error, :separators}
      true -> {:ok, text}
    end
  end

  # Decomposed, a guessable letter is a-z followed by its accents (Vietnamese has two).
  defp only_allowed_characters?(text) do
    String.valid?(text) and
      text |> String.normalize(:nfd) |> String.match?(~r/\A(?:[a-z]\p{Mn}{0,2}|[ -])+\z/u)
  end

  @doc "Returns the `normalize_text/1` keys of the `texts` that follow the rules."
  @spec distinct_keys([String.t() | nil]) :: MapSet.t(String.t())
  def distinct_keys(texts) do
    for text <- texts, {:ok, text} <- [check_text(text)], into: MapSet.new() do
      normalize_text(text)
    end
  end

  @doc "Says in English, for an admin or a log, which rule a word broke."
  @spec rule_message(broken_rule() | :duplicate) :: String.t()
  def rule_message(:blank), do: "can't be blank"

  def rule_message(:characters),
    do: "can only have the letters A to Z, accents, spaces and hyphens"

  def rule_message(:separators), do: "can only have single spaces or hyphens, between letters"
  def rule_message(:duplicate), do: "is already a word in this language"

  @doc """
  Normalizes dictionary word text for distinctness comparison by folding accents and
  diacritics, stripping non-letter/space/hyphen characters, collapsing repeated spaces
  and hyphens, trimming, and downcasing.
  """
  @spec normalize_text(String.t() | nil) :: String.t()
  def normalize_text(nil), do: ""

  def normalize_text(text) when is_binary(text) do
    text
    |> String.normalize(:nfd)
    |> String.replace(~r/[^\p{L}\s\-]+/u, "")
    |> String.replace(~r/\s{2,}/u, " ")
    |> String.replace(~r/-{2,}/u, "-")
    |> String.trim()
    |> String.downcase()
    |> String.normalize(:nfc)
  end

  @doc """
  Returns true when `text` contains at least one letter after normalization and every
  normalized letter is supported by `supported_letters/0`.
  """
  @spec playable_text?(term()) :: boolean()
  def playable_text?(text) when is_binary(text) do
    letters =
      text
      |> normalize_text()
      |> String.replace(~r/[\s\-]+/u, "")
      |> String.graphemes()

    letters != [] and Enum.all?(letters, &MapSet.member?(@supported_normalized_letters, &1))
  end

  def playable_text?(_other), do: false
end
