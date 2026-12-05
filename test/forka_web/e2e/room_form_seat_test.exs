defmodule ForkaWeb.E2E.RoomFormSeatTest do
  # `async: false`: creating a room starts a `Forka.Games.GameServer`.
  use ForkaWeb.E2ECase, async: false

  test "create form tells a seated player and links to the room", %{conn: conn} do
    player = insert(:player, username: "lia")
    insert_list(6, :word)

    conn
    |> log_in(player)
    |> visit(~p"/rooms/new")
    |> assert_has("[data-phx-main].phx-connected")
    |> fill_in("Nome da sala", with: "Noite Estrelada")
    |> click_button("Criar sala")
    |> assert_has("h1", text: "Noite Estrelada")
    |> visit(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> visit(~p"/rooms/new")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#seat-notice", text: "Noite Estrelada")
    |> refute_has("#room-form")
    |> click_link("Voltar para a sala")
    |> assert_has("h1", text: "Noite Estrelada")
  end
end
