defmodule Forka.PageRead do
  @moduledoc """
  Holds a LiveView's next read of a room page, so a test can act while it is in flight.

  A LiveView reads its pages in a task. `hold/1` pauses that task right after its `games`
  query, before the LiveView gets the rows. `release/1` lets it finish and `fail/1` ends it
  without a result. No timing is involved: the test decides the order.
  """

  import ExUnit.Assertions, only: [assert_receive: 2]

  @event [:forka, :repo, :query]

  @doc """
  Holds the next page `lv` reads when `trigger` runs, and returns the paused task.
  """
  @spec hold(pid(), (-> any())) :: pid()
  def hold(lv_pid, trigger) do
    id = {__MODULE__, make_ref()}
    config = %{id: id, lv_pid: lv_pid, test_pid: self()}
    :ok = :telemetry.attach(id, @event, &__MODULE__.handle_query/4, config)
    ExUnit.Callbacks.on_exit(fn -> :telemetry.detach(id) end)

    trigger.()
    assert_receive {:page_read, task_pid}, 5_000
    task_pid
  end

  @doc "Lets the paused read finish."
  @spec release(pid()) :: :ok
  def release(task_pid) do
    send(task_pid, :release)
    :ok
  end

  @doc "Ends the paused read as a crash would: the LiveView gets an exit, not a page."
  @spec fail(pid()) :: :ok
  def fail(task_pid) do
    send(task_pid, :fail)
    :ok
  end

  @doc false
  def handle_query(_event, _measurements, %{source: "games"}, config) do
    if config.lv_pid in Process.get(:"$callers", []) do
      :telemetry.detach(config.id)
      send(config.test_pid, {:page_read, self()})

      receive do
        :release ->
          :ok

        # Telemetry swallows a raise, so the task is killed. Unlinked first: `start_async`
        # turns a real crash into a result, and the link would take the LiveView down.
        :fail ->
          Process.unlink(config.lv_pid)
          Process.exit(self(), :kill)
      end
    end

    :ok
  end

  def handle_query(_event, _measurements, _metadata, _config), do: :ok
end
