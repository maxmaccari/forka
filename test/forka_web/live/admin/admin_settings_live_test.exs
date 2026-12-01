defmodule ForkaWeb.Admin.AdminSettingsLiveTest do
  use ForkaWeb.ConnCase, async: true

  alias Forka.Backoffice
  import Phoenix.LiveViewTest
  import Forka.TestHelpers

  describe "Settings page" do
    test "renders settings page", %{conn: conn} do
      {:ok, _lv, html} =
        conn
        |> log_in_admin(insert(:admin))
        |> live(~p"/admin/settings")

      assert html =~ "Change Email"
      assert html =~ "Change Password"
    end

    test "MAX-58: email form emits POST action and only binds LiveView events when connected", %{
      conn: conn
    } do
      authed_conn = log_in_admin(conn, insert(:admin))

      disconnected_doc =
        authed_conn
        |> get(~p"/admin/settings")
        |> html_response(200)
        |> LazyHTML.from_document()

      disconnected_form =
        LazyHTML.query(
          disconnected_doc,
          ~s|form#email_form[method="post"][action="/admin/settings"]|
        )

      assert Enum.count(disconnected_form) == 1
      assert LazyHTML.attribute(disconnected_form, "phx-submit") == []
      assert LazyHTML.attribute(disconnected_form, "phx-change") == []

      assert Enum.count(
               LazyHTML.query(disconnected_form, ~s|input[type="hidden"][name="_csrf_token"]|)
             ) == 1

      {:ok, lv, _html} = live(authed_conn, ~p"/admin/settings")

      assert has_element?(
               lv,
               ~s|form#email_form[method="post"][action="/admin/settings"][phx-submit="update_email"][phx-change="validate_email"] input[name="_csrf_token"]|
             )
    end

    test "redirects if admin is not logged in", %{conn: conn} do
      assert {:error, redirect} = live(conn, ~p"/admin/settings")

      assert {:redirect, %{to: path, flash: flash}} = redirect
      assert path == ~p"/admin/log_in"
      assert %{"error" => "You must log in to access this page."} = flash
    end
  end

  describe "update email form" do
    setup %{conn: conn} do
      admin = insert(:admin)
      %{conn: log_in_admin(conn, admin), admin: admin, password: admin.password}
    end

    test "updates the admin email", %{conn: conn, password: password, admin: admin} do
      %{email: new_email} = params_for(:admin)

      {:ok, lv, _html} = live(conn, ~p"/admin/settings")

      result =
        lv
        |> form("#email_form", %{
          "current_password" => password,
          "admin" => %{"email" => new_email}
        })
        |> render_submit()

      assert result =~ "A link to confirm your email"
      assert Backoffice.get_admin_by_email(admin.email)
    end

    test "renders errors with invalid data (phx-change)", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/admin/settings")

      result =
        lv
        |> element("#email_form")
        |> render_change(%{
          "action" => "update_email",
          "current_password" => "invalid",
          "admin" => %{"email" => "with spaces"}
        })

      assert result =~ "Change Email"
      assert result =~ "must have the @ sign and no spaces"
    end

    test "renders errors with invalid data (phx-submit)", %{conn: conn, admin: admin} do
      {:ok, lv, _html} = live(conn, ~p"/admin/settings")

      result =
        lv
        |> form("#email_form", %{
          "current_password" => "invalid",
          "admin" => %{"email" => admin.email}
        })
        |> render_submit()

      assert result =~ "Change Email"
      assert result =~ "did not change"
      assert result =~ "is not valid"
    end
  end

  describe "update password form" do
    setup %{conn: conn} do
      admin = insert(:admin)
      %{conn: log_in_admin(conn, admin), admin: admin, password: admin.password}
    end

    test "updates the admin password", %{conn: conn, admin: admin, password: password} do
      %{password: new_password} = params_for(:admin)

      {:ok, lv, _html} = live(conn, ~p"/admin/settings")

      form =
        form(lv, "#password_form", %{
          "current_password" => password,
          "admin" => %{
            "email" => admin.email,
            "password" => new_password,
            "password_confirmation" => new_password
          }
        })

      render_submit(form)

      new_password_conn = follow_trigger_action(form, conn)

      assert redirected_to(new_password_conn) == ~p"/admin/settings"

      assert get_session(new_password_conn, :admin_token) != get_session(conn, :admin_token)

      assert Phoenix.Flash.get(new_password_conn.assigns.flash, :info) =~
               "Password updated successfully"

      assert Backoffice.get_admin_by_email_and_password(admin.email, new_password)
    end

    test "renders errors with invalid data (phx-change)", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/admin/settings")

      result =
        lv
        |> element("#password_form")
        |> render_change(%{
          "current_password" => "invalid",
          "admin" => %{
            "password" => "too short",
            "password_confirmation" => "does not match"
          }
        })

      assert result =~ "Change Password"
      assert result =~ "should be at least 12 character(s)"
      assert result =~ "does not match password"
    end

    test "renders errors with invalid data (phx-submit)", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/admin/settings")

      result =
        lv
        |> form("#password_form", %{
          "current_password" => "invalid",
          "admin" => %{
            "password" => "too short",
            "password_confirmation" => "does not match"
          }
        })
        |> render_submit()

      assert result =~ "Change Password"
      assert result =~ "should be at least 12 character(s)"
      assert result =~ "does not match password"
      assert result =~ "is not valid"
    end
  end

  describe "confirm email" do
    setup %{conn: conn} do
      admin = insert(:admin)
      %{email: email} = params_for(:admin)

      token =
        extract_token_from_email(fn url ->
          Backoffice.deliver_admin_update_email_instructions(
            %{admin | email: email},
            admin.email,
            url
          )
        end)

      %{conn: log_in_admin(conn, admin), token: token, email: email, admin: admin}
    end

    test "updates the admin email once", %{conn: conn, admin: admin, token: token, email: email} do
      {:error, redirect} = live(conn, ~p"/admin/settings/confirm_email/#{token}")

      assert {:live_redirect, %{to: path, flash: flash}} = redirect
      assert path == ~p"/admin/settings"
      assert %{"info" => message} = flash
      assert message == "Email changed successfully."
      refute Backoffice.get_admin_by_email(admin.email)
      assert Backoffice.get_admin_by_email(email)

      # use confirm token again
      {:error, redirect} = live(conn, ~p"/admin/settings/confirm_email/#{token}")
      assert {:live_redirect, %{to: path, flash: flash}} = redirect
      assert path == ~p"/admin/settings"
      assert %{"error" => message} = flash
      assert message == "Email change link is invalid or it has expired."
    end

    test "does not update email with invalid token", %{conn: conn, admin: admin} do
      {:error, redirect} = live(conn, ~p"/admin/settings/confirm_email/oops")
      assert {:live_redirect, %{to: path, flash: flash}} = redirect
      assert path == ~p"/admin/settings"
      assert %{"error" => message} = flash
      assert message == "Email change link is invalid or it has expired."
      assert Backoffice.get_admin_by_email(admin.email)
    end

    test "redirects if admin is not logged in", %{token: token} do
      conn = build_conn()
      {:error, redirect} = live(conn, ~p"/admin/settings/confirm_email/#{token}")
      assert {:redirect, %{to: path, flash: flash}} = redirect
      assert path == ~p"/admin/log_in"
      assert %{"error" => message} = flash
      assert message == "You must log in to access this page."
    end
  end
end
