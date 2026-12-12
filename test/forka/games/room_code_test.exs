defmodule Forka.Games.RoomCodeTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Forka.Games.RoomCode

  @code_format ~r/\A[0-9A-HJKMNP-TV-Z]{6}\z/

  describe "from_bytes/1 and generate/0" do
    test "maps each byte to one character of the alphabet" do
      assert RoomCode.from_bytes(<<0, 1, 10, 31, 32, 255>>) == "01AZ0Z"
      assert RoomCode.alphabet() == "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
      assert RoomCode.code_length() == 6
    end

    test "generates six characters of the alphabet" do
      for _ <- 1..50, do: assert(RoomCode.generate() =~ @code_format)
    end

    property "any six bytes give a code of the alphabet" do
      check all bytes <- binary(length: 6) do
        assert RoomCode.from_bytes(bytes) =~ @code_format
      end
    end
  end

  describe "normalize/1" do
    property "a code reads back the same in any case, with spaces or a separator" do
      check all bytes <- binary(length: 6),
                separator <- member_of(["", " ", "-", "·", ".", "  "]),
                downcase? <- boolean() do
        code = RoomCode.from_bytes(bytes)
        {head, tail} = String.split_at(code, 3)
        typed = " " <> head <> separator <> tail <> " "
        typed = if downcase?, do: String.downcase(typed), else: typed

        assert RoomCode.normalize(typed) == {:ok, code}
      end
    end

    test "reads O as zero and I or L as one" do
      assert RoomCode.normalize("oIl9ab") == {:ok, "0119AB"}
    end

    test "refuses fewer or more than six characters, and anything but a string" do
      for input <- ["", "AB12C", "AB12CD3", "- -", nil, 123] do
        assert RoomCode.normalize(input) == {:error, :invalid_code}
      end
    end

    test "reads at most 64 bytes of input" do
      assert RoomCode.normalize(String.duplicate(" ", 58) <> "AB12CD") == {:ok, "AB12CD"}
      assert RoomCode.normalize(String.duplicate(" ", 62) <> "AB12CD") == {:error, :invalid_code}
    end
  end

  describe "clean/1" do
    test "keeps what was typed so far, read the same way, at any length" do
      assert RoomCode.clean("kx7·4") == "KX74"
      assert RoomCode.clean("") == ""
      assert RoomCode.clean("ab12cd34") == "AB12CD34"
      assert RoomCode.clean("u") == "U"
    end
  end
end
