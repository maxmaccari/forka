defmodule ForkaWeb.E2E.NoSideScrollTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  #
  # Each test fills one screen with worst-case valid content and checks it at
  # 320px and 375px: the turn-order draw, the live Match board and the
  # "Todo mundo caiu!" sheet (a long-named sole leader) with the ended board.
  use ForkaWeb.E2ECase, async: false

  import ForkaWeb.E2E.NoSideScroll
  import Forka.WorstCaseContent

  alias Forka.Games
  alias Forka.Scope

  @phone [viewport: %{width: 375, height: 812}, is_mobile: true]

  @tag browser_context_opts: @phone
  test "turn-order draw with six long names has no side scroll", %{conn: conn} do
    %{game: game, owner: owner} = stage_lobby(word_11(), 6)

    conn
    |> log_in(owner)
    |> visit(~p"/rooms/#{game.id}")
    |> assert_has("[data-phx-main].phx-connected")
    |> click_button("#start-match-button", "Começar partida")
    |> assert_path(~p"/rooms/#{game.id}/match")
    |> assert_has("#match-draw-stage")
    |> assert_has("#draw-continue-button:not([disabled])")
    |> assert_pt_br()
    |> assert_no_side_scroll(screen: "turn-order draw, 6 players", widths: [320, 375])
  end

  for {label, word} <- [{"10-letter", :word_10}, {"11-letter", :word_11}] do
    @tag browser_context_opts: @phone
    test "match board with #{label} word has no side scroll", %{conn: conn} do
      %{game: game, guests: [guest]} =
        stage_started_match(apply(Forka.WorstCaseContent, unquote(word), []))

      conn
      |> log_in(guest)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-word-tiles")
      |> assert_pt_br()
      |> assert_no_side_scroll(screen: "match board, #{unquote(label)} word")
    end
  end

  @tag browser_context_opts: @phone
  test "all-out sheet and ended board have no side scroll", %{conn: conn} do
    %{game: game, owner: owner, guests: [guest]} = stage_started_match(word_11())
    owner_scope = Scope.for_player(owner)
    guest_scope = Scope.for_player(guest)

    # The guest scores one letter, then both miss five times each; one miss from each is left.
    scopes = %{owner: owner_scope, guest: guest_scope}

    for {who, letter} <-
          [owner: "b", guest: "p", guest: "d", owner: "e", guest: "f", owner: "h", guest: "i"] ++
            [owner: "j", guest: "k", owner: "l", guest: "n"] do
      :ok = Games.guess(scopes[who], game.id, letter)
    end

    session =
      conn
      |> log_in(owner)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> click(~s|#match-keyboard button[data-letter="Q"]|)
      |> assert_has("#match-eliminated-stage")
      |> assert_pt_br()
      |> assert_no_side_scroll(screen: "Fora desta palavra sheet")

    # Both players give up -> :game_over ("Todo mundo caiu!") opens all-out sheet
    :ok = Games.give_up_game(owner_scope, game.id)
    :ok = Games.give_up_game(guest_scope, game.id)

    session
    |> assert_has("#match-all-out-stage")
    |> assert_has("#all-out-subtitle", text: guest.username)
    |> assert_pt_br()
    |> assert_no_side_scroll(screen: "all-out sheet")
    |> click_button("#all-out-continue-button", "Ver placar final")
    |> refute_has("#match-all-out-stage")
    |> assert_has("h1#match-results-heading", text: "Todo mundo caiu!")
    |> assert_no_side_scroll(screen: "ended board after all-out")
  end
end
