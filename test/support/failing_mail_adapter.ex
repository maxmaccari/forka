defmodule Forka.FailingMailAdapter do
  @moduledoc "Test-only Swoosh adapter that fails with the `:reason` in its config."
  use Swoosh.Adapter

  @impl true
  def deliver(_email, config), do: {:error, Keyword.fetch!(config, :reason)}
end
