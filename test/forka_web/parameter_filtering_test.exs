defmodule ForkaWeb.ParameterFilteringTest do
  use ForkaWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Forka.TestHelpers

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

  test "F-01: JavaScript-off reset POST adds no endpoint log line containing the reset token", %{
    conn: conn
  } do
    player = insert(:player)

    token =
      extract_token_from_email(fn url ->
        Players.deliver_player_reset_password_instructions(player, url)
      end)

    page_conn = get(conn, ~p"/players/reset_password/#{token}")
    doc = page_conn |> html_response(200) |> LazyHTML.from_document()
    form_el = LazyHTML.query(doc, "form#reset_password_form")

    [action] = LazyHTML.attribute(form_el, "action")
    token_inputs = LazyHTML.query(form_el, ~s|input[name="token"]|)

    params = %{
      "player" => %{
        "password" => "NovaSenhaSemJs123!",
        "password_confirmation" => "NovaSenhaSemJs123!"
      }
    }

    params =
      case LazyHTML.attribute(token_inputs, "value") do
        [hidden_token] -> Map.put(params, "token", hidden_token)
        [] -> params
      end

    previous_level = Logger.level()
    Logger.configure(level: :debug)

    on_exit(fn ->
      Logger.configure(level: previous_level)
    end)

    {post_conn, log} =
      with_log([level: :debug], fn ->
        post(recycle(page_conn), action, params)
      end)

    assert redirected_to(post_conn) == ~p"/players/reset_password/#{token}"
    assert log =~ "POST /players/reset_password"
    assert log =~ ~s("token" => "[FILTERED]")
    refute log =~ token
    refute log =~ "NovaSenhaSemJs123!"
  end
end
