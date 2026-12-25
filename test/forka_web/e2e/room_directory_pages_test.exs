defmodule ForkaWeb.E2E.RoomDirectoryPagesTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox) because it
  # creates a room, which starts a `Forka.Games.GameServer` and broadcasts on "game_list".
  use ForkaWeb.E2ECase, async: false

  import ForkaWeb.E2E.NoSideScroll
  import Forka.WorstCaseContent

  alias Forka.Games

  @noon ~U[2026-12-01 12:00:00Z]
  @phone [viewport: %{width: 375, height: 812}, is_mobile: true]

  test "scrolling loads older rooms", %{conn: conn} do
    owner = insert(:player, username: "lia")
    insert_rooms(owner, 125, &"Sala #{&1}")

    session =
      conn
      |> log_in(owner)
      |> assert_has("#rooms-live-status", text: "Ao vivo · 60 salas")
      |> scroll_to_bottom()
      |> assert_has("#rooms-live-status", text: "Ao vivo · 120 salas")
      |> scroll_to_bottom()
      |> assert_has("#rooms-live-status", text: "Ao vivo · 125 salas")
      |> assert_has("#rooms-end", text: "Não há mais salas.")
      |> refute_has("#rooms-load-more")
      |> assert_has("#rooms-list > article:last-child", text: "Sala 1")

    {:ok, _room} = Games.create_game(owner.id, %{name: "Sala novinha", max_players: 4})

    session
    |> assert_has("#rooms-live-status", text: "Ao vivo · 126 salas")
    |> assert_has("#rooms-list > article:first-child", text: "Sala novinha")
    |> assert_has("#rooms-list > article", count: 126)
  end

  @tag browser_context_opts: @phone
  test "long room list fits phones", %{conn: conn} do
    owner = insert(:player, username: long_username())
    insert_rooms(owner, 61, fn _n -> long_room_name() end)

    conn
    |> log_in(owner)
    |> assert_has("#rooms-load-more", text: "Carregar mais")
    |> assert_has("#rooms-list > article:first-child", text: long_username())
    |> assert_no_side_scroll(screen: "room list, first page", widths: [320, 375])
    |> scroll_to_bottom()
    |> assert_has("#rooms-end", text: "Não há mais salas.")
    |> assert_has("#rooms-list > article", count: 61)
    |> assert_no_side_scroll(screen: "room list, last page", widths: [320, 375])
  end

  defp insert_rooms(owner, count, name) do
    for n <- 1..count do
      insert(:game, owner: owner, name: name.(n), inserted_at: DateTime.add(@noon, n))
    end
  end

  defp scroll_to_bottom(session),
    do: evaluate(session, "window.scrollTo(0, document.documentElement.scrollHeight)")
end
