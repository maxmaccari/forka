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

  # Irregular singular/plural pairs for answers in words-en.csv (including words
  # inside multi-word and hyphenated answers), matched in both directions.
  @en_irregular_plurals %{
    "mouse" => ["mice"],
    "man" => ["men"],
    "octopus" => ["octopi"],
    "hippopotamus" => ["hippopotami"],
    "medium" => ["media"],
    "aquarium" => ["aquaria"],
    "planetarium" => ["planetaria"],
    "stadium" => ["stadia"]
  }
  @en_irregular_singulars for {singular, plurals} <- @en_irregular_plurals,
                              plural <- plurals,
                              into: %{},
                              do: {plural, [singular]}
  # Uncountable nouns ending in "s" that are not regular plurals.
  @en_uncountables ~w(news gymnastics tennis)
  # Countable singular nouns ending in "s" whose trailing "s" is not a plural suffix.
  @en_singular_s_words ~w(hippopotamus octopus rhinoceros mantis)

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
          for %{name: name, hint: hint} <- rows,
              leaks_answer?(name, hint, @catalog.language),
              do: {name, hint}

        assert leaking == []
      end
    end
  end

  describe "clue rule checks" do
    test "F-04: punctuation preserves word boundaries for short-answer leaks" do
      assert leaks_answer?("cat", "A cat/cat on your lap", "en")
      assert leaks_answer?("cat", "A cat's tail", "en")
      assert leaks_answer?("gato", "Um gato/gato no sofa", "pt")
      refute leaks_answer?("cat", "Purrs on your lap", "en")
    end

    test "F-05: English singular and plural forms leak in both directions" do
      assert leaks_answer?("drums", "Hit a drum with sticks to keep the beat", "en")
      assert leaks_answer?("cars", "A fast car on the track", "en")
      assert leaks_answer?("cat", "Plays with cats all day", "en")
      assert leaks_answer?("mashed potatoes", "Soft boiled potato", "en")
      assert leaks_answer?("french fries", "Golden crispy fry", "en")
      assert leaks_answer?("sunglasses", "Dark sunglass lens", "en")
      assert leaks_answer?("butterfly", "Colorful butterflies", "en")
      refute leaks_answer?("cars", "A cartoon race", "en")
      refute leaks_answer?("drums", "Hit them with sticks to keep the beat", "en")
    end

    test "F-05: English irregular plural pairs leak in both directions" do
      assert leaks_answer?("mouse", "Moves the pointer and shares its name with mice", "en")
      assert leaks_answer?("mice", "Moves the pointer like a mouse", "en")
      assert leaks_answer?("spider-man", "Heroes like Spider-Men swing through NYC", "en")
      assert leaks_answer?("spider-men", "A hero like Spider-Man swings through NYC", "en")
      refute leaks_answer?("spider-man", "Two men in suits", "en")
      assert leaks_answer?("octopus", "Eight arms like three octopi", "en")
      assert leaks_answer?("octopi", "An octopus in the tank", "en")
      assert leaks_answer?("octopus", "Many octopuses in the ocean", "en")
      assert leaks_answer?("hippopotamus", "A pod of hippopotami", "en")
      assert leaks_answer?("hippopotami", "One big hippopotamus", "en")
      assert leaks_answer?("hippopotamus", "Two hippopotamuses in the river", "en")
      assert leaks_answer?("social media", "A popular online medium", "en")
      assert leaks_answer?("medium", "Post on media online", "en")
      assert leaks_answer?("aquarium", "Glass tanks in big aquaria", "en")
      assert leaks_answer?("aquaria", "Visit the aquarium downtown", "en")
      assert leaks_answer?("planetarium", "Star domes in planetaria", "en")
      assert leaks_answer?("planetaria", "Visit the planetarium downtown", "en")
      assert leaks_answer?("stadium", "Huge crowds in stadia", "en")
      assert leaks_answer?("stadia", "Meet at the stadium", "en")
      assert leaks_answer?("rhinoceros", "Two rhinoceroses grazing", "en")
      assert leaks_answer?("praying mantis", "Two mantises on a branch", "en")
    end

    test "F-07: uncountable and singular English words ending in s are not treated as regular plurals" do
      refute leaks_answer?("news", "New stories you hear every morning", "en")
      assert leaks_answer?("news", "Evening news on TV", "en")
      assert leaks_answer?("news", "Read the daily newspaper", "en")
      refute leaks_answer?("gymnastics", "A gymnastic floor routine", "en")
      assert leaks_answer?("gymnastics", "Olympic gymnastics event", "en")
      refute leaks_answer?("tennis", "A tenni racket", "en")
      assert leaks_answer?("tennis", "A tennis match on clay", "en")
      refute leaks_answer?("octopus", "A cute octopu toy", "en")
      refute leaks_answer?("hippopotamus", "A hippopotamu in the river", "en")
      refute leaks_answer?("rhinoceros", "A rhinocero horn", "en")
      refute leaks_answer?("praying mantis", "A bowl of manti dumplings", "en")
    end

    test "F-06: standalone banned openings are rejected without blocking longer words" do
      en_banned = banned_openings("en")
      pt_banned = banned_openings("pt")

      refute valid_hint_shape?("Which?", en_banned, :ascii)
      refute valid_hint_shape?("That?", en_banned, :ascii)
      refute valid_hint_shape?("Which/what", en_banned, :ascii)
      refute valid_hint_shape?("Study?", en_banned, :ascii)
      refute valid_hint_shape?("A thing", en_banned, :ascii)
      assert valid_hint_shape?("Whichever you pick", en_banned, :ascii)
      assert valid_hint_shape?("Thatch roof on a cottage", en_banned, :ascii)

      refute valid_hint_shape?("Que?", pt_banned, :unicode)
      refute valid_hint_shape?("Que legal", pt_banned, :unicode)
      assert valid_hint_shape?("Queijo branco na mesa", pt_banned, :unicode)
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

  defp banned_openings(language) do
    @catalogs |> Enum.find(&(&1.language == language)) |> Map.fetch!(:banned_hint_openings)
  end

  defp valid_hint_shape?(hint, banned_openings, charset) when is_binary(hint) do
    folded = WordText.normalize_text(hint)
    first_word = hint |> words() |> List.first()

    hint == String.trim(hint) and String.length(hint) in 1..60 and
      String.match?(hint, ~r/\A\p{Lu}/u) and not String.ends_with?(hint, ".") and
      not String.contains?(hint, ",") and
      not Enum.any?(banned_openings, &banned_opening?(folded, first_word, &1)) and
      hint_charset?(hint, charset)
  end

  defp valid_hint_shape?(_hint, _banned_openings, _charset), do: false

  defp banned_opening?(folded, first_word, opening) do
    if String.ends_with?(opening, " ") do
      first_word == String.trim_trailing(opening)
    else
      String.starts_with?(folded, opening)
    end
  end

  defp hint_charset?(_hint, :unicode), do: true
  defp hint_charset?(hint, :ascii), do: String.match?(hint, ~r/\A[\x20-\x7E]*\z/)

  defp leaks_answer?(name, hint, language) do
    answer_words = words(name)
    hint_words = words(hint)

    contains_sequence?(hint_words, answer_words, language) or
      answer_words
      |> Enum.filter(&(String.length(&1) >= 4))
      |> Enum.any?(fn answer_word ->
        Enum.any?(hint_words, &word_leaks?(&1, answer_word, language))
      end)
  end

  defp contains_sequence?(_haystack, [], _language), do: false

  defp contains_sequence?(haystack, needle, language) do
    haystack
    |> Enum.chunk_every(length(needle), 1, :discard)
    |> Enum.any?(fn chunk ->
      chunk
      |> Enum.zip(needle)
      |> Enum.all?(fn {hint_word, answer_word} ->
        number_variant?(hint_word, answer_word, language)
      end)
    end)
  end

  defp word_leaks?(hint_word, answer_word, language) do
    String.starts_with?(hint_word, answer_word) or
      number_variant?(hint_word, answer_word, language) or
      Enum.any?(number_forms(answer_word, language), fn form ->
        String.length(form) >= 4 and String.starts_with?(hint_word, form)
      end)
  end

  defp number_variant?(a, b, language) do
    a == b or b in number_forms(a, language) or a in number_forms(b, language)
  end

  defp number_forms(word, "en") do
    singulars = en_singulars(word)
    plurals = en_plurals(word)
    Enum.uniq([word | singulars ++ plurals])
  end

  defp number_forms(word, _language), do: [word]

  defp en_singulars(word) do
    irregular = Map.get(@en_irregular_singulars, word, [])

    regular =
      if byte_size(word) < 4 or word in @en_uncountables or word in @en_singular_s_words do
        []
      else
        en_regular_singulars(word)
      end

    irregular ++ regular
  end

  defp en_regular_singulars(word) do
    cond do
      String.ends_with?(word, "ies") ->
        [String.replace_suffix(word, "ies", "y")]

      String.ends_with?(word, "oes") ->
        [String.replace_suffix(word, "es", ""), String.replace_suffix(word, "s", "")]

      String.ends_with?(word, "ses") ->
        [String.replace_suffix(word, "s", ""), String.replace_suffix(word, "es", "")]

      Regex.match?(~r/(?:x|z|ch|sh)es$/, word) ->
        [String.replace_suffix(word, "es", "")]

      String.ends_with?(word, "s") and not String.ends_with?(word, "ss") ->
        [String.replace_suffix(word, "s", "")]

      true ->
        []
    end
  end

  defp en_plurals(word) do
    irregular = Map.get(@en_irregular_plurals, word, [])

    regular =
      if byte_size(word) < 3 or word in @en_uncountables do
        []
      else
        word
        |> en_regular_plurals()
        |> Enum.reject(&(&1 in @en_uncountables or &1 in @en_singular_s_words))
      end

    irregular ++ regular
  end

  defp en_regular_plurals(word) do
    cond do
      Regex.match?(~r/[^aeiou]y$/, word) -> [String.replace_suffix(word, "y", "ies")]
      Regex.match?(~r/(?:s|x|z|ch|sh|o)$/, word) -> [word <> "es"]
      true -> [word <> "s"]
    end
  end

  defp words(text) do
    text
    |> String.replace(~r/[^\p{L}\p{M}]+/u, " ")
    |> WordText.normalize_text()
    |> String.split(~r/\s+/u, trim: true)
  end
end
