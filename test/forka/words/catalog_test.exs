defmodule Forka.Words.CatalogTest do
  @moduledoc """
  Checks the curated pt-BR seed catalog (`priv/repo/seeds/words-pt.csv`) against the
  mechanical parts of the clue rule in `docs/word-clues.md` (MAX-11). No database.
  """
  use ExUnit.Case, async: true

  alias Forka.WordText

  @csv_path Path.expand("../../../priv/repo/seeds/words-pt.csv", __DIR__)
  @header ["category", "language", "name", "hint"]
  @categories [
    "Animais",
    "Comidas",
    "Esportes",
    "Filmes e Séries",
    "Lugares",
    "Música",
    "Objetos",
    "Tecnologia"
  ]
  @bands [:short, :medium, :long]
  @banned_hint_openings ["estudo", "que ", "aquele", "aquela"]

  setup_all do
    [header | raw_rows] =
      @csv_path
      |> File.stream!()
      |> CSV.decode!()
      |> Enum.to_list()

    rows = Enum.map(raw_rows, &to_row(header, &1))
    %{header: header, raw_rows: raw_rows, rows: rows}
  end

  test "C-1: the catalog has the four-column header, only pt rows and exactly the eight curated categories",
       %{header: header, raw_rows: raw_rows, rows: rows} do
    assert header == @header
    assert Enum.reject(raw_rows, &(length(&1) == 4)) == []
    assert rows |> Enum.map(& &1.language) |> Enum.uniq() == ["pt"]
    assert rows |> Enum.map(& &1.category) |> Enum.uniq() |> Enum.sort() == Enum.sort(@categories)
  end

  test "C-2: every curated category has at least 24 answers", %{rows: rows} do
    counts = Enum.frequencies_by(rows, & &1.category)
    thin = for category <- @categories, Map.get(counts, category, 0) < 24, do: category

    assert thin == []
  end

  test "C-3: every answer is lowercase, playable and made only of letters, single spaces and single hyphens",
       %{rows: rows} do
    invalid = for %{name: name} <- rows, not valid_name?(name), do: name

    assert invalid == []
  end

  test "C-4: no answer repeats in the file, even after accents and case are folded", %{rows: rows} do
    repeated =
      rows
      |> Enum.frequencies_by(&WordText.normalize_text(&1.name))
      |> Enum.filter(fn {_name, count} -> count > 1 end)
      |> Enum.map(fn {name, _count} -> name end)
      |> Enum.sort()

    assert repeated == []
  end

  test "C-5: every category has at least 6 short, 6 medium and 6 long answers", %{rows: rows} do
    thin =
      for category <- @categories,
          band <- @bands,
          Enum.count(rows, &(&1.category == category and band(&1.name) == band)) < 6,
          do: {category, band}

    assert thin == []
  end

  test "C-6: every hint is one unique comma-free phrase of at most 60 characters with an allowed opening",
       %{rows: rows} do
    invalid = for %{name: name, hint: hint} <- rows, not valid_hint_shape?(hint), do: {name, hint}

    repeated =
      rows
      |> Enum.frequencies_by(& &1.hint)
      |> Enum.filter(fn {_hint, count} -> count > 1 end)
      |> Enum.map(fn {hint, _count} -> hint end)
      |> Enum.sort()

    assert invalid == []
    assert repeated == []
  end

  test "C-7: no hint contains its full answer or a word of it with 4 or more letters, accents folded",
       %{rows: rows} do
    leaking = for %{name: name, hint: hint} <- rows, leaks_answer?(name, hint), do: {name, hint}

    assert leaking == []
  end

  defp to_row(header, values) do
    fields = header |> Enum.zip(values) |> Map.new()

    %{
      category: fields["category"],
      language: fields["language"],
      name: fields["name"],
      hint: fields["hint"]
    }
  end

  defp valid_name?(name) do
    name == String.downcase(name) and WordText.playable_text?(name) and
      String.match?(name, ~r/\A\p{L}+(?:[ \-]\p{L}+)*\z/u)
  end

  defp band(name) do
    name
    |> WordText.normalize_text()
    |> String.replace(~r/[\s\-]/u, "")
    |> String.length()
    |> band_for_length()
  end

  defp band_for_length(length) when length <= 6, do: :short
  defp band_for_length(length) when length <= 9, do: :medium
  defp band_for_length(_length), do: :long

  defp valid_hint_shape?(hint) when is_binary(hint) do
    folded = WordText.normalize_text(hint)

    hint == String.trim(hint) and String.length(hint) in 1..60 and
      String.match?(hint, ~r/\A\p{Lu}/u) and not String.ends_with?(hint, ".") and
      not String.contains?(hint, ",") and
      not String.starts_with?(folded, @banned_hint_openings)
  end

  defp valid_hint_shape?(_hint), do: false

  defp leaks_answer?(name, hint) do
    answer_words = words(name)
    hint_words = words(hint)

    contains_sequence?(hint_words, answer_words) or
      answer_words
      |> Enum.filter(&(String.length(&1) >= 4))
      |> Enum.any?(fn answer_word ->
        Enum.any?(hint_words, &String.starts_with?(&1, answer_word))
      end)
  end

  defp contains_sequence?(_haystack, []), do: false

  defp contains_sequence?(haystack, needle) do
    haystack
    |> Enum.chunk_every(length(needle), 1, :discard)
    |> Enum.any?(&(&1 == needle))
  end

  defp words(text) do
    text
    |> WordText.normalize_text()
    |> String.split(~r/[\s\-]+/u, trim: true)
  end
end
