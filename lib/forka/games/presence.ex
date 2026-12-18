defmodule Forka.Games.Presence do
  @moduledoc """
  Internal to `Forka.Games`; call the Context instead.

  Tracks which seated players have a match screen open: one topic per room, keyed by the
  player's actor id, with `online_at` in the meta. Runtime only: it stores nothing in the
  database and does not depend on the room process. Single node (ADR 0001).
  """
  use Phoenix.Presence,
    otp_app: :forka,
    pubsub_server: Forka.PubSub
end
