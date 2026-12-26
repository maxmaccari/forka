defmodule Forka.WordTextTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Forka.WordText

  describe "normalize_text/1 and playable_text?/1" do
    test "folds case, accents, cedilla, extra whitespace, hyphens, and punctuation" do
      assert WordText.normalize_text("Café") == "cafe"
      assert WordText.normalize_text("cafe") == "cafe"
      assert WordText.normalize_text("CAFÉ") == "cafe"
      assert WordText.normalize_text("Coração") == "coracao"
      assert WordText.normalize_text("coracao") == "coracao"
      assert WordText.normalize_text("  São   Paulo  ") == "sao paulo"
      assert WordText.normalize_text("beija--flor") == "beija-flor"
      assert WordText.normalize_text("he0123@#$llo") == "hello"
      assert WordText.normalize_text(nil) == ""
    end

    test "supported_letters/0 returns uppercase A-Z input letters" do
      assert WordText.supported_letters() == Enum.map(?A..?Z, &<<&1>>)
    end

    test "treats empty, whitespace, digits, punctuation, hyphen-only, and unsupported-letter text as unplayable" do
      for unplayable <- [
            nil,
            "",
            "   ",
            "12345",
            "!!!",
            "---",
            " - - ",
            "123-456",
            "straße",
            "ß",
            "aß",
            "øl",
            "łódź",
            "œuf",
            "αβγ",
            "привет"
          ] do
        refute WordText.playable_text?(unplayable),
               "expected #{inspect(unplayable)} to be unplayable"
      end

      for playable <- ["a", "é", "café", "beija-flor", "São Paulo", "a1"] do
        assert WordText.playable_text?(playable), "expected #{inspect(playable)} to be playable"
      end
    end

    property "normalize_text/1 is idempotent and playable_text?/1 requires every normalized letter to be supported" do
      supported = MapSet.new(WordText.supported_letters(), &String.downcase/1)

      check all(text <- StreamData.string(:utf8, max_length: 30)) do
        normalized = WordText.normalize_text(text)
        assert WordText.normalize_text(normalized) == normalized
        assert normalized == String.downcase(normalized)

        letters =
          normalized
          |> String.replace(~r/[\s\-]+/u, "")
          |> String.graphemes()

        expected_playable? = letters != [] and Enum.all?(letters, &MapSet.member?(supported, &1))
        assert WordText.playable_text?(text) == expected_playable?
      end
    end
  end

  describe "check_text/1" do
    test "returns the cleaned text of a word that follows the rules" do
      assert WordText.check_text(" Mico-Leão Dourado ") == {:ok, "mico-leão dourado"}
      assert WordText.check_text("CAFE\u0301") == {:ok, "café"}
    end

    test "names the rule a word breaks" do
      for {rule, texts} <- [
            blank: [nil, "", "  "],
            characters: ["r2d2", "d'água", "a!b", "straße", "øl", "привет", "a–b", "a\tb", "a\n"],
            separators: ["a--b", "a  b", "a- b", "-a", "a-", "---"]
          ],
          text <- texts do
        assert {text, WordText.check_text(text)} == {text, {:error, rule}}
      end
    end

    property "every accepted word is guessable letters with single separators between them" do
      check all(text <- StreamData.string([?a..?e, ?á, ?ß, ?1, ?\s, ?-, 0x301], max_length: 8)) do
        with {:ok, clean} <- WordText.check_text(text) do
          parts = String.split(clean, [" ", "-"])
          refute "" in parts

          for part <- parts, letter <- String.graphemes(part) do
            assert {:ok, _letter} = WordText.normalize_letter(letter)
          end
        end
      end
    end
  end

  describe "normalize_letter/1" do
    test "folds case, accents, and cedilla into a single lowercase ASCII letter" do
      assert WordText.normalize_letter("a") == {:ok, "a"}
      assert WordText.normalize_letter("A") == {:ok, "a"}
      assert WordText.normalize_letter("z") == {:ok, "z"}
      assert WordText.normalize_letter("Z") == {:ok, "z"}
      assert WordText.normalize_letter("ã") == {:ok, "a"}
      assert WordText.normalize_letter("Ã") == {:ok, "a"}
      assert WordText.normalize_letter("a\u0303") == {:ok, "a"}
      assert WordText.normalize_letter("ç") == {:ok, "c"}
      assert WordText.normalize_letter("Ç") == {:ok, "c"}
      assert WordText.normalize_letter("é") == {:ok, "e"}
      assert WordText.normalize_letter("ô") == {:ok, "o"}
    end

    test "rejects empty, separators, digits, punctuation, multi-char, oversized, and unsupported inputs" do
      for invalid <- [
            nil,
            123,
            "",
            " ",
            "-",
            "1",
            "!",
            "ab",
            " a",
            "a ",
            "ß",
            "ø",
            "α",
            "😀",
            "\u0303",
            "a" <> String.duplicate("\u0301", 30),
            String.duplicate("a", 1_000)
          ] do
        assert WordText.normalize_letter(invalid) == :error,
               "expected #{inspect(invalid)} to be rejected"
      end
    end

    property "every accepted result is a single supported lowercase ASCII letter" do
      supported = MapSet.new(WordText.supported_letters(), &String.downcase/1)

      check all(input <- StreamData.string(:utf8, max_length: 10)) do
        case WordText.normalize_letter(input) do
          {:ok, letter} ->
            assert MapSet.member?(supported, letter)
            assert byte_size(letter) == 1
            assert WordText.normalize_letter(letter) == {:ok, letter}

          :error ->
            :ok
        end
      end
    end
  end
end
