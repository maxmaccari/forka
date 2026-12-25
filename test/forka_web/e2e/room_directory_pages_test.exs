defmodule ForkaWeb.E2E.RoomDirectoryPagesTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox) because it
  # creates a room, which starts a `Forka.Games.GameServer` and broadcasts on "game_list".
  use ForkaWeb.E2ECase, async: false

  import ForkaWeb.E2E.NoSideScroll
  import Forka.WorstCaseContent

  alias Forka.Games
  alias Forka.PageRead
  alias PhoenixTest.Playwright.Config
  alias PlaywrightEx.Connection
  alias PlaywrightEx.Supervisor

  import Forka.TestHelpers, only: [archive_idle_room!: 1]

  @noon ~U[2026-12-01 12:00:00Z]
  @phone [viewport: %{width: 375, height: 812}, is_mobile: true]

  test "scrolling loads older rooms without moving focus", %{conn: conn} do
    owner = insert(:player, username: "lia")
    insert_rooms(owner, 125, &"Sala #{&1}")

    session =
      conn
      |> log_in(owner)
      |> assert_has("#rooms-live-status", text: "Ao vivo · 60 salas")
      |> evaluate("document.getElementById('join-by-code-button').focus()")
      |> scroll_to_bottom()
      |> assert_has("#rooms-live-status", text: "Ao vivo · 120 salas")
      |> assert_active_element("join-by-code-button")
      |> scroll_to_bottom()
      |> assert_has("#rooms-live-status", text: "Ao vivo · 125 salas")
      |> assert_has("#rooms-end", text: "Não há mais salas.")
      |> refute_has("#rooms-load-more")
      |> assert_active_element("join-by-code-button")
      |> assert_has("#rooms-list > article:last-child", text: "Sala 1")

    {:ok, _room} = Games.create_game(owner.id, %{name: "Sala novinha", max_players: 4})

    session
    |> assert_has("#rooms-live-status", text: "Ao vivo · 126 salas")
    |> assert_has("#rooms-list > article:first-child", text: "Sala novinha")
    |> assert_has("#rooms-list > article", count: 126)
  end

  test "Carregar mais moves focus to the first new room on middle and last pages", %{conn: conn} do
    owner = insert(:player, username: "lia")
    rooms = insert_rooms(owner, 125, &"Sala #{&1}")
    newest_first = Enum.reverse(rooms)
    first_page_2 = Enum.at(newest_first, 60)
    first_page_3 = Enum.at(newest_first, 120)

    conn
    |> log_in(owner)
    |> assert_has("#rooms-live-status", text: "Ao vivo · 60 salas")
    |> tab_to_load_more()
    |> assert_has("#rooms-list:not([phx-viewport-bottom])")
    |> assert_has("#rooms-live-status", text: "Ao vivo · 60 salas")
    |> assert_has("#rooms-load-more:focus")
    |> page_press("Enter")
    |> assert_has("#rooms-live-status", text: "Ao vivo · 120 salas")
    |> assert_active_element("rooms-#{first_page_2.id}")
    |> assert_has(~s|#rooms-list[phx-viewport-bottom="load_more"]|)
    |> tab_to_load_more()
    |> assert_has("#rooms-list:not([phx-viewport-bottom])")
    |> assert_has("#rooms-live-status", text: "Ao vivo · 120 salas")
    |> page_press("Enter")
    |> assert_has("#rooms-live-status", text: "Ao vivo · 125 salas")
    |> assert_has("#rooms-end", text: "Não há mais salas.")
    |> refute_has("#rooms-load-more")
    |> assert_active_element("rooms-#{first_page_3.id}")
  end

  test "Tabbing to Carregar mais with one more page keeps focus until Enter", %{conn: conn} do
    owner = insert(:player, username: "lia")
    rooms = insert_rooms(owner, 75, &"Sala #{&1}")
    first_page_2 = rooms |> Enum.reverse() |> Enum.at(60)

    conn
    |> log_in(owner)
    |> assert_has("#rooms-live-status", text: "Ao vivo · 60 salas")
    |> tab_to_load_more()
    |> assert_has("#rooms-list:not([phx-viewport-bottom])")
    |> assert_has("#rooms-live-status", text: "Ao vivo · 60 salas")
    |> assert_has("#rooms-load-more:focus")
    |> page_press("Enter")
    |> assert_has("#rooms-live-status", text: "Ao vivo · 75 salas")
    |> assert_has("#rooms-end", text: "Não há mais salas.")
    |> refute_has("#rooms-load-more")
    |> assert_active_element("rooms-#{first_page_2.id}")
  end

  test "Carregar mais moves focus to the end line when the last page adds nothing", %{conn: conn} do
    owner = insert(:player, username: "lia")
    [oldest | _] = insert_rooms(owner, 61, &"Sala #{&1}")

    session =
      conn
      |> log_in(owner)
      |> assert_has("#rooms-live-status", text: "Ao vivo · 60 salas")

    :ok = archive_idle_room!(oldest.id)

    session
    |> tab_to_load_more()
    |> page_press("Enter")
    |> assert_has("#rooms-end", text: "Não há mais salas.")
    |> refute_has("#rooms-load-more")
    |> assert_active_element("rooms-end")
  end

  test "clicking Carregar mais with the mouse after a failed load fetches the next page", %{
    conn: conn
  } do
    owner = insert(:player, username: "lia")
    insert_rooms(owner, 65, &"Sala #{&1}")

    session =
      conn
      |> log_in(owner)
      |> assert_has("#rooms-live-status", text: "Ao vivo · 60 salas")

    [{lv_pid, _}] = Registry.lookup(Forka.PubSub, "game_list")
    PageRead.hold(lv_pid, fn -> scroll_to_bottom(session) end) |> PageRead.fail()

    session
    |> assert_has("#rooms-more-error")
    |> assert_has("#rooms-list:not([phx-viewport-bottom])")
    |> click_button("Carregar mais")
    |> assert_has("#rooms-live-status", text: "Ao vivo · 65 salas")
    |> assert_has("#rooms-end", text: "Não há mais salas.")
    |> refute_has("#rooms-more-error")
  end

  test "Tabbing to the last card keeps focus through auto-load and reaches new rooms", %{
    conn: conn
  } do
    owner = insert(:player, username: "lia")
    rooms = insert_rooms(owner, 75, &"Sala #{&1}")
    newest_first = Enum.reverse(rooms)
    last_page_1 = Enum.at(newest_first, 59)
    first_page_2 = Enum.at(newest_first, 60)

    session =
      conn
      |> log_in(owner)
      |> assert_has("#rooms-live-status", text: "Ao vivo · 60 salas")
      |> evaluate("document.querySelector('#rooms-list > article:nth-child(54) button').focus()")
      |> assert_has("#rooms-list > article:nth-child(54) button:focus")

    session = Enum.reduce(1..6, session, fn _, s -> page_press(s, "Tab") end)

    session
    |> assert_has("#rooms-live-status", text: "Ao vivo · 75 salas")
    |> assert_has("#rooms-end", text: "Não há mais salas.")
    |> refute_has("#rooms-load-more")
    |> assert_has("#rooms-#{last_page_1.id} button:focus")
    |> page_press("Tab")
    |> assert_has("#rooms-#{first_page_2.id} button:focus")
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

  defp tab_to_load_more(session) do
    session
    # Focus the last card without scrolling it into the viewport so the Tab press
    # itself is what scrolls "Carregar mais" into view (plain el.focus() scrolls
    # the card to center, triggering phx-viewport-bottom before Tab is pressed).
    |> evaluate(
      "document.querySelector('#rooms-list > article:last-child button').focus({preventScroll: true})"
    )
    |> assert_has("#rooms-list > article:last-child button:focus")
    |> page_press("Tab")
    |> assert_has("#rooms-load-more:focus")
  end

  defp page_press(session, key) do
    timeout = Config.global(:timeout)
    conn = Supervisor.connection_name()

    for method <- [:keyboard_down, :keyboard_up] do
      resp =
        Connection.send(
          conn,
          %{guid: session.page_id, method: method, params: %{key: key}},
          timeout
        )

      refute Map.has_key?(resp, :error),
             "Playwright #{method}(#{inspect(key)}) failed: #{inspect(resp)}"
    end

    session
  end

  defp assert_active_element(session, id), do: assert_has(session, "##{id}:focus")
end
