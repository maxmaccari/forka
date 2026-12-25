defmodule ForkaWeb.RoomDirectorySearchTest do
  use ForkaWeb.ConnCase

  import Phoenix.LiveViewTest
  import Forka.TestHelpers, only: [archive_idle_room!: 1]

  alias Forka.Games
  alias Forka.PageRead
  alias Forka.Scope

  @noon ~U[2026-12-01 12:00:00Z]

  setup do
    %{owner: insert(:player, username: "lia")}
  end

  defp insert_room(owner, name, seconds \\ 0) do
    insert(:game, owner: owner, name: name, inserted_at: DateTime.add(@noon, seconds))
  end

  defp create_room(name) do
    {:ok, room} = Games.create_game(insert(:player).id, %{name: name, max_players: 4})
    room
  end

  defp open_list(conn, path \\ ~p"/") do
    {:ok, lv, _html} = live(conn, path)
    _ = render_async(lv)
    lv
  end

  defp type(lv, text), do: lv |> form("#rooms-search-form", q: text) |> render_change()

  defp search(lv, text) do
    type(lv, text)
    render_async(lv)
  end

  test "typing filters the list, counts the matches and puts the search in the URL",
       %{conn: conn, owner: owner} do
    turma = insert_room(owner, "Turma do RPG")
    family = insert_room(owner, "Família")
    lv = open_list(conn)
    refute has_element?(lv, "#rooms-search-reset")

    search(lv, " turma ")

    assert_patch(lv, ~p"/?q=turma")
    assert has_element?(lv, "#rooms-#{turma.id}")
    refute has_element?(lv, "#rooms-#{family.id}")
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 1 sala")
    assert has_element?(lv, "#rooms-end")
  end

  test "opening a search URL shows the filtered list and the text in the field",
       %{conn: conn, owner: owner} do
    turma = insert_room(owner, "Turma do RPG")
    family = insert_room(owner, "Família")
    lv = open_list(conn, ~p"/?q=turma")

    assert has_element?(lv, "#rooms-#{turma.id}")
    refute has_element?(lv, "#rooms-#{family.id}")
    assert has_element?(lv, ~s|#rooms-search-input[value="turma"][maxlength="60"]|)
    assert has_element?(lv, ~s|label[for="rooms-search-input"]|, "Buscar salas pelo nome")
  end

  test "a search with no match names it, and Limpar brings every room back",
       %{conn: conn, owner: owner} do
    family = insert_room(owner, "Família")
    lv = open_list(conn, ~p"/?q=turma")

    assert has_element?(lv, "#rooms-empty h2", "Nenhuma sala com “turma”")
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · nenhuma sala")

    assert has_element?(lv, ~s|#rooms-search-reset[aria-label="Limpar busca"]|, "Limpar")
    lv |> element("#rooms-search-reset") |> render_click()
    _ = render_async(lv)

    assert_patch(lv, ~p"/")
    refute has_element?(lv, "#rooms-empty")
    refute has_element?(lv, "#rooms-search-reset")
    assert has_element?(lv, "#rooms-#{family.id}")
  end

  test "clearing the field clears the URL", %{conn: conn, owner: owner} do
    family = insert_room(owner, "Família")
    lv = open_list(conn, ~p"/?q=turma")

    search(lv, "")

    assert_patch(lv, ~p"/")
    assert has_element?(lv, "#rooms-#{family.id}")
  end

  test "a room created while searching appears only if it matches", %{conn: conn} do
    lv = open_list(conn, ~p"/?q=turma")

    other = create_room("Família")
    refute has_element?(lv, "#rooms-#{other.id}")
    assert has_element?(lv, "#rooms-empty")

    match = create_room("A TURMA")
    assert has_element?(lv, "#rooms-#{match.id}")
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 1 sala")
  end

  test "a rename adds the room to the search or takes it out", %{conn: conn} do
    owner = insert(:player)
    {:ok, room} = Games.create_game(owner.id, %{name: "Família", max_players: 4})
    lv = open_list(conn, ~p"/?q=turma")
    refute has_element?(lv, "#rooms-#{room.id}")

    :ok = Games.update_room_settings(Scope.for_player(owner), room.id, %{name: "Turma"})
    assert has_element?(lv, "#rooms-#{room.id}")

    :ok = Games.update_room_settings(Scope.for_player(owner), room.id, %{name: "Família"})
    refute has_element?(lv, "#rooms-#{room.id}")
    assert has_element?(lv, "#rooms-empty")
  end

  test "Carregar mais pages through the matches only", %{conn: conn, owner: owner} do
    for n <- 1..61, do: insert_room(owner, "Turma #{n}", n)
    family = insert_room(owner, "Família", 0)
    lv = open_list(conn, ~p"/?q=turma")
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 60 salas")

    lv |> element("#rooms-load-more-action") |> render_click()
    _ = render_async(lv)

    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 61 salas")
    assert has_element?(lv, "#rooms-end")
    refute has_element?(lv, "#rooms-#{family.id}")
  end

  test "a new search cancels the page still in flight for the old one",
       %{conn: conn, owner: owner} do
    for n <- 1..61, do: insert_room(owner, "Família #{n}", n)
    turma = insert_room(owner, "Turma do RPG")
    lv = open_list(conn)

    read =
      PageRead.hold(lv.pid, fn -> lv |> element("#rooms-load-more-action") |> render_click() end)

    ref = Process.monitor(read)
    search_read = PageRead.hold(lv.pid, fn -> type(lv, "turma") end)
    search_ref = Process.monitor(search_read)
    assert_receive {:DOWN, ^ref, :process, ^read, {:shutdown, :cancel}}, 5_000

    PageRead.release(search_read)
    assert_receive {:DOWN, ^search_ref, :process, ^search_read, :normal}, 5_000
    _ = render_async(lv)

    refute has_element?(lv, "#rooms-error")
    refute has_element?(lv, "#rooms-more-error")
    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 1 sala")
    assert has_element?(lv, "#rooms-#{turma.id}")
    assert has_element?(lv, "#rooms-end")
  end

  test "scrolling while a search is in flight does not cancel the search",
       %{conn: conn, owner: owner} do
    for n <- 1..61, do: insert_room(owner, "Família #{n}", n)
    turma = insert_room(owner, "Turma do RPG")
    lv = open_list(conn)

    read = PageRead.hold(lv.pid, fn -> type(lv, "turma") end)
    lv |> element("#rooms-list") |> render_hook("load_more", %{"id" => "rooms-x"})
    PageRead.release(read)
    _ = render_async(lv)

    assert has_element?(lv, "#rooms-live-status", "Ao vivo · 1 sala")
    assert has_element?(lv, "#rooms-#{turma.id}")
  end

  test "a room archived while a search is in flight never appears", %{conn: conn, owner: owner} do
    turma = insert_room(owner, "Turma do RPG")
    lv = open_list(conn)

    read = PageRead.hold(lv.pid, fn -> type(lv, "turma") end)
    assert has_element?(lv, "#rooms-#{turma.id}")
    refute has_element?(lv, "#rooms-loading")
    :ok = archive_idle_room!(turma.id)
    PageRead.release(read)
    _ = render_async(lv)

    refute has_element?(lv, "#rooms-#{turma.id}")
    assert has_element?(lv, "#rooms-empty h2", "Nenhuma sala com “turma”")
  end

  test "a search that fails offers a retry, which keeps the search",
       %{conn: conn, owner: owner} do
    turma = insert_room(owner, "Turma do RPG")
    family = insert_room(owner, "Família")
    lv = open_list(conn)

    read = PageRead.hold(lv.pid, fn -> type(lv, "turma") end)
    PageRead.fail(read)
    _ = render_async(lv)
    assert has_element?(lv, "#rooms-error")

    lv |> element("#rooms-error button") |> render_click()
    _ = render_async(lv)
    assert has_element?(lv, "#rooms-#{turma.id}")
    refute has_element?(lv, "#rooms-#{family.id}")
  end

  test "malformed and oversized searches never break the page", %{conn: conn, owner: owner} do
    family = insert_room(owner, "Família")

    lv = open_list(conn, "/?q[x]=turma")
    assert has_element?(lv, "#rooms-#{family.id}")

    search(lv, "família")
    assert_patch(lv, ~p"/?#{[q: "família"]}")
    render_hook(lv, "search", %{"q" => %{"x" => "y"}})
    render_hook(lv, "search", %{})
    assert has_element?(lv, ~s|#rooms-search-input[value="família"]|)
    assert has_element?(lv, "#rooms-#{family.id}")

    render_hook(lv, "search", %{"q" => String.duplicate("a", 5_000)})
    _ = render_async(lv)
    assert_patch(lv, "/?q=" <> String.duplicate("a", 60))
    assert has_element?(lv, "#rooms-empty")
  end

  test "changing the search while Carregar mais has focus resumes viewport loading",
       %{conn: conn, owner: owner} do
    for n <- 1..61, do: insert_room(owner, "Turma #{n}", n)
    for n <- 1..61, do: insert_room(owner, "Liga #{n}", n)

    lv = open_list(conn, ~p"/?q=turma")
    lv |> element("#rooms-load-more") |> render_focus()
    refute has_element?(lv, "#rooms-list[phx-viewport-bottom]")

    search(lv, "liga")
    assert has_element?(lv, ~s|#rooms-list[phx-viewport-bottom="load_more"]|)
  end
end
