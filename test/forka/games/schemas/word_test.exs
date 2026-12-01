defmodule Forka.Games.Schemas.WordTest do
  use ExUnit.Case, async: true
  alias Forka.Games.Schemas.Word

  doctest Forka.Games.Schemas.Word

  test "new/2 creates a new Word struct" do
    assert %Word{text: "hello", category: "greeting"} = Word.new("hello", "greeting")

    # Downcasing letters
    assert %Word{text: "hello", category: "greeting"} = Word.new("HELLO", "greeting")

    # Allow space
    assert %Word{text: "hello world", category: "greeting"} =
             Word.new("hello world", "greeting")

    # Allow one space
    assert %Word{text: "hello world", category: "greeting"} =
             Word.new("hello  world", "greeting")

    # Allow hyphens
    assert %Word{text: "hello-world", category: "greeting"} =
             Word.new("hello-world", "greeting")

    # Allow one hyphen
    assert %Word{text: "hello-world", category: "greeting"} =
             Word.new("hello--world", "greeting")

    # Trim
    assert %Word{text: "hello", category: "greeting"} =
             Word.new("   hello   ", "greeting")

    #  Remove numbers
    assert %Word{text: "hello", category: "greeting"} =
             Word.new("he0123456789llo", "greeting")

    #  Remove speial chracters
    assert %Word{text: "hello", category: "greeting"} =
             Word.new("he@#$%llo", "greeting")
  end

  test "contain_letter?/2 checks if word contains a letter" do
    word = Word.new("hello", "greeting")
    assert Word.contain_letter?(word, "h")
    refute Word.contain_letter?(word, "z")
  end

  test "finished?/2 returns true if all letters are guessed" do
    word = Word.new("hello", "greeting")
    guessed_letters = ["h", "e", "l", "o"]
    assert Word.finished?(word, guessed_letters)
  end

  test "finished?/2 returns true if all letters are guessed ignoring spaces" do
    word = Word.new("hello world", "greeting")
    guessed_letters = ["h", "e", "l", "o", "w", "r", "d"]
    assert Word.finished?(word, guessed_letters)
  end

  test "finished?/2 returns true if all letters are guessed ignoring hiphens" do
    word = Word.new("hello-world", "greeting")
    guessed_letters = ["h", "e", "l", "o", "w", "r", "d"]
    assert Word.finished?(word, guessed_letters)
  end

  test "check_word_letters/2 returns correct letter visibility" do
    guessed_letters = ["h", "e"]

    assert Word.check_word_letters(Word.new("hello", ""), guessed_letters) == [
             {:found, "h"},
             {:found, "e"},
             :hidden,
             :hidden,
             :hidden
           ]

    assert Word.check_word_letters(Word.new("hello world", ""), guessed_letters) == [
             {:found, "h"},
             {:found, "e"},
             :hidden,
             :hidden,
             :hidden,
             {:found, " "},
             :hidden,
             :hidden,
             :hidden,
             :hidden,
             :hidden
           ]

    assert Word.check_word_letters(Word.new("hello-world", ""), guessed_letters) == [
             {:found, "h"},
             {:found, "e"},
             :hidden,
             :hidden,
             :hidden,
             {:found, "-"},
             :hidden,
             :hidden,
             :hidden,
             :hidden,
             :hidden
           ]
  end

  test "letters_count_in_word/2 returns correct letter count" do
    word = Word.new("hello", "greeting")
    assert Word.letters_count_in_word(word, "l") == 2
    assert Word.letters_count_in_word(word, "h") == 1
    assert Word.letters_count_in_word(word, "z") == 0
  end

  test "letters_count/1 returns correct letters count ignoring spaces and hyphens" do
    assert Word.letters_count(Word.new("hello", "")) == 5
    assert Word.letters_count(Word.new("hello world", "")) == 10
    assert Word.letters_count(Word.new("hello-world", "")) == 10
  end

  test "REQ-01: playable?/1 and normalized_key/1 delegate consistently to WordText normalization" do
    assert Word.playable?(Word.new("café", "food"))
    assert Word.playable?(Word.new("beija-flor", "animals"))
    refute Word.playable?(Word.new("", "food"))
    refute Word.playable?(Word.new("   ", "food"))
    refute Word.playable?(Word.new("12345", "food"))
    refute Word.playable?(Word.new("---", "food"))
    refute Word.playable?(Word.new("straße", "food"))
    refute Word.playable?(Word.new("øl", "food"))
    refute Word.playable?(%Word{text: nil, category: "food"})
    refute Word.playable?(nil)

    assert Word.normalized_key(Word.new("Café", "food")) == "cafe"
    assert Word.normalized_key(Word.new("cafe", "other")) == "cafe"
    assert Word.normalized_key(Word.new("Coração", "pt")) == "coracao"
  end

  test "AC-03 & AC-04: preserves pt-BR accents, Ç, NFC form, and shows separators from the start" do
    # Decomposed NFD input ("corac\u0327a\u0303o") is stored as NFC and preserves accents and ç
    decomposed = "corac\u0327a\u0303o-de-lea\u0303o e\u0301 o\u0302"
    word = Word.new(decomposed, "Expressões", nil, "pt")

    assert word.text == String.normalize(word.text, :nfc)
    assert word.text == "coração-de-leão é ô"

    # Separators ("-" and " ") show from the start with zero guesses; all letters stay :hidden
    initial = Word.check_word_letters(word, [])
    assert Enum.at(initial, 7) == {:found, "-"}
    assert Enum.at(initial, 10) == {:found, "-"}
    assert Enum.at(initial, 15) == {:found, " "}
    assert Enum.at(initial, 17) == {:found, " "}
    assert Enum.count(initial, &(&1 == :hidden)) == 15

    # Guessing base letters (even uppercase) reveals accented letters and ç as written
    revealed = Word.check_word_letters(word, ["C", "A", "E", "O"])

    assert revealed == [
             {:found, "c"},
             {:found, "o"},
             :hidden,
             {:found, "a"},
             {:found, "ç"},
             {:found, "ã"},
             {:found, "o"},
             {:found, "-"},
             :hidden,
             {:found, "e"},
             {:found, "-"},
             :hidden,
             {:found, "e"},
             {:found, "ã"},
             {:found, "o"},
             {:found, " "},
             {:found, "é"},
             {:found, " "},
             {:found, "ô"}
           ]
  end
end
