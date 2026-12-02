defmodule Forka.WordText do
  @moduledoc """
  Pure text rules for dictionary words, shared by the `Forka.Words` and `Forka.Games`
  Contexts: normalization for distinctness (case and accents folded), supported input
  letters, and playability.
  """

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
