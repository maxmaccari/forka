defmodule Forka.Scope do
  @moduledoc """
  Defines the scope passed to Context functions: an authenticated player, or a guest's grant
  for one room.

  A guest grant names the room and the actor id of the guest's seat. It carries no account
  and no authority outside that room.
  """

  alias Forka.Players.Player

  @type guest :: %{room_id: Ecto.UUID.t(), actor_id: Ecto.UUID.t()}
  @type t :: %__MODULE__{player: Player.t() | nil, guest: guest() | nil}

  defstruct [:player, :guest]

  @doc "Builds a `%Forka.Scope{}` for an authenticated player, or returns `nil` for guests."
  @spec for_player(Player.t() | nil) :: t() | nil
  def for_player(%Player{} = player), do: %__MODULE__{player: player}
  def for_player(nil), do: nil

  @doc "Builds the scope of a guest seated in `room_id`, with no account."
  @spec for_room_guest(Ecto.UUID.t(), Ecto.UUID.t()) :: t()
  def for_room_guest(room_id, actor_id) when is_binary(room_id) and is_binary(actor_id),
    do: %__MODULE__{guest: %{room_id: room_id, actor_id: actor_id}}

  @doc "The id the scope acts as, for presentation: the account's, else the guest's."
  @spec actor_id(t() | nil) :: Ecto.UUID.t() | nil
  def actor_id(%__MODULE__{player: %Player{id: id}}), do: id
  def actor_id(%__MODULE__{guest: %{actor_id: id}}), do: id
  def actor_id(_scope), do: nil

  @doc """
  The id the scope acts as in `room_id`: the account's, or the guest's when the grant is for
  that same room. A grant for another room, or no grant at all, is `:unauthorized`.
  """
  @spec room_actor_id(t() | nil, Ecto.UUID.t()) :: {:ok, Ecto.UUID.t()} | {:error, :unauthorized}
  def room_actor_id(%__MODULE__{player: %Player{id: id}}, _room_id), do: {:ok, id}

  def room_actor_id(%__MODULE__{guest: %{room_id: room_id, actor_id: id}}, room_id),
    do: {:ok, id}

  def room_actor_id(_scope, _room_id), do: {:error, :unauthorized}
end
