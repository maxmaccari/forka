defmodule Forka.Words.CatalogTest do
  @moduledoc """
  Checks the curated seed catalogs against the mechanical parts of the clue rule in
  `docs/word-clues.md`: `priv/repo/seeds/words-pt.csv` (MAX-11) and
  `priv/repo/seeds/words-en.csv` (MAX-14). No database.
  """
  use ExUnit.Case, async: true

  alias Forka.WordText

  @seeds_dir Path.expand("../../../priv/repo/seeds", __DIR__)
  @header ["category", "language", "name", "hint"]
  @bands [:short, :medium, :long]
  @catalogs [
    %{
      language: "pt",
      file: "words-pt.csv",
      charset: :unicode,
      categories: [
        "Animais",
        "Comidas",
        "Esportes",
        "Filmes e Séries",
        "Lugares",
        "Música",
        "Objetos",
        "Tecnologia"
      ],
      banned_hint_openings: ["estudo", "que ", "aquele", "aquela"]
    },
    %{
      language: "en",
      file: "words-en.csv",
      charset: :ascii,
      categories: [
        "Animals",
        "Films and Series",
        "Food",
        "Music",
        "Objects",
        "Places",
        "Sports",
        "Technology"
      ],
      banned_hint_openings: ["study", "that ", "which ", "a thing", "something"]
    }
  ]

  setup_all do
    %{catalogs: Map.new(@catalogs, &{&1.language, load_catalog(&1.file)})}
  end

  for catalog <- @catalogs do
    @catalog catalog

    describe "#{catalog.language} catalog" do
      test "C-1: the catalog has the four-column header, only its own language and exactly its eight curated categories",
           %{catalogs: catalogs} do
        %{header: header, raw_rows: raw_rows, rows: rows} =
          Map.fetch!(catalogs, @catalog.language)

        assert header == @header
        assert Enum.reject(raw_rows, &(length(&1) == 4)) == []
        assert rows |> Enum.map(& &1.language) |> Enum.uniq() == [@catalog.language]

        assert rows |> Enum.map(& &1.category) |> Enum.uniq() |> Enum.sort() ==
                 Enum.sort(@catalog.categories)
      end

      test "C-2: every curated category has at least 24 answers", %{catalogs: catalogs} do
        %{rows: rows} = Map.fetch!(catalogs, @catalog.language)
        counts = Enum.frequencies_by(rows, & &1.category)

        thin =
          for category <- @catalog.categories, Map.get(counts, category, 0) < 24, do: category

        assert thin == []
      end

      test "C-3: every answer is lowercase, playable and made only of letters, single spaces and single hyphens",
           %{catalogs: catalogs} do
        %{rows: rows} = Map.fetch!(catalogs, @catalog.language)
        invalid = for %{name: name} <- rows, not valid_name?(name, @catalog.charset), do: name

        assert invalid == []
      end

      test "C-4: no answer repeats in the file, even after accents and case are folded",
           %{catalogs: catalogs} do
        %{rows: rows} = Map.fetch!(catalogs, @catalog.language)

        repeated =
          rows
          |> Enum.frequencies_by(&WordText.normalize_text(&1.name))
          |> Enum.filter(fn {_name, count} -> count > 1 end)
          |> Enum.map(fn {name, _count} -> name end)
          |> Enum.sort()

        assert repeated == []
      end

      test "C-5: every category has at least 6 short, 6 medium and 6 long answers",
           %{catalogs: catalogs} do
        %{rows: rows} = Map.fetch!(catalogs, @catalog.language)

        thin =
          for category <- @catalog.categories,
              band <- @bands,
              Enum.count(rows, &(&1.category == category and band(&1.name) == band)) < 6,
              do: {category, band}

        assert thin == []
      end

      test "C-6: every hint is one unique comma-free phrase of at most 60 characters with an allowed opening",
           %{catalogs: catalogs} do
        %{rows: rows} = Map.fetch!(catalogs, @catalog.language)

        invalid =
          for %{name: name, hint: hint} <- rows,
              not valid_hint_shape?(hint, @catalog.banned_hint_openings, @catalog.charset),
              do: {name, hint}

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
           %{catalogs: catalogs} do
        %{rows: rows} = Map.fetch!(catalogs, @catalog.language)

        leaking =
          for %{name: name, hint: hint} <- rows, leaks_answer?(name, hint), do: {name, hint}

        assert leaking == []
      end
    end
  end

  defp load_catalog(file) do
    [header | raw_rows] =
      @seeds_dir
      |> Path.join(file)
      |> File.stream!()
      |> CSV.decode!()
      |> Enum.to_list()

    %{header: header, raw_rows: raw_rows, rows: Enum.map(raw_rows, &to_row(header, &1))}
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

  defp valid_name?(name, charset) do
    name == String.downcase(name) and WordText.playable_text?(name) and
      String.match?(name, name_pattern(charset))
  end

  defp name_pattern(:unicode), do: ~r/\A\p{L}+(?:[ \-]\p{L}+)*\z/u
  defp name_pattern(:ascii), do: ~r/\A[a-z]+(?:[ \-][a-z]+)*\z/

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

  defp valid_hint_shape?(hint, banned_openings, charset) when is_binary(hint) do
    folded = WordText.normalize_text(hint)

    hint == String.trim(hint) and String.length(hint) in 1..60 and
      String.match?(hint, ~r/\A\p{Lu}/u) and not String.ends_with?(hint, ".") and
      not String.contains?(hint, ",") and
      not String.starts_with?(folded, banned_openings) and
      hint_charset?(hint, charset)
  end

  defp valid_hint_shape?(_hint, _banned_openings, _charset), do: false

  defp hint_charset?(_hint, :unicode), do: true
  defp hint_charset?(hint, :ascii), do: String.match?(hint, ~r/\A[\x20-\x7E]*\z/)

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
