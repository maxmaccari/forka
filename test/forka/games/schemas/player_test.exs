defmodule Forka.Games.Schemas.PlayerTest do
  use ExUnit.Case, async: true

  alias Forka.Games.Schemas.Player

  test "AC-G2: the Games participant is a plain value and maps no table" do
    Code.ensure_loaded!(Player)

    refute function_exported?(Player, :__schema__, 1)

    assert %Player{id: "id-1", username: "lia", guest?: false} = %Player{
             id: "id-1",
             username: "lia"
           }

    assert Player.guest("g-1", "Éva 7") == %Player{id: "g-1", username: "Éva 7", guest?: true}
    assert Player.to_map(%Player{id: "id-1", username: "lia"}) == %{id: "id-1", username: "lia"}
  end
end
