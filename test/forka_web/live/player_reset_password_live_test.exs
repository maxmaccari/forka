defmodule ForkaWeb.PlayerResetPasswordLiveTest do
  # async: false: the crash test lowers the global Logger level to :debug.
  use ForkaWeb.ConnCase, async: false

  import Ecto.Query
  import ExUnit.CaptureLog
  import Forka.TestHelpers
  import Phoenix.LiveViewTest

  alias Forka.Players
  alias Forka.Players.PlayerToken
  alias Forka.Repo

  setup do
    player = insert(:player)

    token =
      extract_token_from_email(fn url ->
        Players.deliver_player_reset_password_instructions(player, url)
      end)

    %{token: token, player: player}
  end

  describe "Reset password page" do
    test "renders reset password page in player shell with pt-BR copy", %{
      conn: conn,
      token: token
    } do
      {:ok, lv, html} = live(conn, ~p"/players/reset_password/#{token}")

      assert page_title(lv) =~ "Redefinir senha"
      assert has_element?(lv, "#reset-password-card")
      assert has_element?(lv, "#reset_password_form")
      refute has_element?(lv, ~s|#reset_password_form [role="alert"]|)
      assert html =~ "Redefinir senha"
    end

    test "reset form posts to /players/reset_password with hidden token and only binds LiveView events when connected",
         %{
           conn: conn,
           token: token
         } do
      disconnected_doc =
        conn
        |> get(~p"/players/reset_password/#{token}")
        |> html_response(200)
        |> LazyHTML.from_document()

      disconnected_form =
        LazyHTML.query(
          disconnected_doc,
          ~s|form#reset_password_form[method="post"][action="/players/reset_password"]|
        )

      assert Enum.count(disconnected_form) == 1
      assert LazyHTML.attribute(disconnected_form, "phx-submit") == []
      assert LazyHTML.attribute(disconnected_form, "phx-change") == []

      assert Enum.count(
               LazyHTML.query(disconnected_form, ~s|input[type="hidden"][name="_csrf_token"]|)
             ) == 1

      assert LazyHTML.attribute(
               LazyHTML.query(disconnected_form, ~s|input[type="hidden"][name="token"]|),
               "value"
             ) == [token]

      {:ok, lv, _html} = live(conn, ~p"/players/reset_password/#{token}")

      assert has_element?(
               lv,
               ~s|form#reset_password_form[method="post"][action="/players/reset_password"][phx-submit="reset_password"][phx-change="validate"] input[name="_csrf_token"]|
             )

      # Once connected, the socket submits; the token stays out of every socket event.
      refute has_element?(lv, ~s|form#reset_password_form input[name="token"]|)
    end

    test "does not render reset password with invalid token", %{conn: conn} do
      {:error, {:redirect, to}} = live(conn, ~p"/players/reset_password/invalid")

      assert to == %{
               flash: %{"error" => "O link para redefinir a senha é inválido ou expirou."},
               to: ~p"/players/reset_password"
             }
    end

    test "redirects expired reset link to request-a-new-link page with pt-BR error", %{
      conn: conn,
      player: player,
      token: token
    } do
      past = DateTime.utc_now() |> DateTime.add(-2, :day) |> DateTime.truncate(:second)

      {1, _} =
        from(t in PlayerToken,
          where: t.player_id == ^player.id and t.context == "reset_password"
        )
        |> Repo.update_all(set: [inserted_at: past])

      {:error, {:redirect, to}} = live(conn, ~p"/players/reset_password/#{token}")

      assert to == %{
               flash: %{"error" => "O link para redefinir a senha é inválido ou expirou."},
               to: ~p"/players/reset_password"
             }
    end

    test "redirects already-used reset link to request-a-new-link page with pt-BR error",
         %{
           conn: conn,
           token: token
         } do
      {:ok, _player} =
        Players.reset_player_password(token, %{
          password: "new valid password",
          password_confirmation: "new valid password"
        })

      {:error, {:redirect, to}} = live(conn, ~p"/players/reset_password/#{token}")

      assert to == %{
               flash: %{"error" => "O link para redefinir a senha é inválido ou expirou."},
               to: ~p"/players/reset_password"
             }
    end

    test "does not show form alert or untouched confirmation error while typing password",
         %{conn: conn, token: token} do
      {:ok, lv, _html} = live(conn, ~p"/players/reset_password/#{token}")

      result =
        lv
        |> element("#reset_password_form")
        |> render_change(%{
          "_target" => ["player", "password"],
          "player" => %{
            "password" => "new valid password",
            "password_confirmation" => "",
            "_unused_password_confirmation" => ""
          }
        })

      refute has_element?(lv, ~s|#reset_password_form [role="alert"]|)
      refute result =~ "não confere com a senha"
    end

    test "renders pt-BR field validation errors without form alert during live validation",
         %{conn: conn, token: token} do
      {:ok, lv, _html} = live(conn, ~p"/players/reset_password/#{token}")

      result =
        lv
        |> element("#reset_password_form")
        |> render_change(
          player: %{"password" => "secret12", "password_confirmation" => "secret123456"}
        )

      refute has_element?(lv, ~s|#reset_password_form [role="alert"]|)

      assert has_element?(
               lv,
               ~s|input#player_password[aria-invalid="true"][aria-describedby="player_password-feedback"]|
             )

      assert result =~ "deve ter no mínimo 12 caracteres"
      assert result =~ "não confere com a senha"
    end
  end

  describe "Reset Password" do
    test "resets password once", %{conn: conn, token: token, player: player} do
      {:ok, lv, _html} = live(conn, ~p"/players/reset_password/#{token}")

      {:ok, conn} =
        lv
        |> form("#reset_password_form",
          player: %{
            "password" => "new valid password",
            "password_confirmation" => "new valid password"
          }
        )
        |> render_submit()
        |> follow_redirect(conn, ~p"/players/log_in")

      refute get_session(conn, :player_token)
      assert Phoenix.Flash.get(conn.assigns.flash, :info) == "Senha redefinida com sucesso!"
      assert Players.get_player_by_email_and_password(player.email, "new valid password")
    end

    test "disconnects open sessions when resetting password", %{
      conn: conn,
      player: player,
      token: token
    } do
      topic = "players_sessions:#{player.id}"
      ForkaWeb.Endpoint.subscribe(topic)

      {:ok, lv, _html} = live(conn, ~p"/players/reset_password/#{token}")

      {:ok, _conn} =
        lv
        |> form("#reset_password_form",
          player: %{
            "password" => "new valid password",
            "password_confirmation" => "new valid password"
          }
        )
        |> render_submit()
        |> follow_redirect(conn, ~p"/players/log_in")

      assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, event: "disconnect"}
    end

    test "shows scoped form alert and pt-BR errors on invalid submit", %{
      conn: conn,
      token: token
    } do
      {:ok, lv, _html} = live(conn, ~p"/players/reset_password/#{token}")

      result =
        lv
        |> form("#reset_password_form",
          player: %{
            "password" => "too short",
            "password_confirmation" => "does not match"
          }
        )
        |> render_submit()

      assert has_element?(
               lv,
               ~s|#reset_password_form [role="alert"]|,
               "Revise os campos abaixo para continuar."
             )

      assert result =~ "Redefinir senha"
      assert result =~ "deve ter no mínimo 12 caracteres"
      assert result =~ "não confere com a senha"
    end

    test "keeps reserved alert region mounted across empty, failed submit, and valid live edit",
         %{conn: conn, token: token} do
      {:ok, lv, _html} = live(conn, ~p"/players/reset_password/#{token}")

      assert has_element?(lv, "#reset_password_form-alert")
      refute has_element?(lv, "#reset_password_form-alert[role]")
      refute has_element?(lv, ~s|#reset_password_form-alert [role="alert"]|)

      lv
      |> form("#reset_password_form",
        player: %{
          "password" => "too short",
          "password_confirmation" => "does not match"
        }
      )
      |> render_submit()

      assert has_element?(
               lv,
               ~s|#reset_password_form-alert [role="alert"]|,
               "Revise os campos abaixo para continuar."
             )

      lv
      |> element("#reset_password_form")
      |> render_change(
        player: %{
          "password" => "new valid password",
          "password_confirmation" => "new valid password"
        }
      )

      assert has_element?(lv, "#reset_password_form-alert")
      refute has_element?(lv, ~s|#reset_password_form-alert [role="alert"]|)
    end

    test "redirects to request-a-new-link page and keeps password when open form's link expired before submit",
         %{conn: conn, player: player, token: token} do
      {:ok, lv, _html} = live(conn, ~p"/players/reset_password/#{token}")

      past = DateTime.utc_now() |> DateTime.add(-2, :day) |> DateTime.truncate(:second)

      {1, _} =
        from(t in PlayerToken,
          where: t.player_id == ^player.id and t.context == "reset_password"
        )
        |> Repo.update_all(set: [inserted_at: past])

      {:ok, redirect_conn} =
        lv
        |> form("#reset_password_form",
          player: %{
            "password" => "new valid password",
            "password_confirmation" => "new valid password"
          }
        )
        |> render_submit()
        |> follow_redirect(conn, ~p"/players/reset_password")

      assert Phoenix.Flash.get(redirect_conn.assigns.flash, :error) ==
               "O link para redefinir a senha é inválido ou expirou."

      assert html_response(redirect_conn, 200) =~ "Esqueceu a senha?"
      assert Players.get_player_by_email_and_password(player.email, player.password)
      refute Players.get_player_by_email_and_password(player.email, "new valid password")
    end

    test "redirects to request-a-new-link page and keeps password when open form's link was already used in another tab",
         %{conn: conn, player: player, token: token} do
      {:ok, first_lv, _html} = live(conn, ~p"/players/reset_password/#{token}")
      {:ok, second_lv, _html} = live(conn, ~p"/players/reset_password/#{token}")

      {:ok, _log_in_conn} =
        second_lv
        |> form("#reset_password_form",
          player: %{
            "password" => "first tab password",
            "password_confirmation" => "first tab password"
          }
        )
        |> render_submit()
        |> follow_redirect(conn, ~p"/players/log_in")

      {:ok, redirect_conn} =
        first_lv
        |> form("#reset_password_form",
          player: %{
            "password" => "second tab password",
            "password_confirmation" => "second tab password"
          }
        )
        |> render_submit()
        |> follow_redirect(conn, ~p"/players/reset_password")

      assert Phoenix.Flash.get(redirect_conn.assigns.flash, :error) ==
               "O link para redefinir a senha é inválido ou expirou."

      assert html_response(redirect_conn, 200) =~ "Esqueceu a senha?"
      assert Players.get_player_by_email_and_password(player.email, "first tab password")
      refute Players.get_player_by_email_and_password(player.email, "second tab password")
    end

    test "invalid fields on a still-valid link keep form errors and do not consume the token",
         %{conn: conn, player: player, token: token} do
      {:ok, lv, _html} = live(conn, ~p"/players/reset_password/#{token}")

      result =
        lv
        |> form("#reset_password_form",
          player: %{
            "password" => "too short",
            "password_confirmation" => "does not match"
          }
        )
        |> render_submit()

      assert has_element?(
               lv,
               ~s|#reset_password_form [role="alert"]|,
               "Revise os campos abaixo para continuar."
             )

      assert result =~ "deve ter no mínimo 12 caracteres"
      assert result =~ "não confere com a senha"
      assert Players.get_player_by_reset_password_token(token).id == player.id

      {:ok, log_in_conn} =
        lv
        |> form("#reset_password_form",
          player: %{
            "password" => "new valid password",
            "password_confirmation" => "new valid password"
          }
        )
        |> render_submit()
        |> follow_redirect(conn, ~p"/players/log_in")

      assert Phoenix.Flash.get(log_in_conn.assigns.flash, :info) ==
               "Senha redefinida com sucesso!"

      assert Players.get_player_by_email_and_password(player.email, "new valid password")
    end
  end

  describe "Reset password navigation" do
    test "redirects to login page when Entrar link is clicked", %{conn: conn, token: token} do
      {:ok, lv, _html} = live(conn, ~p"/players/reset_password/#{token}")

      {:ok, _login_live, login_html} =
        lv
        |> element("main a", "Entrar")
        |> render_click()
        |> follow_redirect(conn, ~p"/players/log_in")

      assert login_html =~ "Entrar na sua conta"
    end

    test "redirects to registration page when Criar conta link is clicked", %{
      conn: conn,
      token: token
    } do
      {:ok, lv, _html} = live(conn, ~p"/players/reset_password/#{token}")

      {:ok, _register_live, register_html} =
        lv
        |> element("main a", "Criar conta")
        |> render_click()
        |> follow_redirect(conn, ~p"/players/register")

      assert register_html =~ "Criar conta"
    end
  end

  test "AC-07: a forged event leaves the page alive and writes no token to the logs", %{
    conn: conn,
    token: token
  } do
    {:ok, lv, _html} = live(conn, ~p"/players/reset_password/#{token}")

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
    {:ok, lv, _html} = live(conn, ~p"/players/reset_password/#{token}")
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

    # The report is there (it prints the state), and the token is not in it.
    assert log =~ "forced_failure"
    refute log =~ token
  end
end
