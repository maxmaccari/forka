defmodule Forka.ReleaseTest do
  use Forka.DataCase

  alias Forka.Games
  alias Forka.Games.Repository
  alias Forka.Release
  alias Forka.Scope
  alias Forka.Words
  alias Forka.Words.Word

  describe "load_words/1" do
    test "D-1: a boot that was not asked to publish keeps the stored catalog" do
      insert(:word, text: "átomo")

      for publish <- [nil, "", "false"] do
        assert Release.load_words(publish) == :already_seeded
      end

      assert [%Word{text: "átomo"}] = Repo.all(Word)
    end

    test "AC-02, AC-03: a boot asked to publish leaves exactly the files' words" do
      insert(:word, text: "átomo", category: insert(:category, name: "Física", language: "pt"))

      assert Release.load_words("true") == :replaced

      counts =
        Repo.all(
          from w in Word,
            join: c in assoc(w, :category),
            group_by: [c.language, c.name],
            select: {c.language, count(w.id)}
        )

      assert Enum.frequencies(counts) == %{{"pt", 30} => 8, {"en", 30} => 8}
      assert length(Words.list_categories()) == 16
      assert Repo.get_by!(Word, text: "ilha").hint == "Onde um náufrago espera passar um barco"
    end

    test "D-1: publishing what the seeds loaded changes nothing" do
      assert Release.load_words(nil) == :seeded
      assert Release.load_words("true") == :unchanged
    end

    test "AC-05: six players start with one category and with all, in both languages" do
      assert Release.load_words("true") == :replaced

      for {language, name} <- [{"pt", "Animais"}, {"en", "Animals"}] do
        category = Enum.find(Words.list_categories(language: language), &(&1.name == name))

        assert drawn_words(language, [category.id]) == {12, [{language, name}]}
        assert {12, chosen} = drawn_words(language, [])
        assert Enum.all?(chosen, &match?({^language, _name}, &1))
      end
    end

    test "F-01: publishing rejects empty or wrong-language source files without changing the catalog" do
      existing = insert(:category, name: "Física", language: "pt")
      insert(:word, text: "átomo", category: existing)

      en_rows = [
        %{"category" => "Animals", "language" => "en", "name" => "cat", "hint" => "Meows"}
      ]

      pt_rows = [
        %{"category" => "Animais", "language" => "pt", "name" => "gato", "hint" => "Mia"}
      ]

      assert_raise RuntimeError, ~r/words-pt\.csv.*empty/i, fn ->
        Release.publish_sources([{"words-pt.csv", "pt", []}, {"words-en.csv", "en", en_rows}])
      end

      assert_raise RuntimeError, ~r/words-pt\.csv.*expected language "pt".*got "pr"/i, fn ->
        bad_pt = [
          %{"category" => "Animais", "language" => "pr", "name" => "cachorro", "hint" => "Late"}
        ]

        Release.publish_sources([
          {"words-pt.csv", "pt", bad_pt},
          {"words-en.csv", "en", en_rows}
        ])
      end

      assert_raise RuntimeError, ~r/words-pt\.csv.*expected language "pt".*got nil/i, fn ->
        missing_lang = [%{"category" => "Animais", "name" => "gato", "hint" => "Mia"}]

        Release.publish_sources([
          {"words-pt.csv", "pt", missing_lang},
          {"words-en.csv", "en", en_rows}
        ])
      end

      assert_raise RuntimeError, ~r/words-pt\.csv.*invalid category/i, fn ->
        bad_category = [
          %{"category" => "A", "language" => "pt", "name" => "gato", "hint" => "Mia"}
        ]

        Release.publish_sources([
          {"words-pt.csv", "pt", bad_category},
          {"words-en.csv", "en", en_rows}
        ])
      end

      assert_raise RuntimeError, ~r/words-pt\.csv.*conflicting category spelling/i, fn ->
        mixed_casing =
          pt_rows ++
            [
              %{
                "category" => "animais",
                "language" => "pt",
                "name" => "cachorro",
                "hint" => "Late"
              }
            ]

        Release.publish_sources([
          {"words-pt.csv", "pt", mixed_casing},
          {"words-en.csv", "en", en_rows}
        ])
      end

      assert [%Word{text: "átomo"}] = Repo.all(Word)
    end
  end

  # Starts a Match of six and returns how many words it drew, and from which categories.
  defp drawn_words(language, category_ids) do
    owner = insert(:player)
    word_options = %{language: language, category_ids: category_ids}

    {:ok, game} =
      Games.create_game(owner.id, %{name: "Sala", max_players: 6, word_options: word_options})

    for _ <- 1..5 do
      {:ok, :joined} = Games.join_room(Scope.for_player(insert(:player)), game.id)
    end

    assert :ok = Games.start_game(Scope.for_player(owner), game.id)
    {:ok, state} = Repository.get_game_state(game.id)
    words = for {_position, %{word: word}} <- state.game_words, do: {word.language, word.category}
    {length(words), Enum.uniq(words)}
  end
end
