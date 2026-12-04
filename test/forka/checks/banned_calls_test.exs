defmodule Forka.Checks.BannedCallsTest do
  use Credo.Test.Case, async: false

  alias Forka.Checks.BannedCalls

  setup_all do
    case Application.ensure_all_started(:credo) do
      {:ok, _} -> :ok
      {:error, {:credo, {{:already_started, _pid}, _}}} -> :ok
    end

    unless Code.ensure_loaded?(BannedCalls) do
      Code.require_file(".credo/checks/banned_calls.ex")
    end

    :ok
  end

  test "DW-05: flags {:global, name} tuples in single-line, nested, and multi-line forms" do
    """
    defmodule Sample do
      def a(id), do: {:global, {__MODULE__, id}}
      def b(id), do: GenServer.whereis({:global, id})

      def c(id) do
        {
          :global,
          id
        }
      end
    end
    """
    |> to_source_file("lib/sample.ex")
    |> run_check(BannedCalls)
    |> assert_issues(fn issues ->
      assert Enum.map(issues, & &1.line_no) == [2, 3, 6]
      assert Enum.all?(issues, &(&1.trigger == "{:global, ...}"))
    end)
  end

  test "DW-05: does not flag keyword lists, maps, Phoenix attr :global, or strings" do
    """
    defmodule SampleComponent do
      attr :rest, :global
      def opts, do: [global: true]
      def map1, do: %{global: true}
      def map2, do: %{:global => true}
      def text, do: "{:global, id}"
    end
    """
    |> to_source_file("lib/sample_component.ex")
    |> run_check(BannedCalls)
    |> refute_issues()
  end

  test "DW-05: continues flagging :global remote calls and :infinity GenServer.call" do
    """
    defmodule SampleLegacy do
      def a(id), do: :global.whereis_name(id)
      def b(pid), do: GenServer.call(pid, :ping, :infinity)
    end
    """
    |> to_source_file("lib/sample_legacy.ex")
    |> run_check(BannedCalls)
    |> assert_issues(fn issues ->
      assert Enum.sort(Enum.map(issues, & &1.trigger)) == [
               ":global.whereis_name",
               "GenServer.call"
             ]
    end)
  end
end
