defmodule ForkaWeb.E2E.MatchTurnTimerTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox) because rooms
  # run under `Forka.GamesSupervisor`, and the tests fix `:match_draw` and the Games clock.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers,
    only: [fix_match_draw: 1, set_games_clock: 1, expire_turn!: 1, await_presence_diff: 2]

  import ForkaWeb.E2E.NoSideScroll

  alias Forka.Games
  alias Forka.Games.Presence
  alias Forka.Games.Repository
  alias Forka.Scope

  @phone [viewport: %{width: 375, height: 812}, is_mobile: true]

  setup do
    set_games_clock(~U[2030-01-01 12:00:00Z])
    :ok
  end

  defp insert_words do
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- ["guarda-chuva", "vento", "nuvem", "trovão"],
        do: insert(:word, text: text, category: cat)

    cat
  end

  # guarda-chuva first, the guest on turn first.
  defp start_match(game_id, owner, guest) do
    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game_id)

    fix_match_draw(
      player_order: [guest.id, owner.id],
      word_order: ["guarda-chuva", "vento", "nuvem", "trovão"]
    )

    :ok = Games.start_game(Scope.for_player(owner), game_id)
  end

  @tag browser_context_opts: @phone
  test "time picker fits a phone", %{conn: conn} do
    player = insert(:player, username: "carolinavitoriana")

    conn
    |> log_in(player)
    |> visit(~p"/rooms/new")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has(~s|#room-turn-seconds button[aria-checked="true"]|, text: "60 s")
    |> assert_has("#room-turn-seconds", text: "Sem limite")
    |> assert_no_side_scroll(screen: "room form with time picker", widths: [320, 375])
  end

  @tag browser_context_opts: @phone
  test "turn timer fits a phone", %{conn: conn} do
    cat = insert_words()
    owner = insert(:player, username: "maximilianoaugusto")
    guest = insert(:player, username: "bernardinoalberto")

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Inconstitucionalissimamente",
        max_players: 4,
        turn_seconds: 30,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    start_match(game.id, owner, guest)

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("h1#match-turn-heading", text: "Sua vez, bernardinoalberto!")
    |> assert_has("#match-turn-timer", text: "0:30")
    |> assert_no_side_scroll(screen: "match with turn timer", widths: [320, 375])
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "owner picks 30 s and a missed turn passes for both", %{conn: conn} = context do
    insert_words()
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")

    desktop =
      conn
      |> log_in(owner)
      |> visit(~p"/rooms/new")
      |> assert_has("[data-phx-main].phx-connected")
      |> fill_in("Nome da sala", with: "Noite de palavras")
      |> click_button(~s|#room-turn-seconds button[phx-value-option="30"]|, "30 s")
      |> assert_has(~s|#room-turn-seconds button[aria-checked="true"]|, text: "30 s")
      |> click_button("#room-form-submit", "Criar sala")
      |> assert_has("#start-match-button")

    game_id = Repository.seated_game_id(owner.id)
    start_match(game_id, owner, guest)

    desktop =
      desktop
      |> assert_has("#match-draw-stage")
      |> click_button("#draw-continue-button", "Bora jogar!")
      |> refute_has("#match-draw-stage")
      |> assert_has("h1#match-turn-heading", text: "Vez de bruno")
      |> assert_has(~s|#match-turn-timer[role="timer"]|, text: "0:30")

    :ok = Phoenix.PubSub.subscribe(Forka.PubSub, Presence.topic(game_id))

    phone =
      context
      |> second_session(%{browser_context_opts: @phone})
      |> log_in(guest)
      |> visit(~p"/rooms/#{game_id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, bruno!")
      |> assert_has("#match-turn-timer", text: "0:30")

    :ok = await_presence_diff(:joins, guest.id)
    expire_turn!(game_id)

    phone
    |> assert_has("h1#match-turn-heading", text: "Vez de lia")
    |> assert_has("#match-turn-timeout-notice", text: "Você ficou sem tempo e perdeu a vez.")
    |> assert_has("#match-viewer-rope", text: "6 de 6")
    |> assert_has("#match-turn-timer", text: "0:30")

    desktop
    |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
    |> assert_has("#match-turn-timeout-notice", text: "bruno ficou sem tempo e perdeu a vez.")
    |> assert_has(~s|#match-player-rope-md-#{guest.id}[aria-label="Corda: 6 de 6 tentativas"]|)
    |> assert_has("#match-turn-timer", text: "0:30")
  end
end
