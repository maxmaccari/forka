defmodule Forka.Games.Core.TurnTimer do
  @moduledoc """
  Rules for the turn time limit: the limits an owner may pick, the deadline of the running
  turn, the seconds left, the missed-turn streak and the pause after half an hour of them.

  Pure: the shell passes `now` in. A deadline is whole seconds (the `games.turn_deadline_at`
  column is `:utc_datetime`). Every accepted guess and every missed turn starts a new
  countdown; a room with no limit (`nil`) has no deadline. While the player on turn is
  offline (`offline_ids`, read from Presence by the room process) the turn lasts at most
  `offline_seconds/0`, with or without a limit.
  """

  alias Forka.Games.Core.GameLogic
  alias Forka.Games.Core.GameState
  alias Forka.Games.Schemas.GamePlayer

  @limits [30, 60, 90]
  @default_seconds 60
  @abandon_after_seconds 30 * 60
  @offline_seconds 30
  @turn_moves [:player_guessed, :turn_timed_out]

  @type check_result :: :off | :due | {:wait, non_neg_integer()} | {:start, GameState.t()}

  @doc "Returns the limits, in seconds, an owner may pick for a room. `nil` means no limit."
  @spec limits() :: [pos_integer()]
  def limits, do: @limits

  @doc "Returns the limit a new room starts with."
  @spec default_seconds() :: pos_integer()
  def default_seconds, do: @default_seconds

  @doc """
  Marks offline every seated player whose id is not in `online_ids` (the keys the room's
  Presence lists). Runtime only: the room process calls it, nothing saves it.
  """
  @spec put_offline(GameState.t(), [Ecto.UUID.t()]) :: GameState.t()
  def put_offline(%GameState{game_players: players} = state, online_ids)
      when is_list(online_ids) do
    online = MapSet.new(online_ids)

    offline =
      for {_index, %{player: %{id: id}}} <- players,
          not MapSet.member?(online, id),
          into: MapSet.new(),
          do: id

    %{state | offline_ids: offline}
  end

  @doc "Returns how long, in seconds, an offline player on turn has before the turn passes."
  @spec offline_seconds() :: pos_integer()
  def offline_seconds, do: @offline_seconds

  @doc "True when the match is in play and the player on turn is in `offline_ids`."
  @spec current_offline?(GameState.t()) :: boolean()
  def current_offline?(%GameState{status: :playing, offline_ids: offline} = state) do
    case GameLogic.get_current_player(state) do
      %{id: id} -> MapSet.member?(offline, id)
      _none -> false
    end
  end

  def current_offline?(%GameState{}), do: false

  @doc """
  True when the match is in play and every seated player who can take a turn
  (`GamePlayer.alive?/1`) is in `offline_ids`: the match waits. A player who is out, or out
  for the word, does not keep it going by staying online.
  """
  @spec all_offline?(GameState.t()) :: boolean()
  def all_offline?(%GameState{status: :playing, game_players: players, offline_ids: offline}) do
    playable = for {_index, gp} <- players, GamePlayer.alive?(gp), do: gp.player.id
    playable != [] and Enum.all?(playable, &MapSet.member?(offline, &1))
  end

  def all_offline?(%GameState{}), do: false

  @doc """
  True when a missed turn is an offline player's skip: the player on turn is offline, or the
  room has no limit (its only countdown is the offline one).
  """
  @spec offline_skip?(GameState.t()) :: boolean()
  def offline_skip?(%GameState{turn_seconds: seconds} = state),
    do: current_offline?(state) or not is_integer(seconds)

  @doc """
  Returns the streak count an offline skip carries: the streak as it is, so offline skips
  never bring the room to its pause; 0 when the streak already reached the pause point.
  """
  @spec offline_skip_count(GameState.t()) :: non_neg_integer()
  def offline_skip_count(%GameState{} = state) do
    case pause_point?(state) do
      true -> 0
      false -> timeouts_in_a_row(state)
    end
  end

  @doc """
  Turns the no-limit inputs a form sends (`""` or `"off"` under `turn_seconds`) into `nil`.
  Ecto casts an empty string to the field's default (60), so this runs before every cast of
  the limit. Every other value is left for the cast and its inclusion check.
  """
  @spec normalize_no_limit(map()) :: map()
  def normalize_no_limit(attrs) when is_map(attrs) do
    Enum.reduce([:turn_seconds, "turn_seconds"], attrs, fn key, acc ->
      case acc do
        %{^key => value} when value in ["", "off"] -> Map.put(acc, key, nil)
        _other -> acc
      end
    end)
  end

  @doc "Returns the deadline of a turn that starts at `now` with `seconds` to play, in whole seconds."
  @spec deadline_from(DateTime.t(), pos_integer()) :: DateTime.t()
  def deadline_from(%DateTime{} = now, seconds) when is_integer(seconds) and seconds > 0 do
    now
    |> DateTime.truncate(:second)
    |> DateTime.add(seconds, :second)
  end

  @doc "Returns the whole seconds left before `deadline`, rounded up and never below 0; `nil` without a deadline."
  @spec seconds_left(DateTime.t() | nil, DateTime.t()) :: non_neg_integer() | nil
  def seconds_left(nil, %DateTime{}), do: nil

  def seconds_left(%DateTime{} = deadline, %DateTime{} = now) do
    case DateTime.diff(deadline, now, :millisecond) do
      ms when ms <= 0 -> 0
      ms -> div(ms + 999, 1000)
    end
  end

  @doc """
  Sets the running turn's deadline on `updated`, the state a change produced from `previous`.

  A playing room gets a new deadline when the turn starts (the match starts, the player on
  turn or the word changes, a guess or a missed turn lands, the match has no deadline yet)
  or when the player on turn comes back: `now` plus the limit, shortened to
  `offline_seconds/0` while the player on turn is offline. A player on turn who goes
  offline mid-turn keeps at most `offline_seconds/0`. With every seated player offline there
  is no deadline: the match waits. A room with no limit has a deadline only while the player
  on turn is offline.

  A change that brings the missed-turn streak to `abandon_after/1` pauses the countdown
  (`nil`).
  """
  @spec refresh_deadline(GameState.t(), GameState.t(), DateTime.t()) :: GameState.t()
  def refresh_deadline(
        %GameState{} = previous,
        %GameState{status: :playing} = updated,
        %DateTime{} = now
      ) do
    %{updated | turn_deadline_at: next_deadline(previous, updated, now)}
  end

  def refresh_deadline(%GameState{}, %GameState{} = updated, %DateTime{}),
    do: %{updated | turn_deadline_at: nil}

  defp next_deadline(previous, updated, now) do
    cond do
      all_offline?(updated) ->
        nil

      updated.tick != previous.tick and pause_point?(updated) ->
        nil

      turn_started?(previous, updated) or came_back?(previous, updated) ->
        turn_deadline(updated, now)

      current_offline?(updated) ->
        earliest(updated.turn_deadline_at, deadline_from(now, @offline_seconds))

      is_integer(updated.turn_seconds) ->
        updated.turn_deadline_at

      true ->
        nil
    end
  end

  # A new turn: the room's limit, shortened to 30 s while the player on turn is offline.
  defp turn_deadline(%GameState{} = state, now) do
    case current_offline?(state) do
      true -> earliest(full_turn_deadline(state, now), deadline_from(now, @offline_seconds))
      false -> full_turn_deadline(state, now)
    end
  end

  defp full_turn_deadline(%GameState{turn_seconds: seconds}, now) when is_integer(seconds),
    do: deadline_from(now, seconds)

  defp full_turn_deadline(%GameState{}, _now), do: nil

  defp earliest(nil, %DateTime{} = other), do: other

  defp earliest(%DateTime{} = deadline, %DateTime{} = other) do
    case DateTime.compare(deadline, other) do
      :gt -> other
      _not_later -> deadline
    end
  end

  defp turn_started?(previous, updated) do
    is_nil(updated.turn_deadline_at) or previous.status != :playing or
      current_player_id(previous) != current_player_id(updated) or
      previous.current_game_word_index != updated.current_game_word_index or
      (updated.tick != previous.tick and move_at_tick?(updated))
  end

  # The player on turn was offline and is back with the turn unchanged, or the match was
  # waiting for everyone and someone is back.
  defp came_back?(previous, updated),
    do: all_offline?(previous) or (current_offline?(previous) and not current_offline?(updated))

  defp current_player_id(%GameState{} = state) do
    case GameLogic.get_current_player(state) do
      %{id: id} -> id
      _none -> nil
    end
  end

  defp move_at_tick?(%GameState{tick: tick, events: events}) when is_list(events),
    do: Enum.any?(events, &(&1.tick == tick and &1.type in @turn_moves))

  defp move_at_tick?(%GameState{}), do: false

  @doc """
  Says what a loaded room does with its countdown at `now`: `:off` (not in play, or no
  deadline wanted), `{:start, state}` (the state carries the deadline the room needs now: a
  new one, a shorter one for an offline player on turn, a full turn for an online player on
  turn whose running deadline is at most `offline_seconds/0` away and shorter than the limit
  (it may be an offline countdown whose player came back while no room process ran), or `nil`
  when nobody is online or a room with no limit has its player on turn back), `{:wait, ms}` until the deadline, or
  `:due` when it has passed. Who is offline must be on the state (`put_offline/2`).
  """
  @spec check(GameState.t(), DateTime.t()) :: check_result()
  def check(%GameState{status: :playing} = state, %DateTime{} = now) do
    case {state.turn_deadline_at, loaded_deadline(state, now)} do
      {nil, nil} -> :off
      {same, same} -> wait_or_due(same, now)
      {_saved, wanted} -> {:start, %{state | turn_deadline_at: wanted}}
    end
  end

  def check(%GameState{}, %DateTime{}), do: :off

  defp loaded_deadline(%GameState{} = state, now) do
    cond do
      all_offline?(state) ->
        nil

      is_nil(state.turn_deadline_at) ->
        turn_deadline(state, now)

      current_offline?(state) ->
        earliest(state.turn_deadline_at, deadline_from(now, @offline_seconds))

      returned_while_down?(state, now) ->
        full_turn_deadline(state, now)

      is_integer(state.turn_seconds) ->
        state.turn_deadline_at

      true ->
        nil
    end
  end

  # D-12: a running deadline at most 30 s away may be the offline countdown of a player who
  # came back while no room process ran. Nothing saved tells it from a regular deadline, so
  # the online player on turn gets a full turn (D-4). A passed deadline stays due.
  defp returned_while_down?(%GameState{turn_seconds: seconds, turn_deadline_at: saved}, now)
       when is_integer(seconds) and seconds > @offline_seconds do
    DateTime.compare(saved, now) == :gt and
      DateTime.compare(saved, deadline_from(now, @offline_seconds)) != :gt
  end

  defp returned_while_down?(%GameState{}, _now), do: false

  defp wait_or_due(%DateTime{} = deadline, now) do
    case DateTime.compare(now, deadline) do
      :lt -> {:wait, DateTime.diff(deadline, now, :millisecond)}
      _due -> :due
    end
  end

  @doc "Returns how many turns in a row ran out, counted on the game's current tick (0 after any move)."
  @spec timeouts_in_a_row(GameState.t()) :: non_neg_integer()
  def timeouts_in_a_row(%GameState{tick: tick, events: events}) when is_list(events) do
    Enum.find_value(events, 0, fn
      %{type: :turn_timed_out, tick: ^tick, payload: %{} = payload} -> in_a_row(payload)
      _event -> nil
    end)
  end

  def timeouts_in_a_row(%GameState{}), do: 0

  defp in_a_row(payload) do
    case Map.get(payload, :in_a_row, Map.get(payload, "in_a_row")) do
      count when is_integer(count) and count > 0 -> count
      _other -> 0
    end
  end

  @doc "Returns how many missed turns in a row make half an hour for a room with this limit."
  @spec abandon_after(pos_integer()) :: pos_integer()
  def abandon_after(turn_seconds) when is_integer(turn_seconds) and turn_seconds > 0,
    do: div(@abandon_after_seconds, turn_seconds)

  @doc """
  Returns the streak count the next missed turn gets: one more than now, or 1 after a pause
  (the streak reached `abandon_after/1`). A restart never resets it.
  """
  @spec next_timeout_count(GameState.t()) :: pos_integer()
  def next_timeout_count(%GameState{turn_seconds: seconds} = state) when is_integer(seconds) do
    count = timeouts_in_a_row(state)
    if count >= abandon_after(seconds), do: 1, else: count + 1
  end

  @doc "True when the state's missed-turn streak reached half an hour: the countdown pauses."
  @spec pause_point?(GameState.t()) :: boolean()
  def pause_point?(%GameState{turn_seconds: seconds} = state) when is_integer(seconds),
    do: timeouts_in_a_row(state) >= abandon_after(seconds)

  def pause_point?(%GameState{}), do: false
end
