defmodule Forka.Games.Core.Helpers do
  @moduledoc "Looks up players and records events in the game state."

  alias Forka.Games.Core.GameState
  alias Forka.Games.Schemas.{Event, GamePlayer}

  # This module provides helper functions to manage and manipulate the game state.

  @doc false
  @spec find_game_player_by_id(GameState.t(), Ecto.UUID.t()) ::
          {non_neg_integer(), GamePlayer.t()} | nil
  def find_game_player_by_id(%GameState{game_players: game_players}, player_id) do
    Enum.find(game_players, fn {_idx, game_player} -> game_player.player.id == player_id end)
  end

  @doc false
  @spec participant?(GameState.t(), Ecto.UUID.t()) :: boolean()
  def participant?(%GameState{} = game_state, player_id) when is_binary(player_id) do
    find_game_player_by_id(game_state, player_id) != nil
  end

  @doc false
  @spec authorize_owner(GameState.t(), Ecto.UUID.t()) :: :ok | {:error, :unauthorized}
  def authorize_owner(%GameState{owner: %{id: owner_id}}, actor_id)
      when is_binary(actor_id) and actor_id == owner_id,
      do: :ok

  def authorize_owner(%GameState{}, _actor_id), do: {:error, :unauthorized}

  @doc false
  @spec increment_tick(GameState.t()) :: GameState.t()
  def increment_tick(%GameState{tick: 0, events: events} = game) do
    # Legacy games reused ticks. Advance above their history on the first new event.
    largest_tick = Enum.reduce(events, 0, fn event, largest -> max(event.tick, largest) end)
    %{game | tick: largest_tick + 1}
  end

  def increment_tick(%GameState{tick: tick} = game), do: %{game | tick: tick + 1}

  @doc false
  @spec push_event(GameState.t(), atom(), map() | nil) :: GameState.t()
  def push_event(%GameState{tick: tick, events: events} = game, event_type, data \\ nil) do
    event = Event.new(event_type, tick, data)

    %{game | events: [event | events]}
  end

  @doc false
  @spec latest_word_opener_event([Event.t()] | term()) :: Event.t() | nil
  def latest_word_opener_event(events) when is_list(events) do
    start_tick =
      events
      |> Enum.filter(&(&1.type == :game_started and is_integer(&1.tick)))
      |> Enum.map(& &1.tick)
      |> Enum.max(fn -> nil end)

    events
    |> Enum.filter(&word_opener_event?(&1, start_tick))
    |> Enum.max_by(
      fn event -> {event.tick, opener_event_rank(event.type)} end,
      fn -> nil end
    )
  end

  def latest_word_opener_event(_events), do: nil

  defp word_opener_event?(event, start_tick) do
    is_integer(event.tick) and
      (is_nil(start_tick) or event.tick >= start_tick) and
      (event.type in [:game_started, :moved_to_next_word] or
         (event.type == :player_left and
            is_integer(event_field(event.payload, :opener_index, "opener_index"))))
  end

  defp opener_event_rank(:moved_to_next_word), do: 2
  defp opener_event_rank(:player_left), do: 1
  defp opener_event_rank(_type), do: 0

  @doc false
  @spec event_field(map() | nil, atom(), String.t()) :: term()
  def event_field(%{} = payload, atom_key, string_key) do
    Map.get(payload, atom_key, Map.get(payload, string_key))
  end

  def event_field(_payload, _atom_key, _string_key), do: nil
end
