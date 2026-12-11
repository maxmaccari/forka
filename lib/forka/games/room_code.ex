defmodule Forka.Games.RoomCode do
  @moduledoc """
  The short code that names a Room, so players can join it by typing the code.

  A code is six characters from Crockford's base 32 alphabet: the digits and the capital
  letters without I, L, O and U, so it can be read out loud without look-alikes. Reading
  what a player typed forgives case, spaces, separators, and O, I or L typed for 0 or 1.

  Pure value module, apart from `generate/0`, which reads strong random bytes.
  """

  @alphabet "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
  @code_length 6
  @max_input_bytes 64

  @typedoc "Six characters of `alphabet/0`."
  @type t :: String.t()

  @doc "The 32 characters a code is made of."
  @spec alphabet() :: String.t()
  def alphabet, do: @alphabet

  @doc "The number of characters in a code."
  @spec code_length() :: pos_integer()
  def code_length, do: @code_length

  @doc "The longest typed input, in bytes, that `clean/1` reads."
  @spec max_input_bytes() :: pos_integer()
  def max_input_bytes, do: @max_input_bytes

  @doc "Draws a new code from strong random bytes."
  @spec generate() :: t()
  def generate, do: from_bytes(:crypto.strong_rand_bytes(@code_length))

  @doc """
  Builds a code from six bytes, one character per byte. A byte picks `rem(byte, 32)`:
  256 is a multiple of 32, so random bytes give every character the same chance.
  """
  @spec from_bytes(<<_::48>>) :: t()
  def from_bytes(<<_::binary-size(@code_length)>> = bytes) do
    for <<byte <- bytes>>, into: "", do: binary_part(@alphabet, rem(byte, 32), 1)
  end

  @doc """
  Reads what a player typed so far: upper case, everything but `0-9` and `A-Z` dropped,
  O read as 0, I and L as 1. Input longer than 64 bytes reads as `""`. The result may be
  shorter or longer than a code, or hold a U.
  """
  @spec clean(String.t()) :: String.t()
  def clean(input) when is_binary(input) and byte_size(input) <= @max_input_bytes do
    input
    |> String.upcase()
    |> String.replace(~r/[^0-9A-Z]/, "")
    |> String.replace(["O", "I", "L"], &look_alike/1)
  end

  def clean(input) when is_binary(input), do: ""

  @doc """
  Reads a typed code: `{:ok, code}` when `clean/1` leaves exactly six characters,
  `{:error, :invalid_code}` otherwise. A code with a U passes and names no Room.
  """
  @spec normalize(term()) :: {:ok, t()} | {:error, :invalid_code}
  def normalize(input) when is_binary(input) do
    case clean(input) do
      <<_::binary-size(@code_length)>> = code -> {:ok, code}
      _other -> {:error, :invalid_code}
    end
  end

  def normalize(_input), do: {:error, :invalid_code}

  defp look_alike("O"), do: "0"
  defp look_alike(one) when one in ["I", "L"], do: "1"
end
