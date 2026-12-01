defmodule ForkaWeb.PlayerConfirmationInstructionsLiveTest do
  use ForkaWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias Forka.Players
  alias Forka.Repo

  setup do
    %{player: insert(:player)}
  end

  describe "Resend confirmation" do
    test "REQ-06: renders resend confirmation page in player shell with accessible label and pt-BR copy",
         %{conn: conn} do
      {:ok, lv, html} = live(conn, ~p"/players/confirm")

      assert page_title(lv) =~ "Reenviar confirmação"
      assert has_element?(lv, "#resend-confirmation-card")
      assert has_element?(lv, "#resend_confirmation_form")
      assert has_element?(lv, "label", "E-mail")
      assert html =~ "Reenviar instruções de confirmação"
      assert html =~ "Criar conta"
      assert html =~ "Entrar"
    end

    test "MAX-58: resend form emits POST action with safe return_to and only binds phx-submit when connected",
         %{conn: conn} do
      return_to = "/rooms/#{Ecto.UUID.generate()}/join"
      safe_action = "/players/confirm?return_to=#{URI.encode_www_form(return_to)}"

      disconnected_doc =
        conn
        |> get(~p"/players/confirm?return_to=#{return_to}")
        |> html_response(200)
        |> LazyHTML.from_document()

      disconnected_form =
        LazyHTML.query(
          disconnected_doc,
          ~s|form#resend_confirmation_form[method="post"][action="#{safe_action}"]|
        )

      assert Enum.count(disconnected_form) == 1
      assert LazyHTML.attribute(disconnected_form, "phx-submit") == []

      assert Enum.count(
               LazyHTML.query(disconnected_form, ~s|input[type="hidden"][name="_csrf_token"]|)
             ) == 1

      {:ok, lv, _html} = live(conn, ~p"/players/confirm?return_to=#{return_to}")

      assert has_element?(
               lv,
               ~s|form#resend_confirmation_form[method="post"][action="#{safe_action}"][phx-submit="send_instructions"] input[name="_csrf_token"]|
             )

      {:ok, lv_unsafe, _html} = live(conn, ~p"/players/confirm?return_to=//evil.com")

      assert has_element?(
               lv_unsafe,
               ~s|form#resend_confirmation_form[method="post"][action="/players/confirm"][phx-submit="send_instructions"] input[name="_csrf_token"]|
             )
    end

    test "sends a new confirmation token", %{conn: conn, player: player} do
      {:ok, lv, _html} = live(conn, ~p"/players/confirm")

      {:ok, conn} =
        lv
        |> form("#resend_confirmation_form", player: %{email: player.email})
        |> render_submit()
        |> follow_redirect(conn, ~p"/")

      assert Phoenix.Flash.get(conn.assigns.flash, :info) ==
               "Se este e-mail estiver cadastrado e ainda não confirmado, você receberá as instruções em instantes."

      assert Repo.get_by!(Players.PlayerToken, player_id: player.id).context == "confirm"
    end

    test "does not send confirmation token if player is confirmed", %{conn: conn, player: player} do
      Repo.update!(Players.Player.confirm_changeset(player))

      {:ok, lv, _html} = live(conn, ~p"/players/confirm")

      {:ok, conn} =
        lv
        |> form("#resend_confirmation_form", player: %{email: player.email})
        |> render_submit()
        |> follow_redirect(conn, ~p"/")

      assert Phoenix.Flash.get(conn.assigns.flash, :info) ==
               "Se este e-mail estiver cadastrado e ainda não confirmado, você receberá as instruções em instantes."

      refute Repo.get_by(Players.PlayerToken, player_id: player.id)
    end

    test "does not send confirmation token if email is invalid", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/players/confirm")

      {:ok, conn} =
        lv
        |> form("#resend_confirmation_form", player: %{email: "unknown@example.com"})
        |> render_submit()
        |> follow_redirect(conn, ~p"/")

      assert Phoenix.Flash.get(conn.assigns.flash, :info) ==
               "Se este e-mail estiver cadastrado e ainda não confirmado, você receberá as instruções em instantes."

      assert Repo.all(Players.PlayerToken) == []
    end
  end
end
