defmodule Forka.Health do
  @moduledoc """
  Answers whether the application can serve requests, for the platform's
  health check.

  Depends on: none.
  """

  alias Forka.Repo

  @doc "Returns true when the database answers a trivial query within two seconds."
  @spec database_up?() :: boolean()
  def database_up? do
    match?({:ok, _}, Repo.query("SELECT 1", [], timeout: 2_000))
  rescue
    DBConnection.ConnectionError -> false
  end
end
