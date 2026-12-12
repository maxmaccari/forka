defmodule ForkaWeb.E2E.SeatFocusTest do
  # `async: false`: creating a room starts a `Forka.Games.GameServer`.
  use ForkaWeb.E2ECase, async: false

  import ForkaWeb.E2E.NoSideScroll

  alias Forka.Games
  alias Forka.Scope
  alias PlaywrightEx.Page

  test "leave dialog focuses Cancel", %{conn: conn} do
    player = insert(:player)

    {:ok, _room} =
      Games.create_room(Scope.for_player(player), %{name: "Sala", max_players: 4})

    conn
    |> log_in(player)
    |> click_button("Sair da sala")
    |> assert_has("#seat-leave-confirm-cancel:focus", text: "Cancelar")
  end

  test "Esc closes card leave dialog and refocuses Sair da sala", %{conn: conn} do
    player = insert(:player)

    {:ok, _room} =
      Games.create_room(Scope.for_player(player), %{name: "Sala", max_players: 4})

    conn
    |> log_in(player)
    |> click_button("#seat-card-leave", "Sair da sala")
    |> assert_has("#seat-leave-confirm-cancel:focus", text: "Cancelar")
    |> press("#seat-leave-confirm-cancel", "Escape")
    |> refute_has("#seat-leave-confirm")
    |> assert_has("#seat-card-leave:focus", text: "Sair da sala")
  end

  test "Esc closes room leave dialog and refocuses Sair da sala", %{conn: conn} do
    player = insert(:player)

    {:ok, room} =
      Games.create_room(Scope.for_player(player), %{name: "Sala", max_players: 4})

    conn
    |> log_in(player)
    |> visit(~p"/rooms/#{room.id}")
    |> assert_has("[data-phx-main].phx-connected")
    |> click_button("#leave-room-button", "Sair da sala")
    |> assert_has("#cancel-leave-room:focus", text: "Cancelar")
    |> press("#cancel-leave-room", "Escape")
    |> refute_has("#leave-room-confirm")
    |> assert_has("#leave-room-button:focus", text: "Sair da sala")
  end

  test "Cancel closes leave dialog and refocuses Sair da sala", %{conn: conn} do
    player = insert(:player)

    {:ok, _room} =
      Games.create_room(Scope.for_player(player), %{name: "Sala", max_players: 4})

    conn
    |> log_in(player)
    |> click_button("#seat-card-leave", "Sair da sala")
    |> assert_has("#seat-leave-confirm-cancel:focus", text: "Cancelar")
    |> click_button("#seat-leave-confirm-cancel", "Cancelar")
    |> refute_has("#seat-leave-confirm")
    |> assert_has("#seat-card-leave:focus", text: "Sair da sala")
  end

  test "Esc closes invite switch dialog and refocuses trigger", %{conn: conn} do
    lia = insert(:player, username: "lia")
    caio = insert(:player, username: "caio")
    {:ok, _a} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
    {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})

    conn
    |> log_in(lia)
    |> visit(~p"/rooms/#{b.id}/join")
    |> assert_has("[data-phx-main].phx-connected")
    |> click_button("#seat-notice-switch", "Sair e entrar")
    |> assert_has("#seat-switch-confirm-cancel:focus", text: "Cancelar")
    |> press("#seat-switch-confirm-cancel", "Escape")
    |> refute_has("#seat-switch-confirm")
    |> assert_has("#seat-notice-switch:focus", text: "Sair e entrar")
  end

  test "backdrop click closes leave dialog and refocuses trigger", %{conn: conn} do
    player = insert(:player)

    {:ok, room} =
      Games.create_room(Scope.for_player(player), %{name: "Sala", max_players: 4})

    conn
    |> log_in(player)
    |> visit(~p"/rooms/#{room.id}")
    |> assert_has("[data-phx-main].phx-connected")
    |> click_button("#leave-room-button", "Sair da sala")
    |> assert_has("#cancel-leave-room:focus", text: "Cancelar")
    |> step("click backdrop", fn %{page_id: page_id} = session ->
      {:ok, _} = Page.mouse_move(page_id, x: 16, y: 16, timeout: 2000)
      {:ok, _} = Page.mouse_down(page_id, timeout: 2000)
      {:ok, _} = Page.mouse_up(page_id, timeout: 2000)
      session
    end)
    |> refute_has("#leave-room-confirm")
    |> assert_has("#leave-room-button:focus", text: "Sair da sala")
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "leave dialogs fit at 320px and 375px without side scroll", %{conn: conn} do
    owner = insert(:player, username: "anfitriaolongonome1")
    heir = insert(:player, username: "herdeirolongonome22")
    long = String.duplicate("Palavralonga", 5)
    {:ok, room} = Games.create_room(Scope.for_player(owner), %{name: long, max_players: 4})
    {:ok, :joined} = Games.join_room(Scope.for_player(heir), room.id)

    conn
    |> log_in(owner)
    |> click_button("#seat-card-leave", "Sair da sala")
    |> assert_has("#seat-leave-confirm-cancel:focus", text: "Cancelar")
    |> assert_no_side_scroll(screen: "card leave dialog", widths: [320, 375])
    |> press("#seat-leave-confirm-cancel", "Escape")
    |> refute_has("#seat-leave-confirm")
    |> assert_has("#seat-card-leave:focus", text: "Sair da sala")
    |> visit(~p"/rooms/#{room.id}")
    |> assert_has("[data-phx-main].phx-connected")
    |> click_button("#leave-room-button", "Sair da sala")
    |> assert_has("#cancel-leave-room:focus", text: "Cancelar")
    |> assert_no_side_scroll(screen: "room leave dialog", widths: [320, 375])
    |> press("#cancel-leave-room", "Escape")
    |> refute_has("#leave-room-confirm")
    |> assert_has("#leave-room-button:focus", text: "Sair da sala")
  end
end
