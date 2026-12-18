defmodule Forka.Games.Presence do
  @moduledoc """
  Internal to `Forka.Games`; call the Context instead.

  Tracks which seated players have a match screen open: one topic per room, keyed by the
  player's actor id, with `online_at` in the meta. Runtime only: it stores nothing in the
  database and does not depend on the room process; the room process listens to it to skip
  an offline player's turn (MAX-102). Single node (ADR 0001).
  """
  use Phoenix.Presence,
    otp_app: :forka,
    pubsub_server: Forka.PubSub

  @doc "Returns the presence topic of room `game_id`: the match screens track on it and the room process listens to it."
  @spec topic(Ecto.UUID.t()) :: String.t()
  def topic(game_id) when is_binary(game_id), do: "match_presence:#{game_id}"
end
