defmodule ForkaWeb.E2E.MatchStartDrawTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]

  alias Forka.Games
  alias Forka.Scope

  test "MAX-25: two browsers draw order then first word", %{conn: conn} = context do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- ~w(guarda-chuva vento nuvem trovão), do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)

    fix_match_draw(
      player_order: [guest.id, owner.id],
      word_order: ["guarda-chuva", "vento", "nuvem", "trovão"]
    )

    owner_session =
      conn
      |> log_in(owner)
      |> visit_lobby(game.id, "Noite de palavras")
      |> assert_has("#start-match-button", text: "Começar partida")
      |> assert_has("#start-match-caption", text: "A ordem é sorteada quando você começar.")

    guest_session =
      context
      |> second_session()
      |> log_in(guest)
      |> visit_lobby(game.id, "Noite de palavras")
      |> refute_has("#start-match-button")
      |> assert_has("#room-waiting-status", text: "Esperando lia começar")

    # Owner starts the Match -> both browsers show the same draw order
    owner_session =
      owner_session
      |> click_button("#start-match-button", "Começar partida")
      |> assert_path(~p"/rooms/#{game.id}/match")
      |> assert_has("#match-draw-stage")
      |> assert_has("#match-draw-heading", text: "Sorteando a ordem")
      |> assert_has("#match-draw-slot-1", text: "bruno")
      |> assert_has("#match-draw-slot-2", text: "lia")
      |> assert_has("#match-draw-slot-2", text: "você")

    guest_session =
      guest_session
      |> assert_path(~p"/rooms/#{game.id}/match")
      |> assert_has("#match-draw-stage")
      |> assert_has("#match-draw-heading", text: "Sorteando a ordem")
      |> assert_has("#match-draw-slot-1", text: "bruno")
      |> assert_has("#match-draw-slot-1", text: "você")
      |> assert_has("#match-draw-slot-2", text: "lia")

    # Owner advances on their own; guest stays on draw until clicking Bora jogar!
    owner_session =
      owner_session
      |> click_button("#draw-continue-button", "Bora jogar!")
      |> refute_has("#match-draw-stage")
      |> assert_has("#match-stage-card")
      |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
      |> assert_has("#match-turn-heading", text: "Vez de bruno")
      |> assert_has("#match-word-category", text: "Clima")
      |> assert_has("#match-word-length", text: "11 letras")
      |> assert_has("#match-word-tiles", text: "-")
      |> refute_has("#match-stage-card", text: "GUARDA")
      |> assert_has(~s|#match-player-#{guest.id}[data-turn-position="1"]|, text: "Na vez")
      |> assert_has(~s|#match-player-#{owner.id}[data-turn-position="2"]|, text: "lia")

    guest_session
    |> assert_has("#match-draw-stage")
    |> click_button("#draw-continue-button", "Bora jogar!")
    |> refute_has("#match-draw-stage")
    |> assert_has("#match-stage-card")
    |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
    |> assert_has("#match-turn-heading", text: "Sua vez, bruno!")
    |> assert_has("#match-word-category", text: "Clima")
    |> assert_has("#match-word-length", text: "11 letras")
    |> assert_has("#match-word-tiles", text: "-")
    |> refute_has("#match-stage-card", text: "GUARDA")
    |> assert_has(~s|#match-player-#{guest.id}[data-turn-position="1"]|, text: "Na vez")
    |> assert_has(~s|#match-player-#{owner.id}[data-turn-position="2"]|, text: "lia")

    # Reloading /rooms/:id/match or revisiting /rooms/:id never replays the draw
    owner_session
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> refute_has("#match-draw-stage")
    |> assert_has("#match-stage-card")
    |> assert_has("#match-turn-heading", text: "Vez de bruno")
    |> visit(~p"/rooms/#{game.id}")
    |> assert_path(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> refute_has("#match-draw-stage")
    |> assert_has("#match-stage-card")
  end

  defp visit_lobby(session, game_id, room_name) do
    session
    |> visit(~p"/rooms/#{game_id}")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("h1", text: room_name)
  end
end
