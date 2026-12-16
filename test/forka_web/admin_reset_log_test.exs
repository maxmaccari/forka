defmodule ForkaWeb.AdminResetLogTest do
  # async: false: these tests change the global log level and rename a token table.
  use ForkaWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Forka.TestHelpers
  import Phoenix.LiveViewTest

  alias Forka.Backoffice
  alias Forka.Repo

  # Production logs at :info (config/prod.exs).
  setup do
    previous_level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous_level) end)

    admin = insert(:admin)

    token =
      extract_token_from_email(fn url ->
        Backoffice.deliver_admin_reset_password_instructions(admin, url)
      end)

    %{token: token}
  end

  test "AC-07: a join that crashes on the admin reset page writes no token", %{
    conn: conn,
    token: token
  } do
    Process.flag(:trap_exit, true)
    conn = get(conn, ~p"/admin/reset_password/#{token}")
    assert html_response(conn, 200)
    # The sandbox transaction rolls the rename back after the test.
    Repo.query!("ALTER TABLE admins_tokens RENAME TO admins_tokens_gone")

    log = capture_log(fn -> catch_exit(live(conn)) end)

    assert log =~ "Last message"
    assert log =~ "undefined_table"
    refute log =~ token
  end

  test "AC-07: a percent-encoded admin reset route writes no token to the request log", %{
    conn: conn,
    token: token
  } do
    log =
      capture_log(fn ->
        assert conn |> get("/admin/reset%5Fpassword/#{token}") |> html_response(200)
        assert build_conn() |> get("/%61dmin/reset_password/#{token}") |> html_response(200)
      end)

    refute log =~ token
  end
end
