defmodule Forka.StallingMailAdapter do
  @moduledoc """
  Test-only Swoosh adapter for a provider that does not answer: it tells the `:test_pid`
  in its config which process is sending which email, then waits for `:release`
  (10 seconds at most).
  """
  use Swoosh.Adapter

  @impl true
  def deliver(email, config) do
    send(Keyword.fetch!(config, :test_pid), {:mail_stalled, self(), email})

    receive do
      :release -> {:ok, %{}}
    after
      10_000 -> {:error, :stalled}
    end
  end
end
