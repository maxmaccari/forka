defmodule Forka.Players.PlayerGettextTest do
  use ExUnit.Case, async: true

  @pot Path.expand("../../../priv/gettext/errors.pot", __DIR__)

  @messages [
    "must have the @ sign and no spaces",
    "only letters, numbers, and underscores allowed",
    "did not change",
    "does not match password",
    "is not valid"
  ]

  describe "error messages marked for extraction" do
    for message <- @messages do
      test "errors.pot lists #{inspect(message)} from Forka.Players.Player" do
        pot = File.read!(@pot)

        assert pot =~
                 ~r/#: lib\/forka\/players\/player\.ex:\d+\n#, [^\n]*\nmsgid "#{Regex.escape(unquote(message))}"/
      end
    end
  end
end
