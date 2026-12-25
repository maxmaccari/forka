defmodule ForkaWeb.E2E.RoomDirectorySearchTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox) because it
  # creates a room, which starts a `Forka.Games.GameServer` and broadcasts on "game_list".
  use ForkaWeb.E2ECase, async: false

  import ForkaWeb.E2E.NoSideScroll
  import Forka.WorstCaseContent

  alias Forka.Games

  @noon ~U[2026-12-01 12:00:00Z]
  @phone [viewport: %{width: 375, height: 812}, is_mobile: true]

  test "room search lives in the URL", %{conn: conn} do
    owner = insert(:player, username: "lia")
    insert(:game, owner: owner, name: "Turma do RPG", inserted_at: @noon)
    insert(:game, owner: owner, name: "Família", inserted_at: @noon)

    session =
      conn
      |> log_in(owner)
      |> assert_has("#rooms-list > article", count: 2)
      |> type("#rooms-search-input", "turma")
      |> assert_path(~p"/", query_params: %{"q" => "turma"})
      |> assert_has("#rooms-list > article", count: 1)
      |> assert_has("#rooms-list", text: "Turma do RPG")

    {:ok, _room} = Games.create_game(insert(:player).id, %{name: "Família 2", max_players: 4})
    {:ok, _room} = Games.create_game(insert(:player).id, %{name: "Turma 2", max_players: 4})

    session
    |> assert_has("#rooms-list > article:first-child", text: "Turma 2")
    |> assert_has("#rooms-list > article", count: 2)
    |> visit(~p"/?q=turma")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#rooms-list > article", count: 2)
    |> assert_has(~s|#rooms-search-input[value="turma"]|)
    |> evaluate("document.querySelector('#rooms-search-input').focus()")
    |> click_button("#rooms-search-reset", "Limpar")
    |> assert_has("#rooms-list > article", count: 4)
    |> assert_has("#rooms-title:focus")
    |> evaluate(
      "document.querySelector('#rooms-search-input').value + window.location.search",
      &assert(&1 == "")
    )
  end

  @tag browser_context_opts: @phone
  test "room search fits phones", %{conn: conn} do
    owner = insert(:player, username: long_username())
    insert(:game, owner: owner, name: long_room_name())

    conn
    |> log_in(owner)
    |> type("#rooms-search-input", "wwww")
    |> assert_has("#rooms-search-reset", text: "Limpar")
    |> assert_has("#rooms-list > article", text: long_username())
    |> assert_no_side_scroll(screen: "room search with a match", widths: [320, 375])
    |> visit("/?q=" <> String.duplicate("M", 60))
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#rooms-empty", text: "Nenhuma sala com “M")
    |> assert_no_side_scroll(screen: "room search with no match", widths: [320, 375])
  end
end
