defmodule ForkaWeb.AdminForgotPasswordLiveTest do
  use ForkaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Forka.Backoffice.AdminToken
  alias Forka.Repo

  @sent_message "If your email is in our system, you will receive a link to reset your password shortly."

  test "renders the page with a form that also works without JavaScript", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/admin/reset_password")

    assert page_title(lv) =~ "Forgot password"
    assert has_element?(lv, "h1", "Forgot your password?")

    assert has_element?(
             lv,
             ~s|form#reset_password_form[method="post"][action="/admin/reset_password"][phx-submit="send_email"]|
           )

    assert has_element?(lv, "label", "Email")
    assert has_element?(lv, ~s|a[href="/admin/log_in"]|, "Back to log in")
  end

  test "redirects if already logged in", %{conn: conn} do
    result =
      conn
      |> log_in_admin(insert(:admin))
      |> live(~p"/admin/reset_password")
      |> follow_redirect(conn, "/admin")

    assert {:ok, _conn} = result
  end

  test "AC-02: a known email gets the English reset email and the neutral message", %{
    conn: conn
  } do
    admin = insert(:admin, email: "ana@example.com")
    {:ok, lv, _html} = live(conn, ~p"/admin/reset_password")

    {:ok, conn} =
      lv
      |> form("#reset_password_form", admin: %{"email" => "ana@example.com"})
      |> render_submit()
      |> follow_redirect(conn, ~p"/admin/log_in")

    assert Phoenix.Flash.get(conn.assigns.flash, :info) == @sent_message
    assert Repo.get_by!(AdminToken, admin_id: admin.id).context == "reset_password"

    assert_receive {:email,
                    %{to: [{"", "ana@example.com"}], subject: "Reset your Forka admin password"}}
  end

  test "EDGE-01: an unknown email gets the same message and no email", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/admin/reset_password")

    {:ok, conn} =
      lv
      |> form("#reset_password_form", admin: %{"email" => "nobody@example.com"})
      |> render_submit()
      |> follow_redirect(conn, ~p"/admin/log_in")

    assert Phoenix.Flash.get(conn.assigns.flash, :info) == @sent_message
    assert Repo.all(AdminToken) == []
    refute_received {:email, _}
  end
end
