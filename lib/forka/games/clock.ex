defmodule Forka.Games.Clock do
  @moduledoc """
  The time the Games shell reads for turn deadlines and guesses.

  Production reads the system clock. Tests fix it with the `:games_clock_now` application
  setting (`config/test.exs`), so a deadline falls due only when a test moves the clock.
  Core modules never call this: the shell passes `now` in.
  """

  @doc "Returns the current UTC time, or the fixed time a test set."
  @spec utc_now() :: DateTime.t()
  def utc_now do
    case Application.get_env(:forka, :games_clock_now) do
      %DateTime{} = fixed -> fixed
      _unset -> DateTime.utc_now()
    end
  end
end
