defmodule Forka.Games.ClockTest do
  use ExUnit.Case, async: false

  import Forka.TestHelpers, only: [set_games_clock: 1, advance_games_clock: 1]

  alias Forka.Games.Clock

  test "the test suite starts with the clock fixed" do
    assert Clock.utc_now() == ~U[2030-01-01 12:00:00Z]
  end

  test "a test can fix the clock and move it forward" do
    set_games_clock(~U[2030-01-01 13:00:00Z])
    assert Clock.utc_now() == ~U[2030-01-01 13:00:00Z]
    advance_games_clock(25)
    assert Clock.utc_now() == ~U[2030-01-01 13:00:25Z]
  end

  test "without a fixed clock it reads the real time" do
    previous = Application.fetch_env(:forka, :games_clock_now)
    Application.delete_env(:forka, :games_clock_now)

    on_exit(fn ->
      with {:ok, value} <- previous, do: Application.put_env(:forka, :games_clock_now, value)
    end)

    before = DateTime.utc_now()
    now = Clock.utc_now()
    assert DateTime.compare(now, before) in [:gt, :eq]
    assert DateTime.diff(now, before, :second) < 5
  end
end
