defmodule ForkaWeb.E2E.MatchTurnTimerTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox) because rooms
  # run under `Forka.GamesSupervisor`, and the tests fix `:match_draw` and the Games clock.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1, set_games_clock: 1, expire_turn!: 1]
  import ForkaWeb.E2E.NoSideScroll

  alias Forka.Games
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
end
