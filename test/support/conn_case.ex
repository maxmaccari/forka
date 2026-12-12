defmodule ForkaWeb.ConnCase do
  @moduledoc """
  This module defines the test case to be used by
  tests that require setting up a connection.

  Such tests rely on `Phoenix.ConnTest` and also
  import other functionality to make it easier
  to build common data structures and query the data layer.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use ForkaWeb.ConnCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      # The default endpoint for testing
      @endpoint ForkaWeb.Endpoint

      use ForkaWeb, :verified_routes

      # Import conveniences for testing with connections
      import Plug.Conn
      import Phoenix.ConnTest
      import ForkaWeb.ConnCase

      import Forka.Factory
    end
  end

  setup tags do
    Forka.DataCase.setup_sandbox(tags)
    {:ok, conn: Phoenix.ConnTest.build_conn()}
  end

  @doc """
  Mounts a LiveView like `Phoenix.LiveViewTest.live/2`, then waits for what its connected mount
  loads after it returns (the match, the seat). Redirects and errors come back as `live/2` gives them.
  """
  defmacro live_loaded(conn, path) do
    quote do
      require Phoenix.LiveViewTest

      case Phoenix.LiveViewTest.live(unquote(conn), unquote(path)) do
        {:ok, view, _html} -> {:ok, view, Phoenix.LiveViewTest.render_async(view, 1_000)}
        other -> other
      end
    end
  end

  @doc """
  Setup helper that registers and logs in admins.

      setup :register_and_log_in_admin

  It stores an updated connection and a registered admin in the
  test context.
  """
  def register_and_log_in_admin(%{conn: conn}) do
    admin = Forka.Factory.insert(:admin)
    %{conn: log_in_admin(conn, admin), admin: admin}
  end

  @doc """
  Logs the given `admin` into the `conn`.

  It returns an updated `conn`.
  """
  def log_in_admin(conn, admin) do
    token = Forka.Backoffice.generate_admin_session_token(admin)

    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> Plug.Conn.put_session(:admin_token, token)
  end

  @doc """
  Setup helper that registers and logs in players.

      setup :register_and_log_in_player

  It stores an updated connection and a registered player in the
  test context.
  """
  def register_and_log_in_player(%{conn: conn}) do
    player = Forka.Factory.insert(:player)
    %{conn: log_in_player(conn, player), player: player}
  end

  @doc """
  Logs the given `player` into the `conn`.

  It returns an updated `conn`.
  """
  def log_in_player(conn, player) do
    token = Forka.Players.generate_player_session_token(player)

    conn
    |> Phoenix.ConnTest.init_test_session(%{})
    |> Plug.Conn.put_session(:player_token, token)
  end

  @doc """
  Extracts visible text from an HTML string or `LazyHTML` node with collapsed whitespace,
  matching how browsers normalize line breaks and indentation.
  """
  def visible_text(html_or_node) do
    html_or_node
    |> then(fn
      bin when is_binary(bin) -> LazyHTML.from_fragment(bin)
      node -> node
    end)
    |> LazyHTML.text()
    |> String.replace(~r/\s+/u, " ")
    |> String.trim()
  end
end
