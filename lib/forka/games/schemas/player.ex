defmodule Forka.Games.Schemas.Player do
  @moduledoc """
  A participant in a room: an account player or a guest, by id and display name.

  It is an in-memory value and maps no table. An account player's name comes from
  `Forka.Players.list_players_by_ids/1` (`Forka.Games.Repository.put_players/1`); a
  guest's from its seat's own columns (`Forka.Games.Schemas.GamePlayer.restore_player/1`).
  """

  defstruct id: nil, username: nil, guest?: false

  @type t :: %__MODULE__{
          id: Ecto.UUID.t() | nil,
          username: String.t() | nil,
          guest?: boolean()
        }

  @doc """
  Builds the participant shape of a guest: the room actor id and display name, marked `guest?`.
  It is never persisted as a player.
  """
  @spec guest(Ecto.UUID.t(), String.t()) :: t()
  def guest(id, name) when is_binary(id) and is_binary(name),
    do: %__MODULE__{id: id, username: name, guest?: true}

  @doc false
  @spec to_map(t()) :: %{id: Ecto.UUID.t() | nil, username: String.t() | nil}
  def to_map(player) do
    %{
      id: player.id,
      username: player.username
    }
  end
end
