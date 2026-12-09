defmodule Forka.Games.Core.TurnTimer do
  @moduledoc """
  Rules for the turn time limit: the limits an owner may pick, the deadline of the running
  turn, the seconds left, the missed-turn streak and the pause after half an hour of them.

  Pure: the shell passes `now` in. A deadline is whole seconds (the `games.turn_deadline_at`
  column is `:utc_datetime`). Every accepted guess and every missed turn starts a new
  countdown; a room with no limit (`nil`) has no deadline.
  """

  alias Forka.Games.Core.GameLogic
  alias Forka.Games.Core.GameState

  @limits [30, 60, 90]
  @default_seconds 60
  @abandon_after_seconds 30 * 60
  @turn_moves [:player_guessed, :turn_timed_out]

  @type check_result :: :off | :due | {:wait, non_neg_integer()} | {:start, GameState.t()}

  @doc "Returns the limits, in seconds, an owner may pick for a room. `nil` means no limit."
  @spec limits() :: [pos_integer()]
  def limits, do: @limits

  @doc "Returns the limit a new room starts with."
  @spec default_seconds() :: pos_integer()
  def default_seconds, do: @default_seconds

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

  A playing room with a limit gets a new deadline (`now` plus the limit) when the turn starts:
  the match starts, the player on turn or the word changes, a guess or a missed turn lands, or
  the match has no deadline yet. Any other change keeps the deadline it had. A room with no
  limit, or a game not in play, has none.

  A change that brings the missed-turn streak to `abandon_after/1` pauses the countdown
  (`nil`); the next load or move starts a new one.
  """
  @spec refresh_deadline(GameState.t(), GameState.t(), DateTime.t()) :: GameState.t()
  def refresh_deadline(
        %GameState{} = previous,
        %GameState{status: :playing, turn_seconds: seconds} = updated,
        %DateTime{} = now
      )
      when is_integer(seconds) do
    cond do
      updated.tick != previous.tick and pause_point?(updated) ->
        %{updated | turn_deadline_at: nil}

      turn_started?(previous, updated) ->
        %{updated | turn_deadline_at: deadline_from(now, seconds)}

      true ->
        updated
    end
  end

  def refresh_deadline(%GameState{}, %GameState{} = updated, %DateTime{}),
    do: %{updated | turn_deadline_at: nil}

  defp turn_started?(previous, updated) do
    is_nil(updated.turn_deadline_at) or previous.status != :playing or
      current_player_id(previous) != current_player_id(updated) or
      previous.current_game_word_index != updated.current_game_word_index or
      (updated.tick != previous.tick and move_at_tick?(updated))
  end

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
  Says what a loaded room does with its countdown at `now`: `:off` (not in play or no limit),
  `{:start, state}` (a limit but no deadline: the state carries a new one),
  `{:wait, ms}` until the deadline, or `:due` when it has passed.
  """
  @spec check(GameState.t(), DateTime.t()) :: check_result()
  def check(%GameState{status: :playing, turn_seconds: seconds} = state, %DateTime{} = now)
      when is_integer(seconds) do
    case state.turn_deadline_at do
      nil ->
        {:start, %{state | turn_deadline_at: deadline_from(now, seconds)}}

      %DateTime{} = deadline ->
        case DateTime.compare(now, deadline) do
          :lt -> {:wait, DateTime.diff(deadline, now, :millisecond)}
          _due -> :due
        end
    end
  end

  def check(%GameState{}, %DateTime{}), do: :off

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
