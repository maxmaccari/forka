defmodule Forka.Games.GuestName do
  @moduledoc """
  Parses the display name a guest types to join a room.

  A name is 3 to 20 graphemes of letters (with their combining marks), decimal digits and
  ASCII spaces, trimmed of spaces at both ends, with each run of inner spaces collapsed to one,
  and stored in NFC form. Two names clash in a room when their `key/1` is equal: case-folded,
  so capitals are kept for display but not for comparison.
  """

  @max_input_bytes 256
  @grammar ~r/\A(?:\p{L}\p{M}*|\p{Nd}| )+\z/u

  @doc """
  Returns the trimmed NFC display name, or `{:error, :invalid_guest_name}` for anything that
  is not a valid name: not a string, invalid UTF-8, over 256 bytes, an unlisted character or
  a length outside 3..20.
  """
  @spec parse(term()) :: {:ok, String.t()} | {:error, :invalid_guest_name}
  def parse(raw) when is_binary(raw) and byte_size(raw) <= @max_input_bytes do
    with true <- String.valid?(raw),
         name = raw |> String.trim(" ") |> String.normalize(:nfc) |> collapse_spaces(),
         true <- String.length(name) in 3..20,
         true <- Regex.match?(@grammar, name) do
      {:ok, name}
    else
      _ -> {:error, :invalid_guest_name}
    end
  end

  def parse(_raw), do: {:error, :invalid_guest_name}

  # Two names that differ only in a run of spaces look the same on screen.
  defp collapse_spaces(name), do: String.replace(name, ~r/ {2,}/, " ")

  @doc "The comparison key of a name: Unicode case-folded and NFC-normalized."
  @spec key(String.t()) :: String.t()
  def key(name),
    do: name |> :string.casefold() |> IO.chardata_to_string() |> String.normalize(:nfc)
end
