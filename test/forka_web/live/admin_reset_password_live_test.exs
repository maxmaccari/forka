defmodule ForkaWeb.AdminResetPasswordLiveTest do
  # async: false: the crash test lowers the global Logger level to :debug.
  use ForkaWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Forka.TestHelpers
  import Phoenix.LiveViewTest

  alias Forka.Backoffice
  alias Forka.Backoffice.AdminToken
  alias Forka.Repo

  @no_longer_works "This reset link no longer works. Ask for a new one below."

  setup do
    admin = insert(:admin)

    token =
      extract_token_from_email(fn url ->
        Backoffice.deliver_admin_reset_password_instructions(admin, url)
      end)

    %{admin: admin, token: token}
  end

  test "keeps the token in the body only of the page sent before the socket connects", %{
    conn: conn,
    token: token
  } do
    disconnected_form =
      conn
      |> get(~p"/admin/reset_password/#{token}")
      |> html_response(200)
      |> LazyHTML.from_document()
      |> LazyHTML.query(
        ~s|form#reset_password_form[method="post"][action="/admin/reset_password"]|
      )

    assert LazyHTML.attribute(
             LazyHTML.query(disconnected_form, ~s|input[type="hidden"][name="token"]|),
             "value"
           ) == [token]

    {:ok, lv, _html} = live(conn, ~p"/admin/reset_password/#{token}")

    assert page_title(lv) =~ "Reset password"
    assert has_element?(lv, "h1", "Reset your password")

    assert has_element?(
             lv,
             ~s|form#reset_password_form[method="post"][action="/admin/reset_password"][phx-submit="reset_password"]|
           )

    refute has_element?(lv, ~s|form#reset_password_form input[name="token"]|)
    assert has_element?(lv, "label", "New password")
    assert has_element?(lv, "label", "Confirm new password")
  end

  test "AC-02: a valid link sets the new password and sends the admin to log in", %{
    conn: conn,
    admin: admin,
    token: token
  } do
    {:ok, lv, _html} = live(conn, ~p"/admin/reset_password/#{token}")

    {:ok, conn} =
      lv
      |> form("#reset_password_form",
        admin: %{
          "password" => "new valid password",
          "password_confirmation" => "new valid password"
        }
      )
      |> render_submit()
      |> follow_redirect(conn, ~p"/admin/log_in")

    assert Phoenix.Flash.get(conn.assigns.flash, :info) ==
             "Password reset. Log in with your new password."

    assert Backoffice.get_admin_by_email_and_password(admin.email, "new valid password")
    refute Repo.get_by(AdminToken, admin_id: admin.id)
  end

  test "a mismatched confirmation keeps the admin on the page with the error", %{
    conn: conn,
    admin: admin,
    token: token
  } do
    {:ok, lv, _html} = live(conn, ~p"/admin/reset_password/#{token}")

    html =
      lv
      |> form("#reset_password_form",
        admin: %{"password" => "new valid password", "password_confirmation" => "different one"}
      )
      |> render_submit()

    assert html =~ "does not match password"
    refute Backoffice.get_admin_by_email_and_password(admin.email, "new valid password")
  end

  test "EDGE-02: a link already used says it no longer works", %{conn: conn, token: token} do
    {:ok, _} = Backoffice.reset_admin_password(token, %{password: "new valid password"})

    {:error, {:redirect, to}} = live(conn, ~p"/admin/reset_password/#{token}")

    assert to == %{flash: %{"error" => @no_longer_works}, to: ~p"/admin/reset_password"}
  end

  test "EDGE-02: a link too old says it no longer works", %{conn: conn, token: token} do
    {1, nil} = Repo.update_all(AdminToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])

    {:error, {:redirect, to}} = live(conn, ~p"/admin/reset_password/#{token}")

    assert to == %{flash: %{"error" => @no_longer_works}, to: ~p"/admin/reset_password"}
  end

  test "EDGE-02: a form left open after its link was used in another tab changes nothing", %{
    conn: conn,
    admin: admin,
    token: token
  } do
    {:ok, lv, _html} = live(conn, ~p"/admin/reset_password/#{token}")
    {:ok, _} = Backoffice.reset_admin_password(token, %{password: "first valid password"})

    {:ok, conn} =
      lv
      |> form("#reset_password_form",
        admin: %{
          "password" => "second valid password",
          "password_confirmation" => "second valid password"
        }
      )
      |> render_submit()
      |> follow_redirect(conn, ~p"/admin/reset_password")

    assert Phoenix.Flash.get(conn.assigns.flash, :error) == @no_longer_works
    assert Backoffice.get_admin_by_email_and_password(admin.email, "first valid password")
  end

  test "AC-07: a forged event leaves the page alive and writes no token to the logs", %{
    conn: conn,
    token: token
  } do
    {:ok, lv, _html} = live(conn, ~p"/admin/reset_password/#{token}")

    log =
      capture_log(fn ->
        render_hook(lv, "reset_password", %{"forged" => "payload"})
        render_hook(lv, "unknown_event", %{})
      end)

    refute log =~ token
    assert has_element?(lv, "#reset_password_form")
  end

  test "AC-07: a crash of the reset page writes no token to the error report", %{
    conn: conn,
    token: token
  } do
    {:ok, lv, _html} = live(conn, ~p"/admin/reset_password/#{token}")
    Process.flag(:trap_exit, true)
    ref = Process.monitor(lv.pid)

    # Elixir prints a crashed process's state only at the :debug level.
    previous_level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: previous_level) end)

    log =
      capture_log([level: :debug], fn ->
        :sys.terminate(lv.pid, :forced_failure)
        assert_receive {:DOWN, ^ref, :process, _pid, :forced_failure}
      end)

    assert log =~ "forced_failure"
    refute log =~ token
  end

  test "AC-02: a reset disconnects the admin's open, signed-in pages", %{
    conn: conn,
    admin: admin,
    token: token
  } do
    # A signed-in browser of this admin: its session names the topic its sockets join.
    signed_in = conn |> log_in_admin(admin) |> get(~p"/admin/settings")
    topic = get_session(signed_in, :live_socket_id)
    assert topic == "admins_sessions:#{admin.id}"
    ForkaWeb.Endpoint.subscribe(topic)

    {:ok, lv, _html} = live(build_conn(), ~p"/admin/reset_password/#{token}")

    lv
    |> form("#reset_password_form",
      admin: %{
        "password" => "new valid password",
        "password_confirmation" => "new valid password"
      }
    )
    |> render_submit()

    assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, event: "disconnect"}
  end
end
