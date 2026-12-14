defmodule Forka.Players.PlayerGettextTest do
  use ExUnit.Case, async: true

  alias Forka.Players.Player

  @pot Path.expand("../../../priv/gettext/errors.pot", __DIR__)
  @opts [validate_email: false, validate_username: false, hash_password: false]

  defp errors(changeset), do: Enum.map(changeset.errors, fn {_field, {msg, _}} -> msg end)

  defp player_error_cases do
    unchanged = %Player{email: "a@example.com"}
    password = Player.validate_current_password(Ecto.Changeset.change(%Player{}), "x")

    [
      Player.registration_changeset(%Player{}, %{email: "a b", username: "bad name!"}, @opts),
      Player.registration_changeset(
        %Player{},
        %{email: "a@deleted.invalid", username: "valid_name"},
        @opts
      ),
      Player.email_changeset(unchanged, %{email: "a@example.com"}, @opts),
      Player.password_changeset(
        %Player{},
        %{password: "valid password 1", password_confirmation: "other"},
        @opts
      ),
      password
    ]
  end

  test "every Player error message for these cases is a msgid in errors.pot" do
    pot = File.read!(@pot)
    messages = player_error_cases() |> Enum.flat_map(&errors/1) |> Enum.uniq()
    # "can't be blank" is Ecto's own message, not one Player defines.
    messages = List.delete(messages, "can't be blank")

    assert Enum.sort(messages) ==
             Enum.sort(ForkaWeb.CoreComponents.player_error_messages())

    for message <- messages do
      assert pot =~ ~s(msgid "#{message}"), "#{message} is missing from errors.pot"
    end
  end
end
