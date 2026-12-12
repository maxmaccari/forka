defmodule Forka.Games.GuestNameTest do
  use ExUnit.Case, async: true

  alias Forka.Games.GuestName

  describe "parse/1 spaces" do
    test "a run of spaces inside the name becomes one space" do
      assert {:ok, "Ana Paula"} = GuestName.parse("Ana  Paula")
      assert {:ok, "Ana Paula"} = GuestName.parse("  Ana      Paula   ")
      assert {:ok, "João Pedro Lima"} = GuestName.parse("João   Pedro    Lima")
    end

    test "the 3 to 20 count applies after collapsing" do
      assert {:ok, "A b"} = GuestName.parse("A          b")
      assert {:error, :invalid_guest_name} = GuestName.parse("A   ")

      assert {:error, :invalid_guest_name} =
               GuestName.parse(String.duplicate("a", 10) <> "     " <> String.duplicate("b", 10))

      assert {:ok, name} =
               GuestName.parse(String.duplicate("a", 9) <> "     " <> String.duplicate("b", 10))

      assert String.length(name) == 20
    end

    test "a name with a run of spaces has the same key as the one with a single space" do
      {:ok, one} = GuestName.parse("Ana Paula")
      {:ok, two} = GuestName.parse("Ana  Paula")
      assert GuestName.key(one) == GuestName.key(two)
    end

    test "other whitespace is still refused" do
      assert {:error, :invalid_guest_name} = GuestName.parse("Ana\tPaula")
      assert {:error, :invalid_guest_name} = GuestName.parse("Ana\u00A0Paula")
    end
  end
end
