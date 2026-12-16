defmodule ForkaWeb.LogRedactionTest do
  # async: false: these tests change the global log level and rename token tables.
  use ForkaWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Forka.TestHelpers
  import Phoenix.LiveViewTest

  alias Forka.Backoffice
  alias Forka.Players
  alias Forka.Repo

  # Production logs at :info (config/prod.exs).
  setup do
    previous_level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: previous_level) end)
  end

  describe "AC-07: a join that crashes writes no emailed link to the error report" do
    setup do
      Process.flag(:trap_exit, true)
      :ok
    end

    test "on the player reset page", %{conn: conn} do
      token = player_reset_token(insert(:player))
      conn = get(conn, ~p"/players/reset_password/#{token}")
      assert html_response(conn, 200)
      break_table("players_tokens")

      log = capture_log(fn -> catch_exit(live(conn)) end)

      assert_crash_report(log, token)
    end

    test "on the player email-change link", %{conn: conn} do
      player = insert(:player)
      token = player_change_email_token(player)

      {:ok, lv, _html} = conn |> log_in_player(player) |> live(~p"/players/settings")
      break_table("players_tokens")

      log =
        capture_log(fn ->
          catch_exit(live_redirect(lv, to: ~p"/players/settings/confirm_email/#{token}"))
        end)

      assert_crash_report(log, token)
    end

    test "on the admin email-change link", %{conn: conn} do
      admin = insert(:admin)
      token = admin_change_email_token(admin)

      {:ok, lv, _html} = conn |> log_in_admin(admin) |> live(~p"/admin/settings")
      break_table("admins_tokens")

      log =
        capture_log(fn ->
          catch_exit(live_redirect(lv, to: ~p"/admin/settings/confirm_email/#{token}"))
        end)

      assert_crash_report(log, token)
    end
  end

  describe "AC-07: a percent-encoded route segment writes no token to the request log" do
    # The router decodes each segment before matching, so these reach the same pages.
    test "on the player reset page", %{conn: conn} do
      token = player_reset_token(insert(:player))

      log =
        capture_log(fn ->
          assert conn |> get("/players/reset%5Fpassword/#{token}") |> html_response(200)
          assert build_conn() |> get("/%70layers/reset_password/#{token}") |> html_response(200)
        end)

      refute log =~ token
    end

    test "on the email-change links", %{conn: conn} do
      player = insert(:player)
      player_token = player_change_email_token(player)
      admin = insert(:admin)
      admin_token = admin_change_email_token(admin)

      log =
        capture_log(fn ->
          conn
          |> log_in_player(player)
          |> get("/players/settings/confirm%5Femail/#{player_token}")
          |> redirected_to()

          build_conn()
          |> log_in_admin(admin)
          |> get("/admin/settings/confirm%5Femail/#{admin_token}")
          |> redirected_to()
        end)

      refute log =~ player_token
      refute log =~ admin_token
    end
  end

  test "AC-07: production's redirect to HTTPS writes no token path to the log" do
    endpoint = Config.Reader.read!("config/prod.exs", env: :prod)[:forka][ForkaWeb.Endpoint]
    options = Plug.SSL.init(Keyword.put(endpoint[:force_ssl], :host, "forka.example"))
    conn = Plug.Test.conn(:get, "http://forka.example/players/reset_password/secret-token")

    log = capture_log(fn -> assert Plug.SSL.call(conn, options).status == 301 end)

    refute log =~ "secret-token"
  end

  defp assert_crash_report(log, token) do
    # The report is there and says what failed; the link and the token are not in it.
    assert log =~ "Last message"
    assert log =~ "undefined_table"
    refute log =~ token
  end

  # The sandbox transaction rolls the rename back after the test.
  defp break_table(table), do: Repo.query!("ALTER TABLE #{table} RENAME TO #{table}_gone")

  defp player_reset_token(player) do
    extract_token_from_email(fn url ->
      Players.deliver_player_reset_password_instructions(player, url)
    end)
  end

  defp player_change_email_token(player) do
    extract_token_from_email(fn url ->
      Players.deliver_player_update_email_instructions(
        %{player | email: "jogadora.nova@example.com"},
        player.email,
        url
      )
    end)
  end

  defp admin_change_email_token(admin) do
    extract_token_from_email(fn url ->
      Backoffice.deliver_admin_update_email_instructions(
        %{admin | email: "admin.new@example.com"},
        admin.email,
        url
      )
    end)
  end
end
