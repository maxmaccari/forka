defmodule ForkaWeb.AdminConfirmationInstructionsLiveTest do
  use ForkaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Forka.Backoffice
  alias Forka.Repo

  setup do
    %{admin: insert(:admin)}
  end

  describe "Resend confirmation" do
    test "renders the resend confirmation page", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/admin/confirm")
      assert html =~ "Resend confirmation instructions"
    end

    test "MAX-58: resend form emits POST action, CSRF token, and live fallback marker", %{
      conn: conn
    } do
      {:ok, lv, _html} = live(conn, ~p"/admin/confirm")

      assert has_element?(
               lv,
               ~s|form#resend_confirmation_form[method="post"][action="/admin/confirm"][data-live-fallback] input[name="_csrf_token"]|
             )
    end

    test "sends a new confirmation token", %{conn: conn, admin: admin} do
      {:ok, lv, _html} = live(conn, ~p"/admin/confirm")

      {:ok, conn} =
        lv
        |> form("#resend_confirmation_form", admin: %{email: admin.email})
        |> render_submit()
        |> follow_redirect(conn, ~p"/")

      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~
               "If your email is in our system"

      assert Repo.get_by!(Backoffice.AdminToken, admin_id: admin.id).context == "confirm"
    end

    test "does not send confirmation token if admin is confirmed", %{conn: conn, admin: admin} do
      Repo.update!(Backoffice.Admin.confirm_changeset(admin))

      {:ok, lv, _html} = live(conn, ~p"/admin/confirm")

      {:ok, conn} =
        lv
        |> form("#resend_confirmation_form", admin: %{email: admin.email})
        |> render_submit()
        |> follow_redirect(conn, ~p"/")

      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~
               "If your email is in our system"

      refute Repo.get_by(Backoffice.AdminToken, admin_id: admin.id)
    end

    test "does not send confirmation token if email is invalid", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/admin/confirm")

      {:ok, conn} =
        lv
        |> form("#resend_confirmation_form", admin: %{email: "unknown@example.com"})
        |> render_submit()
        |> follow_redirect(conn, ~p"/")

      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~
               "If your email is in our system"

      assert Repo.all(Backoffice.AdminToken) == []
    end
  end
end
