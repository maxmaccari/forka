defmodule ForkaWeb.ParameterFilteringTest do
  use ForkaWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Forka.TestHelpers

  alias Forka.Backoffice
  alias Forka.Players

  test "Phoenix.Logger filters email alongside password and token while keeping non-sensitive params" do
    filtered =
      Phoenix.Logger.filter_values(%{
        "email" => "direct@example.com",
        "password" => "TopSecret123!",
        "token" => "reset-tok-123",
        "player" => %{
          "email" => "player@example.com",
          "password" => "Secret123!",
          "current_password" => "OldSecret123!"
        },
        "admin" => %{"email" => "admin@example.com"},
        "locale" => "pt_BR"
      })

    assert filtered["email"] == "[FILTERED]"
    assert filtered["password"] == "[FILTERED]"
    assert filtered["token"] == "[FILTERED]"
    assert filtered["player"]["email"] == "[FILTERED]"
    assert filtered["player"]["password"] == "[FILTERED]"
    assert filtered["player"]["current_password"] == "[FILTERED]"
    assert filtered["admin"]["email"] == "[FILTERED]"
    assert filtered["locale"] == "pt_BR"
  end

  test "reset fallback chain logs no line containing the reset token while keeping other request logging",
       %{
         conn: conn
       } do
    player = insert(:player)

    token =
      extract_token_from_email(fn url ->
        Players.deliver_player_reset_password_instructions(player, url)
      end)

    previous_level = Logger.level()
    Logger.configure(level: :debug)

    {{{initial_conn, post_conn, redirect_conn}, log}, {other_conn, other_log}} =
      try do
        chain =
          with_log([level: :debug], fn ->
            initial_conn = get(conn, ~p"/players/reset_password/#{token}")
            doc = initial_conn |> html_response(200) |> LazyHTML.from_document()
            form_el = LazyHTML.query(doc, "form#reset_password_form")

            [action] = LazyHTML.attribute(form_el, "action")

            [hidden_token] =
              LazyHTML.attribute(LazyHTML.query(form_el, ~s|input[name="token"]|), "value")

            params = %{
              "token" => hidden_token,
              "player" => %{
                "password" => "NovaSenhaSemJs123!",
                "password_confirmation" => "NovaSenhaSemJs123!"
              }
            }

            post_conn = post(recycle(initial_conn), action, params)
            redirect_path = redirected_to(post_conn)
            redirect_conn = get(recycle(post_conn), redirect_path)

            {initial_conn, post_conn, redirect_conn}
          end)

        other =
          with_log([level: :info], fn ->
            get(build_conn(), ~p"/players/reset_password")
          end)

        {chain, other}
      after
        Logger.configure(level: previous_level)
      end

    assert html_response(initial_conn, 200) =~ "Redefinir senha"
    assert redirected_to(post_conn) == ~p"/players/reset_password/#{token}"

    assert html_response(redirect_conn, 200) =~
             "A ação não foi concluída. É preciso ter JavaScript — ative-o ou aguarde a página carregar e tente novamente."

    assert Players.get_player_by_reset_password_token(token).id == player.id
    assert Players.get_player_by_email_and_password(player.email, player.password)
    refute Players.get_player_by_email_and_password(player.email, "NovaSenhaSemJs123!")

    assert log =~ "POST /players/reset_password"
    assert log =~ ~s("token" => "[FILTERED]")
    refute log =~ token
    refute log =~ "NovaSenhaSemJs123!"

    assert html_response(other_conn, 200) =~ "Esqueceu a senha?"
    assert other_log =~ "GET /players/reset_password"
    assert other_log =~ "Sent 200 in"
  end

  test "AC-07: email-change links for players and admins write no token to the logs", %{
    conn: conn
  } do
    player = insert(:player)

    player_token =
      extract_token_from_email(fn url ->
        Players.deliver_player_update_email_instructions(
          %{player | email: "jogadora.nova@example.com"},
          player.email,
          url
        )
      end)

    admin = insert(:admin)

    admin_token =
      extract_token_from_email(fn url ->
        Backoffice.deliver_admin_update_email_instructions(
          %{admin | email: "admin.new@example.com"},
          admin.email,
          url
        )
      end)

    previous_level = Logger.level()
    Logger.configure(level: :debug)

    log =
      try do
        capture_log([level: :debug], fn ->
          conn
          |> log_in_player(player)
          |> get(~p"/players/settings/confirm_email/#{player_token}")

          build_conn()
          |> log_in_admin(admin)
          |> get(~p"/admin/settings/confirm_email/#{admin_token}")
        end)
      after
        Logger.configure(level: previous_level)
      end

    assert log =~ ~s("token" => "[FILTERED]")
    refute log =~ player_token
    refute log =~ admin_token
  end

  test "AC-07: the admin reset link writes no token to the logs", %{conn: conn} do
    admin = insert(:admin)

    token =
      extract_token_from_email(fn url ->
        Backoffice.deliver_admin_reset_password_instructions(admin, url)
      end)

    previous_level = Logger.level()
    Logger.configure(level: :debug)

    log =
      try do
        capture_log([level: :debug], fn ->
          conn |> get(~p"/admin/reset_password/#{token}") |> html_response(200)
        end)
      after
        Logger.configure(level: previous_level)
      end

    assert log =~ ~s("token" => "[FILTERED]")
    refute log =~ token
  end
end
