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

  test "an unseated player keeps the typed room name after a rejoin", %{conn: conn} do
    player = insert(:player, username: "bia")

    conn
    |> log_in(player)
    |> visit(~p"/rooms/new")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#room-form")
    |> fill_in("Nome da sala", with: "Rascunho da Bia")
    |> evaluate("() => { liveSocket.disconnect(); liveSocket.connect(); return true }",
      is_function: true
    )
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#room-form")
    |> evaluate("() => document.getElementById('room-name').value", [is_function: true], fn v ->
      assert v == "Rascunho da Bia"
    end)
  end
end
