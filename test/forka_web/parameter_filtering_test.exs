defmodule ForkaWeb.ParameterFilteringTest do
  use ExUnit.Case, async: true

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
end
