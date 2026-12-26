defmodule Forka.WordsTest do
  use Forka.DataCase

  alias Forka.Words
  alias Forka.Words.Word
  alias Forka.WordText

  describe "categories" do
    test "list_categories/0 returns all categories" do
      category = insert(:category)
      assert Words.list_categories() == [category]
    end

    test "list_categories/1 returns all categories by language" do
      pt_category = insert(:category, language: "pt")
      en_category = insert(:category, language: "en")

      assert Words.list_categories(language: "pt") == [pt_category]
      assert Words.list_categories(language: "en") == [en_category]
      assert Words.list_categories(language: "EN") == [en_category]
    end

    test "list_categories_by_ids/1 returns matching categories sorted by name and handles empty list" do
      music = insert(:category, name: "Música", language: "pt")
      games = insert(:category, name: "Jogos", language: "pt")
      _other = insert(:category, name: "Cinema", language: "pt")

      assert Words.list_categories_by_ids([]) == []

      result = Words.list_categories_by_ids([music.id, games.id, music.id])
      assert Enum.map(result, & &1.id) == [games.id, music.id]
      assert Enum.map(result, & &1.name) == ["Jogos", "Música"]
    end

    test "list_categories/1 orders results alphabetically by name" do
      z = insert(:category, name: "Zoologia", language: "pt")
      a = insert(:category, name: "Animais", language: "pt")
      m = insert(:category, name: "Música", language: "pt")
      _en = insert(:category, name: "Animals", language: "en")

      result = Words.list_categories(language: "pt")
      assert Enum.map(result, & &1.id) == [a.id, m.id, z.id]
    end

    test "list_category_ids_for_language/2 returns only existing IDs belonging to that language" do
      pt_a = insert(:category, name: "Animais", language: "pt")
      pt_b = insert(:category, name: "Filmes", language: "pt")
      en_a = insert(:category, name: "Animals", language: "en")
      stale_id = Ecto.UUID.generate()

      assert Words.list_category_ids_for_language("pt", []) == []

      assert MapSet.new(
               Words.list_category_ids_for_language("pt", [pt_a.id, pt_b.id, en_a.id, stale_id])
             ) == MapSet.new([pt_a.id, pt_b.id])

      assert Words.list_category_ids_for_language("en", [pt_a.id, en_a.id]) == [en_a.id]
    end
  end

  describe "import_words/1" do
    test "imports words from a list of maps with string keys" do
      words_data = [
        %{
          "category" => "Animal",
          "name" => "horse",
          "hint" => "Used as transportation"
        },
        %{
          "category" => "Animal",
          "name" => "thrush",
          "hint" => "Sings beautifully"
        },
        %{
          "category" => "Vehicle",
          "name" => "airplane",
          "hint" => "Flies"
        }
      ]

      assert {:ok, %{inserted: imported_words}} = Words.import_words(words_data)
      assert length(imported_words) == 3

      # Check that categories were created
      categories = Words.list_categories()
      assert Enum.any?(categories, &(&1.name == "Animal"))
      assert Enum.any?(categories, &(&1.name == "Vehicle"))

      # Check that words were created with correct attributes
      animal_category = Enum.find(categories, &(&1.name == "Animal"))
      vehicle_category = Enum.find(categories, &(&1.name == "Vehicle"))

      assert Repo.exists?(
               from w in Word, where: w.text == "horse" and w.category_id == ^animal_category.id
             )

      assert Repo.exists?(
               from w in Word, where: w.text == "thrush" and w.category_id == ^animal_category.id
             )

      assert Repo.exists?(
               from w in Word,
                 where: w.text == "airplane" and w.category_id == ^vehicle_category.id
             )
    end

    test "imports words from a list of maps with atom keys" do
      words_data = [
        %{
          category: "Fruit",
          name: "banana",
          hint: "Yellow"
        },
        %{
          category: "Fruit",
          name: "apple",
          hint: "Red"
        }
      ]

      assert {:ok, %{inserted: imported_words}} = Words.import_words(words_data)
      assert length(imported_words) == 2

      # Check that category was created
      categories = Words.list_categories()
      assert Enum.any?(categories, &(&1.name == "Fruit"))

      # Check that words were created with correct attributes
      fruit_category = Enum.find(categories, &(&1.name == "Fruit"))

      assert Repo.exists?(
               from w in Word, where: w.text == "banana" and w.category_id == ^fruit_category.id
             )

      assert Repo.exists?(
               from w in Word, where: w.text == "apple" and w.category_id == ^fruit_category.id
             )
    end

    test "skips words that already exist in a category" do
      # Create a category and word first
      category = insert(:category, name: "Color")
      insert(:word, text: "blue", category: category)

      words_data = [
        %{
          "category" => "Color",
          "name" => "blue",
          "hint" => "Color of the sky"
        },
        %{
          "category" => "Color",
          "name" => "green",
          "hint" => "Color of plants"
        }
      ]

      assert {:ok, %{inserted: imported_words}} = Words.import_words(words_data)
      assert length(imported_words) == 1

      # Only the new word should be added
      assert Enum.any?(imported_words, &(&1.text == "green"))
      refute Enum.any?(imported_words, &(&1.text == "blue"))
    end

    test "handles case insensitivity correctly" do
      # Create a category and word first
      category = insert(:category, name: "Color")
      insert(:word, text: "blue", category: category)

      words_data = [
        %{
          "category" => "Color",
          # Different case
          "name" => "BLUE",
          "hint" => "Color of the sky"
        },
        %{
          # Different case for category
          "category" => "color",
          "name" => "green",
          "hint" => "Color of plants"
        }
      ]

      assert {:ok, %{inserted: imported_words}} = Words.import_words(words_data)
      assert length(imported_words) == 1

      # Only the new word should be added
      assert Enum.any?(imported_words, &(&1.text == "green"))
      refute Enum.any?(imported_words, &(&1.text == "blue"))
    end
  end

  describe "import_words/1 edge cases" do
    test "returns an empty list when there is nothing to import" do
      assert {:ok, %{inserted: [], left_out: []}} = Words.import_words([])
    end

    test "AC-05: loads each word into the category of its own language" do
      Words.import_words([
        %{"category" => "Comida", "name" => "Pão", "language" => "pt"},
        %{"category" => "comida", "name" => "Arroz", "language" => "en"},
        %{"category" => "COMIDA", "name" => "Feijão", "language" => "pt"}
      ])

      assert stored_words() == [
               {"arroz", "comida", "en"},
               {"feijão", "Comida", "pt"},
               {"pão", "Comida", "pt"}
             ]
    end

    test "AC-02: leaves out words that break a rule or repeat, and says why" do
      drinks = insert(:category, name: "Bebidas", language: "pt")
      insert(:word, text: "café", category: drinks)

      rows =
        for {category, name} <- [
              {"Bebidas", "Café"},
              {"Comida", "CAFE"},
              {"Comida", "r2d2"},
              {"Comida", "a--b"},
              {"Comida", nil},
              {"Comida", "Pão"},
              {"Bebidas", "pao"}
            ],
            do: %{category: category, name: name, language: "pt"}

      assert {:ok, %{inserted: [%{text: "pão"}], left_out: left_out}} = Words.import_words(rows)

      assert left_out == [
               %{name: "CAFE", category: "Comida", language: "pt", reason: :duplicate},
               %{name: "r2d2", category: "Comida", language: "pt", reason: :characters},
               %{name: "a--b", category: "Comida", language: "pt", reason: :separators},
               %{name: nil, category: "Comida", language: "pt", reason: :blank},
               %{name: "pao", category: "Bebidas", language: "pt", reason: :duplicate}
             ]
    end

    test "defaults the category language to English and keeps the hint" do
      assert {:ok, %{inserted: [word]}} =
               Words.import_words([%{category: "Tools", name: "Hammer", hint: "Hits nails"}])

      assert word.text == "hammer"
      assert word.hint == "Hits nails"
      assert word.category.language == "en"
    end

    test "adds new words to the existing category of the same name and language" do
      existing = insert(:category, name: "Color", language: "pt")

      assert {:ok, %{inserted: [word]}} =
               Words.import_words([%{"category" => "Color", "name" => "red", "language" => "pt"}])

      assert word.category_id == existing.id
      assert [%{id: id, language: "pt"}] = Words.list_categories()
      assert id == existing.id
    end
  end

  describe "replace_words/1" do
    setup do
      music = insert(:category, name: "Música", language: "pt")
      insert(:word, text: "violão", hint: "Dica antiga", category: music)
      insert(:word, text: "átomo", category: insert(:category, name: "Física", language: "pt"))

      rows = [
        %{"category" => "Música", "language" => "pt", "name" => "violão", "hint" => "Dica nova"},
        %{"category" => "Animais", "language" => "pt", "name" => "gato", "hint" => "Mia"},
        %{"category" => "Animals", "language" => "en", "name" => "cat", "hint" => "Meows"}
      ]

      %{music: music, rows: rows}
    end

    test "AC-02, AC-03: leaves exactly the given words and categories", %{
      music: music,
      rows: rows
    } do
      assert Words.replace_words(rows) == {:ok, :replaced}

      assert stored_catalog() == [
               {"en", "Animals", "cat", "Meows"},
               {"pt", "Animais", "gato", "Mia"},
               {"pt", "Música", "violão", "Dica nova"}
             ]

      names = Enum.map(Words.list_categories(), & &1.name)
      assert Enum.sort(names) == ["Animais", "Animals", "Música"]
      assert [%{name: "Música"}] = Words.list_categories_by_ids([music.id])
    end

    test "D-1: the same words again change nothing", %{rows: rows} do
      assert Words.replace_words(rows) == {:ok, :replaced}
      words = Enum.sort(Repo.all(Word))

      assert Words.replace_words(rows) == {:ok, :unchanged}
      assert Enum.sort(Repo.all(Word)) == words
    end

    test "D-2: a list with a bad or repeated word, or none, changes nothing", %{rows: rows} do
      before = stored_catalog()

      bad = [
        %{"category" => "Música", "language" => "pt", "name" => "impressão 3D"},
        %{"category" => "Bichos", "language" => "pt", "name" => "Gato"}
      ]

      assert {:error, left_out} = Words.replace_words(rows ++ bad)

      assert Enum.map(left_out, &{&1.name, &1.reason}) ==
               [{"impressão 3D", :characters}, {"Gato", :duplicate}]

      assert Words.replace_words([]) == {:error, []}
      assert stored_catalog() == before
    end

    test "F-01: rows with missing or invalid category fields change nothing", %{rows: rows} do
      before = stored_catalog()

      invalid_rows = [
        %{"category" => nil, "language" => "pt", "name" => "pato"},
        %{"category" => "  ", "language" => "pt", "name" => "lobo"},
        %{"category" => "A", "language" => "pt", "name" => "urso"},
        %{"category" => "Animais", "name" => "sapo"},
        %{"category" => "Animais", "language" => "", "name" => "zebra"},
        %{"category" => "Animais", "language" => "PT", "name" => "leão"},
        %{"category" => "Animais", "language" => "portuguese", "name" => "tigre"}
      ]

      for bad <- invalid_rows do
        assert {:error, [%{reason: :invalid_category}]} = Words.replace_words([bad | rows])
        assert stored_catalog() == before
      end
    end

    test "F-02: two spellings of one category in a language change nothing", %{rows: rows} do
      before = stored_catalog()

      mixed_case = [
        %{"category" => "animais", "language" => "pt", "name" => "cachorro", "hint" => "Late"}
      ]

      assert {:error, [%{name: "cachorro", category: "animais", language: "pt", reason: reason}]} =
               Words.replace_words(rows ++ mixed_case)

      assert reason == :category_casing
      assert stored_catalog() == before

      # The same category word with different casing across languages is still allowed.
      cross_language = [
        %{"category" => "Comida", "language" => "pt", "name" => "pão", "hint" => "Assado"},
        %{"category" => "comida", "language" => "en", "name" => "bread", "hint" => "Baked"}
      ]

      assert Words.replace_words(cross_language) == {:ok, :replaced}
    end

    test "D-2: a failure halfway keeps the old catalog", %{rows: rows} do
      before = stored_catalog()
      # The hint column holds 255 characters, so the insert fails after the delete.
      too_long = %{
        "category" => "Animais",
        "language" => "pt",
        "name" => "pato",
        "hint" => String.duplicate("a", 256)
      }

      assert_raise Postgrex.Error, fn -> Words.replace_words([too_long | rows]) end
      assert stored_catalog() == before
    end
  end

  describe "change_word/3" do
    setup do
      food = insert(:category, name: "Comida", language: "pt")
      %{food: food, bread: insert(:word, text: "pão", category: food)}
    end

    test "AC-01: names the rule a word breaks, and cleans a good one", %{food: food} do
      for {text, message} <- [
            {"r2d2", "can only have the letters A to Z, accents, spaces and hyphens"},
            {"a--b", "can only have single spaces or hyphens, between letters"},
            {"", "can't be blank"}
          ] do
        changeset = Words.change_word(%Word{}, %{text: text, category_id: food.id})
        assert errors_on(changeset) == %{text: [message]}
      end

      changeset = Words.change_word(%Word{}, %{text: " Maçã ", category_id: food.id})
      assert {changeset.valid?, changeset.changes.text} == {true, "maçã"}
    end

    test "AC-01: refuses a word its language already has", %{food: food, bread: bread} do
      drinks = insert(:category, name: "Bebidas", language: "pt")
      english = insert(:category, name: "Food", language: "en")
      pao = insert(:word, text: "pao", category: english)
      taken = %{text: ["is already a word in this language"]}

      assert errors_on(Words.change_word(%Word{}, %{text: "PAO", category_id: drinks.id})) ==
               taken

      assert errors_on(Words.change_word(pao, %{category_id: food.id})) == taken
      assert Words.change_word(%Word{}, %{text: "suco", category_id: english.id}).valid?
      assert Words.change_word(bread, %{text: "pao", category_id: drinks.id}).valid?
    end
  end

  describe "change_category/3" do
    setup do
      insert(:word, text: "suco", category: insert(:category, name: "Bebidas", language: "pt"))
      insert(:word, text: "pao", category: insert(:category, name: "Food", language: "en"))
      food = insert(:category, name: "Comida", language: "pt")
      bread = insert(:word, text: "pão", category: food)
      old = insert(:word, text: "r2d2", category: food)
      rows = %{"0" => %{"id" => bread.id, "text" => "pão"}, "1" => %{"id" => old.id}}
      %{food: Repo.preload(food, :words), rows: rows}
    end

    test "AC-01: checks the rows that are new or edited", %{food: food, rows: rows} do
      new = %{"2" => %{"text" => "SUCO"}, "3" => %{"text" => "Pao"}, "4" => %{"text" => "a!"}}
      taken = %{text: ["is already a word in this language"]}
      broken = %{text: ["can only have the letters A to Z, accents, spaces and hyphens"]}

      changeset = Words.change_category(food, %{"words" => Map.merge(rows, new)})
      assert errors_on(changeset) == %{words: [%{}, %{}, taken, taken, broken]}
      assert Words.change_category(food, %{"name" => "Pratos", "words" => rows}).valid?
    end

    test "AC-01: names the words the new language already has", %{food: food, rows: rows} do
      changeset = Words.change_category(food, %{"language" => "en", "words" => rows})
      assert errors_on(changeset) == %{language: ["already has these words: pão"]}
    end
  end

  describe "count_distinct_playable_words/1 and sample_distinct_playable_words/2" do
    test "counts only distinct playable words by language and categories" do
      pt_food = insert(:category, name: "Comida", language: "pt")
      pt_drinks = insert(:category, name: "Bebidas", language: "pt")
      en_food = insert(:category, name: "Food", language: "en")

      # Accent/case duplicates and cross-category duplicates collapse to 1 each
      insert(:word, text: "café", category: pt_food)
      insert(:word, text: "cafe", category: pt_food)
      insert(:word, text: "CAFÉ", category: pt_drinks)
      insert(:word, text: "suco", category: pt_drinks)
      insert(:word, text: "coração", category: pt_food)
      insert(:word, text: "coracao", category: pt_drinks)

      # Unplayable entries (punctuation, empty, or unsupported letters) are ignored
      Repo.insert!(%Forka.Words.Word{text: "", category_id: pt_food.id})
      Repo.insert!(%Forka.Words.Word{text: "   ", category_id: pt_food.id})
      Repo.insert!(%Forka.Words.Word{text: "12345", category_id: pt_food.id})
      Repo.insert!(%Forka.Words.Word{text: "---", category_id: pt_drinks.id})
      insert(:word, text: "straße", category: pt_food)
      insert(:word, text: "øl", category: pt_drinks)

      # Different language is excluded from pt counts
      insert(:word, text: "coffee", category: en_food)
      insert(:word, text: "tea", category: en_food)

      assert Words.count_distinct_playable_words(language: "pt") == 3
      assert Words.count_distinct_playable_words(language: " PT ", category_ids: []) == 3
      assert Words.count_distinct_playable_words(language: "pt", category_ids: [pt_food.id]) == 2

      assert Words.count_distinct_playable_words(language: "pt", category_ids: [pt_drinks.id]) ==
               3

      assert Words.count_distinct_playable_words(
               language: "pt",
               category_ids: [pt_food.id, pt_drinks.id]
             ) == 3

      assert Words.count_distinct_playable_words(language: "en") == 2
      assert Words.count_distinct_playable_words(language: "pt", category_ids: [en_food.id]) == 0
    end

    test "samples up to count distinct playable entries without duplicate starvation" do
      pt_a = insert(:category, name: "A", language: "pt")
      pt_b = insert(:category, name: "B", language: "pt")

      # Many normalized duplicates of "cafe" alongside 3 other distinct words
      insert(:word, text: "café", hint: "Quente", category: pt_a)
      insert(:word, text: "cafe", hint: "Preto", category: pt_a)
      insert(:word, text: "CAFÉ", hint: "Bebida", category: pt_b)
      insert(:word, text: "gato", hint: "Mia", category: pt_a)
      insert(:word, text: "pato", hint: "Grasna", category: pt_a)
      insert(:word, text: "lobo", hint: "Uiva", category: pt_b)
      Repo.insert!(%Forka.Words.Word{text: "   ", category_id: pt_a.id})
      Repo.insert!(%Forka.Words.Word{text: "---", category_id: pt_b.id})
      insert(:word, text: "straße", category: pt_a)
      insert(:word, text: "øl", category: pt_b)

      sampled =
        Words.sample_distinct_playable_words(4,
          language: "pt",
          category_ids: [pt_a.id, pt_b.id]
        )

      assert length(sampled) == 4
      assert Enum.all?(sampled, &WordText.playable_text?(&1.text))
      assert Enum.all?(sampled, &(&1.language == "pt"))

      normalized_keys = Enum.map(sampled, &WordText.normalize_text(&1.text))
      assert MapSet.new(normalized_keys) == MapSet.new(["cafe", "gato", "pato", "lobo"])

      assert Words.sample_distinct_playable_words(0, language: "pt") == []

      short = Words.sample_distinct_playable_words(10, language: "pt", category_ids: [pt_a.id])
      assert length(short) == 3
      assert length(Enum.uniq_by(short, &WordText.normalize_text(&1.text))) == 3
    end

    test "AC-03: never counts or draws a stored word that breaks a rule" do
      category = insert(:category, language: "pt")

      for text <- ["r2d2", "d'água", "a--b", "gato"],
          do: insert(:word, text: text, category: category)

      assert Words.count_distinct_playable_words(language: "pt") == 1
      assert [%{text: "gato"}] = Words.sample_distinct_playable_words(4, language: "pt")
    end
  end

  defp stored_words do
    Repo.all(
      from w in Word,
        join: c in assoc(w, :category),
        order_by: w.text,
        select: {w.text, c.name, c.language}
    )
  end

  defp stored_catalog do
    query =
      from w in Word,
        join: c in assoc(w, :category),
        select: {c.language, c.name, w.text, w.hint}

    Enum.sort(Repo.all(query))
  end
end
