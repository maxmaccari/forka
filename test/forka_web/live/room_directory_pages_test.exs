defmodule ForkaWeb.RoomDirectoryPagesTest do
  use ForkaWeb.ConnCase

  import Phoenix.LiveViewTest
  import Forka.TestHelpers, only: [archive_idle_room!: 1]

  alias Forka.Games
  alias Forka.PageRead

  @noon ~U[2026-12-01 12:00:00Z]

  # Rooms "Sala 1" (the oldest) to "Sala <count>" (the newest), one second apart.
  defp insert_rooms(count) do
    owner = insert(:player, username: "lia")

    for n <- 1..count do
      insert(:game, owner: owner, name: "Sala #{n}", inserted_at: DateTime.add(@noon, n))
    end
  end

  defp open_list(conn) do
    {:ok, lv, _html} = live(conn, ~p"/")
    _ = render_async(lv)
    lv
  end

  defp load_more(lv) do
    lv |> element("#rooms-load-more-action") |> render_click()
    render_async(lv)
  end

  defp shown_ids(lv) do
    lv
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#rooms-list > article")
    |> LazyHTML.attribute("id")
  end

  defp dom_ids(rooms), do: Enum.map(rooms, &"rooms-#{&1.id}")

  test "Carregar mais adds each older page until every open room is shown", %{conn: conn} do
    newest_first = 125 |> insert_rooms() |> Enum.reverse()
    lv = open_list(conn)

    assert shown_ids(lv) == newest_first |> Enum.take(60) |> dom_ids()
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 60 salas")
    assert has_element?(lv, "#rooms-load-more", "Carregar mais")
    assert has_element?(lv, ~s|#rooms-list[phx-viewport-bottom="load_more"]|)
    refute has_element?(lv, "#rooms-end")

    load_more(lv)
    assert shown_ids(lv) == newest_first |> Enum.take(120) |> dom_ids()
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 120 salas")

    load_more(lv)
    assert shown_ids(lv) == dom_ids(newest_first)
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 125 salas")

    assert has_element?(
             lv,
             "#rooms-end-status[aria-live=polite] #rooms-end",
             "Não há mais salas."
           )

    refute has_element?(lv, "#rooms-load-more")
    refute has_element?(lv, "#rooms-list[phx-viewport-bottom]")
  end

  test "exactly one full page says there are no more rooms", %{conn: conn} do
    insert_rooms(Games.directory_limit())
    lv = open_list(conn)

    assert has_element?(lv, "#rooms-end")
    refute has_element?(lv, "#rooms-load-more")
  end

  test "an empty list has neither the end line nor the button", %{conn: conn} do
    lv = open_list(conn)

    assert has_element?(lv, "#rooms-empty")
    refute has_element?(lv, "#rooms-end")
    refute has_element?(lv, "#rooms-load-more")
  end

  test "on the first page a new room replaces the oldest, which the next page brings back",
       %{conn: conn} do
    [_first, dropped | _] = rooms = insert_rooms(61)
    lv = open_list(conn)
    assert has_element?(lv, "#rooms-#{dropped.id}")

    {:ok, created} =
      Games.create_game(insert(:player).id, %{name: "Sala novinha", max_players: 4})

    assert hd(shown_ids(lv)) == "rooms-#{created.id}"
    refute has_element?(lv, "#rooms-#{dropped.id}")
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 60 salas")

    load_more(lv)
    assert shown_ids(lv) == dom_ids([created | Enum.reverse(rooms)])
  end

  test "after a second page a new room pushes nothing out", %{conn: conn} do
    rooms = insert_rooms(125)
    lv = open_list(conn)
    load_more(lv)

    {:ok, created} =
      Games.create_game(insert(:player).id, %{name: "Sala novinha", max_players: 4})

    assert shown_ids(lv) == dom_ids([created | rooms |> Enum.reverse() |> Enum.take(120)])
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 121 salas")
  end

  test "an update of a room that is not loaded waits for its page", %{conn: conn} do
    [oldest | _] = insert_rooms(121)
    lv = open_list(conn)
    load_more(lv)

    {:ok, :joined} = Games.join_room(Forka.Scope.for_player(insert(:player)), oldest.id)
    refute has_element?(lv, "#rooms-#{oldest.id}")
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 120 salas")

    load_more(lv)
    assert List.last(shown_ids(lv)) == "rooms-#{oldest.id}"
    assert lv |> element("#rooms-#{oldest.id}") |> render() |> visible_text() =~ "1/4 jogadores"
  end

  test "a room archived while its page is in flight never appears", %{conn: conn} do
    [oldest, second | _] = insert_rooms(62)
    lv = open_list(conn)

    read =
      PageRead.hold(lv.pid, fn -> lv |> element("#rooms-load-more-action") |> render_click() end)

    :ok = archive_idle_room!(oldest.id)
    assert has_element?(lv, "#rooms-load-more", "Carregando salas...")
    PageRead.release(read)
    _ = render_async(lv)

    refute has_element?(lv, "#rooms-#{oldest.id}")
    assert has_element?(lv, "#rooms-#{second.id}")
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 61 salas")
  end

  # The held read then fails. A second read would have replaced it and shown its page.
  test "asking for more while a page is in flight starts no second read", %{conn: conn} do
    insert_rooms(125)
    lv = open_list(conn)

    read =
      PageRead.hold(lv.pid, fn -> lv |> element("#rooms-load-more-action") |> render_click() end)

    lv |> element("#rooms-load-more-action") |> render_click()
    lv |> element("#rooms-list") |> render_hook("load_more", %{"id" => "rooms-x"})
    PageRead.fail(read)
    _ = render_async(lv)

    assert has_element?(lv, "#rooms-more-error")
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 60 salas")
  end

  test "a forged load_more after the last page changes nothing", %{conn: conn} do
    insert_rooms(3)
    lv = open_list(conn)
    unannounced = insert(:game, owner: insert(:player), name: "Unannounced", inserted_at: @noon)

    render_hook(lv, "load_more", %{"after" => "forged"})
    _ = render_async(lv)

    refute has_element?(lv, "#rooms-#{unannounced.id}")
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 3 salas")
    assert has_element?(lv, "#rooms-end")
  end

  test "a page that fails keeps the list, applies the events that waited, and can be retried",
       %{conn: conn} do
    rooms = insert_rooms(61)
    newest = List.last(rooms)
    lv = open_list(conn)

    read =
      PageRead.hold(lv.pid, fn -> lv |> element("#rooms-load-more-action") |> render_click() end)

    :ok = archive_idle_room!(newest.id)
    PageRead.fail(read)
    _ = render_async(lv)

    assert has_element?(
             lv,
             "#rooms-end-status #rooms-more-error",
             "Não foi possível carregar mais salas. Tente de novo."
           )

    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 59 salas")
    refute has_element?(lv, "#rooms-#{newest.id}")
    refute has_element?(lv, "#rooms-list[phx-viewport-bottom]")

    load_more(lv)
    refute has_element?(lv, "#rooms-more-error")
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 60 salas")
  end

  test "a button load marks only the first new room for focus, and scrolling marks nothing",
       %{conn: conn} do
    rooms = insert_rooms(125)
    newest_first = Enum.reverse(rooms)
    first_page_2 = Enum.at(newest_first, 60)
    second_page_2 = Enum.at(newest_first, 61)
    lv = open_list(conn)

    # Scroll load never emits a focus binding.
    render_hook(lv, "load_more", %{})
    _ = render_async(lv)
    refute has_element?(lv, ~s|#rooms-#{first_page_2.id}[phx-mounted]|)
    refute has_element?(lv, "#rooms-end[phx-mounted]")

    # Button load marks only the first newly added room.
    first_page_3 = Enum.at(newest_first, 120)
    second_page_3 = Enum.at(newest_first, 121)
    load_more(lv)
    assert has_element?(lv, ~s|#rooms-#{first_page_3.id}[tabindex="-1"][phx-mounted]|)
    refute has_element?(lv, ~s|#rooms-#{second_page_3.id}[phx-mounted]|)
    refute has_element?(lv, ~s|#rooms-#{first_page_2.id}[phx-mounted]|)
    refute has_element?(lv, ~s|#rooms-#{second_page_2.id}[phx-mounted]|)
    refute has_element?(lv, "#rooms-end[phx-mounted]")
  end

  test "a button load that adds no rooms marks the end line for focus", %{conn: conn} do
    [oldest | _] = insert_rooms(61)
    lv = open_list(conn)
    :ok = archive_idle_room!(oldest.id)

    load_more(lv)
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 60 salas")
    assert has_element?(lv, ~s|#rooms-end[tabindex="-1"][phx-mounted]|)
  end

  test "focusing Carregar mais pauses viewport loading until blur", %{conn: conn} do
    insert_rooms(125)
    lv = open_list(conn)

    assert has_element?(lv, ~s|#rooms-list[phx-viewport-bottom="load_more"]|)

    lv |> element("#rooms-load-more") |> render_focus()
    refute has_element?(lv, "#rooms-list[phx-viewport-bottom]")

    render_hook(lv, "load_more", %{})
    _ = render_async(lv)
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 60 salas")

    lv |> element("#rooms-load-more") |> render_blur()
    assert has_element?(lv, ~s|#rooms-list[phx-viewport-bottom="load_more"]|)

    render_hook(lv, "load_more", %{})
    _ = render_async(lv)
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 120 salas")
  end

  test "removing Carregar mais while focused does not leave viewport loading paused",
       %{conn: conn} do
    [oldest | _] = insert_rooms(61)
    lv = open_list(conn)

    lv |> element("#rooms-load-more") |> render_focus()
    refute has_element?(lv, "#rooms-list[phx-viewport-bottom]")

    :ok = archive_idle_room!(oldest.id)
    load_more(lv)
    refute has_element?(lv, "#rooms-load-more")
    assert has_element?(lv, "#rooms-end")

    insert(:game, owner: insert(:player), name: "Sala nova", inserted_at: DateTime.add(@noon, 99))
    render_hook(lv, "retry_load", %{})
    _ = render_async(lv)

    assert has_element?(lv, "#rooms-load-more")
    assert has_element?(lv, ~s|#rooms-list[phx-viewport-bottom="load_more"]|)
  end
end
