defmodule ForkaWeb.LiveFormFallbackControllerTest do
  use ForkaWeb.ConnCase, async: true

  import Forka.TestHelpers
  import Swoosh.TestAssertions

  alias Forka.Backoffice
  alias Forka.Backoffice.AdminToken
  alias Forka.Players
  alias Forka.Players.PlayerToken
  alias Forka.Repo

  @pt_br_message "A ação não foi concluída. É preciso ter JavaScript — ative-o ou aguarde a página carregar e tente novamente."
  @en_message "Action not completed. JavaScript is needed — enable it or wait for the page to load and try again."

  describe "POST /players/reset_password with token" do
    test "DW-01/DW-04: redirects back to token link with pt-BR error without changing password or consuming token",
         %{conn: conn} do
      player = insert(:player)

      token =
        extract_token_from_email(fn url ->
          Players.deliver_player_reset_password_instructions(player, url)
        end)

      conn =
        post(conn, ~p"/players/reset_password", %{
          "token" => token,
          "player" => %{
            "password" => "NovaSenhaNaoSalva123!",
            "password_confirmation" => "NovaSenhaNaoSalva123!"
          }
        })

      assert redirected_to(conn) == ~p"/players/reset_password/#{token}"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == @pt_br_message
      assert Players.get_player_by_email_and_password(player.email, player.password)
      refute Players.get_player_by_email_and_password(player.email, "NovaSenhaNaoSalva123!")
      assert Players.get_player_by_reset_password_token(token).id == player.id
    end

    test "encodes untrusted token into a local reset path rather than allowing an open redirect",
         %{conn: conn} do
      conn =
        post(conn, ~p"/players/reset_password", %{
          "token" => "//evil.com",
          "player" => %{"password" => "NovaSenhaNaoSalva123!"}
        })

      assert redirected_to(conn) == "/players/reset_password/%2F%2Fevil.com"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == @pt_br_message
    end

    test "ignores empty token and redirects to /players/reset_password", %{conn: conn} do
      conn =
        post(conn, ~p"/players/reset_password", %{
          "token" => "",
          "player" => %{"password" => "NovaSenhaNaoSalva123!"}
        })

      assert redirected_to(conn) == ~p"/players/reset_password"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == @pt_br_message
    end

    test "redirects authenticated player to home without hitting fallback", %{conn: conn} do
      player = insert(:player)

      conn =
        conn
        |> log_in_player(player)
        |> post(~p"/players/reset_password", %{
          "token" => "some-token",
          "player" => %{"password" => "NovaSenhaNaoSalva123!"}
        })

      assert redirected_to(conn) == ~p"/"
      assert is_nil(Phoenix.Flash.get(conn.assigns.flash, :error))
    end
  end

  describe "POST /players/reset_password" do
    test "DW-03/DW-04: redirects back with pt-BR error without creating token or sending email",
         %{conn: conn} do
      player = insert(:player)

      conn =
        post(conn, ~p"/players/reset_password", %{
          "player" => %{"email" => player.email}
        })

      assert redirected_to(conn) == ~p"/players/reset_password"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == @pt_br_message
      assert Repo.all(PlayerToken) == []
      refute_email_sent()
    end

    test "redirects authenticated player to home", %{conn: conn} do
      player = insert(:player)

      conn =
        conn
        |> log_in_player(player)
        |> post(~p"/players/reset_password", %{"player" => %{"email" => player.email}})

      assert redirected_to(conn) == ~p"/"
    end
  end

  describe "POST /players/settings" do
    test "DW-02/DW-04: redirects authenticated player back with pt-BR error without changing email",
         %{conn: conn} do
      player = insert(:player)

      conn =
        conn
        |> log_in_player(player)
        |> post(~p"/players/settings", %{
          "current_password" => player.password,
          "player" => %{"email" => "novo-email@example.com"}
        })

      assert redirected_to(conn) == ~p"/players/settings"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == @pt_br_message
      assert Players.get_player_by_email(player.email)
      refute Players.get_player_by_email("novo-email@example.com")
      refute_email_sent()
    end

    test "redirects unauthenticated request to player login", %{conn: conn} do
      conn =
        post(conn, ~p"/players/settings", %{
          "current_password" => "secret",
          "player" => %{"email" => "novo-email@example.com"}
        })

      assert redirected_to(conn) == ~p"/players/log_in"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "Você precisa entrar para acessar esta página."
    end
  end

  describe "POST /players/confirm" do
    test "DW-03/DW-04: redirects back with pt-BR error, preserves safe return_to, and sends no email",
         %{conn: conn} do
      player = insert(:player)
      return_to = "/rooms/#{Ecto.UUID.generate()}/join"

      conn =
        post(conn, ~p"/players/confirm?return_to=#{return_to}", %{
          "player" => %{"email" => player.email}
        })

      assert redirected_to(conn) == ~p"/players/confirm?return_to=#{return_to}"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == @pt_br_message
      assert Repo.all(PlayerToken) == []
      refute_email_sent()
    end

    test "DW-03/DW-04: drops unsafe return_to and redirects to /players/confirm", %{conn: conn} do
      conn =
        post(conn, ~p"/players/confirm?return_to=//evil.com", %{
          "player" => %{"email" => "nobody@example.com"}
        })

      assert redirected_to(conn) == ~p"/players/confirm"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == @pt_br_message
      refute_email_sent()
    end
  end

  describe "POST /admin/confirm" do
    test "DW-03/DW-04: redirects back with English error without creating token or sending email",
         %{conn: conn} do
      admin = insert(:admin)

      conn =
        post(conn, ~p"/admin/confirm", %{
          "admin" => %{"email" => admin.email}
        })

      assert redirected_to(conn) == ~p"/admin/confirm"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == @en_message
      assert Repo.all(AdminToken) == []
      refute_email_sent()
    end
  end

  describe "POST /admin/settings" do
    test "DW-02/DW-04: redirects authenticated admin back with English error without changing email",
         %{conn: conn} do
      admin = insert(:admin)

      conn =
        conn
        |> log_in_admin(admin)
        |> post(~p"/admin/settings", %{
          "current_password" => admin.password,
          "admin" => %{"email" => "new-admin@example.com"}
        })

      assert redirected_to(conn) == ~p"/admin/settings"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == @en_message
      assert Backoffice.get_admin_by_email(admin.email)
      refute Backoffice.get_admin_by_email("new-admin@example.com")
      refute_email_sent()
    end

    test "redirects unauthenticated request to admin login", %{conn: conn} do
      conn =
        post(conn, ~p"/admin/settings", %{
          "current_password" => "secret",
          "admin" => %{"email" => "new-admin@example.com"}
        })

      assert redirected_to(conn) == ~p"/admin/log_in"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               "You must log in to access this page."
    end
  end
end
