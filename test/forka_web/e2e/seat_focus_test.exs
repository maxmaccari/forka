defmodule ForkaWeb.E2E.SeatFocusTest do
  # `async: false`: creating a room starts a `Forka.Games.GameServer`.
  use ForkaWeb.E2ECase, async: false

  alias Forka.Games
  alias Forka.Scope

  test "leave dialog focuses Cancel", %{conn: conn} do
    player = insert(:player)

    {:ok, _room} =
      Games.create_room(Scope.for_player(player), %{name: "Sala", max_players: 4})

    conn
    |> log_in(player)
    |> click_button("Sair da sala")
    |> assert_has("#seat-leave-confirm-cancel:focus", text: "Cancelar")
  end
end
