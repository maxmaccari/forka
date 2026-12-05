defmodule ForkaWeb.E2E.SeatSwitchTest do
  # Runs in Chromium (`mix test.e2e`). `async: false`: it creates rooms, which start
  # `Forka.Games.GameServer` children and broadcast on room topics.
  use ForkaWeb.E2ECase, async: false

  alias Forka.Games
  alias Forka.Scope

  test("switching seats hands off the old room on desktop", %{conn: conn}, do: journey(conn))

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test("switching seats hands off the old room on phone", %{conn: conn}, do: journey(conn))

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test("long names fit at 320px", %{conn: conn}, do: long_names_fit(conn, 320))

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test("long names fit at 375px", %{conn: conn}, do: long_names_fit(conn, 375))

  defp journey(conn) do
    lia = insert(:player, username: "lia")
    bruno = insert(:player, username: "bruno")
    caio = insert(:player, username: "caio")
    {:ok, a} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
    {:ok, :joined} = Games.join_room(Scope.for_player(bruno), a.id)
    {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})

    conn
    |> log_in(lia)
    |> visit(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#seat-card-heading", text: "Sua sala")
    |> assert_has("#seat-card-room", text: "Sala A")
    |> visit(~p"/rooms/new")
    |> assert_has("[data-phx-main].phx-connected")
    |> fill_in("Nome da sala", with: "Outra")
    |> click_button("#room-form-submit", "Criar sala")
    |> assert_has("body", text: "Você já está em uma sala. Saia dela antes de criar outra.")
    |> assert_path(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> click_button("Entrar na sala Sala B")
    |> assert_path(~p"/rooms/#{b.id}/join")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#seat-notice", text: "Você já está na sala")
    |> assert_has("#seat-notice", text: "Sala A")
    |> click_button("#seat-notice-switch", "Sair e entrar")
    |> assert_has("#seat-switch-confirm", text: "Você sairá de")
    |> assert_has("#seat-switch-confirm-handoff", text: "A posse passa para")
    |> assert_has("#seat-switch-confirm-handoff", text: "bruno")
    |> assert_has("#seat-switch-confirm-cancel:focus")
    |> click_button("#seat-switch-confirm-confirm", "Sair e entrar")
    |> assert_path(~p"/rooms/#{b.id}")
    |> assert_has("[data-phx-main].phx-connected")
    |> visit(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#seat-card-room", text: "Sala B")
    |> click_button("#seat-card-leave", "Sair da sala")
    |> click_button("#seat-leave-confirm-confirm", "Sair da sala")
    |> assert_has("body", text: "Você saiu da sala.")
    |> refute_has("#seat-card")

    assert Games.get_game_summary(a.id).owner.id == bruno.id
  end

  defp long_names_fit(conn, width) do
    owner = insert(:player, username: "anfitriaolongonome1")
    heir = insert(:player, username: "herdeirolongonome22")
    other = insert(:player, username: "outrodonodesala333")
    long = String.duplicate("Palavralonga", 5)
    {:ok, a} = Games.create_room(Scope.for_player(owner), %{name: long, max_players: 4})
    {:ok, :joined} = Games.join_room(Scope.for_player(heir), a.id)
    {:ok, b} = Games.create_room(Scope.for_player(other), %{name: "Sala B", max_players: 4})

    {:ok, full} =
      Games.create_room(Scope.for_player(insert(:player)), %{name: "Sala C", max_players: 2})

    {:ok, :joined} = Games.join_room(Scope.for_player(insert(:player)), full.id)

    conn
    |> log_in(owner)
    |> visit(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#seat-card-room")
    |> assert_fits(width)
    |> visit(~p"/rooms/#{full.id}/join")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("h2", text: "Sala cheia")
    |> assert_has("#seat-notice", text: long)
    |> assert_fits(width)
    |> visit(~p"/rooms/#{b.id}/join")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#seat-notice")
    |> assert_fits(width)
    |> click_button("#seat-notice-switch", "Sair e entrar")
    |> assert_has("#seat-switch-confirm-handoff")
    |> assert_fits(width)
  end

  defp assert_fits(session, width) do
    evaluate(
      session,
      """
      () => ({
        innerWidth: window.innerWidth,
        docScrollWidth: document.documentElement.scrollWidth
      })
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == width
        assert m["docScrollWidth"] <= m["innerWidth"], "page overflows: #{inspect(m)}"
      end
    )
  end
end
