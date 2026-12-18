defmodule ForkaWeb.E2E.MatchOfflineSkipTest do
  # Runs in Chromium (`mix test.e2e`). `async: false` (shared sandbox): it creates a room,
  # which starts a `Forka.Games.GameServer` outside the test's process tree, and fixes
  # :match_draw and the Games clock. No fixed waits: each step waits on visible state.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1, set_games_clock: 1, expire_turn!: 1]
  import ForkaWeb.E2E.NoSideScroll

  alias Forka.{Games, Scope}
  alias PhoenixTest.Playwright.Config
  alias PlaywrightEx.Page

  @phone [viewport: %{width: 375, height: 812}, is_mobile: true]
  @desktop %{browser_context_opts: [viewport: %{width: 1280, height: 800}]}
  @connected "[data-phx-main].phx-connected"
  @long "bernardinoalberto"
  @words ~w(bolo suco pão mel)

  setup do
    set_games_clock(~U[2030-01-01 12:00:00Z])
    :ok
  end

  @tag browser_context_opts: @phone
  test "a guest who closed the browser loses the turn after a countdown everyone sees",
       %{conn: conn} = context do
    %{game: game, guest_id: guest_id, phone: phone, desktop: desktop, match: match} =
      start_guest_room(conn, context, :owner_first)

    guest_mark = "#match-player-offline-#{guest_id}"
    phone = enter_match(phone, match)

    desktop =
      desktop |> enter_match(match) |> assert_has("h1#match-turn-heading", text: "Vez de lia")

    phone = refute_has(phone, guest_mark)

    # The guest disconnects (closes the browser) during lia's turn.
    :ok = close_browser(desktop)
    phone = assert_has(phone, guest_mark, text: "sem conexão")

    # Their turn comes: lia misses (no Z in bolo) and the guest's countdown starts.
    phone =
      phone
      |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
      |> refute_has("#match-turn-timer")
      |> click(~s|#match-keyboard button[data-letter="Z"]|)
      |> assert_has("h1#match-turn-heading", text: "Vez de #{@long}")
      |> assert_has(~s|#match-turn-timer[role="timer"]|, text: "0:30")
      |> assert_has(
        "#match-offline-turn-notice",
        text: "#{@long} caiu da conexão. Se não voltar em 0:30, a vez passa para lia."
      )
      |> assert_in_view(["#match-turn-timer", "#match-offline-turn-notice"])
      |> assert_no_side_scroll(screen: "offline turn countdown", widths: [320, 375])

    # The countdown ends: lia plays again, and the skip is explained.
    expire_turn!(game.id)

    phone
    |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
    |> assert_has("#match-turn-timeout-notice",
      text: "#{@long} estava sem conexão e perdeu a vez."
    )
    |> refute_has("#match-offline-turn-notice")
    |> refute_has("#match-turn-timer")
    |> assert_has("#match-viewer-rope", text: "5 de 6")
    |> assert_in_view(["#match-turn-timeout-notice", ~s|#match-keyboard button[data-letter="A"]|])
    |> assert_no_side_scroll(screen: "offline turn skipped", widths: [320, 375])
  end

  @tag browser_context_opts: @phone
  test "guest drop on draw shows countdown then returns play", %{conn: conn} = context do
    %{game: game, owner: owner, phone: phone, desktop: desktop, match: match} =
      start_guest_room(conn, context, :guest_first)

    phone =
      phone
      |> assert_path(match)
      |> assert_has(@connected)
      |> assert_has("#match-draw-stage")
      |> refute_has("#match-turn-timer")
      |> refute_has("#match-offline-turn-notice")

    _desktop =
      desktop
      |> assert_path(match)
      |> assert_has(@connected)
      |> assert_has("#match-draw-stage")

    # Guest closes the browser while host stays on the draw.
    :ok = close_browser(desktop)

    phone =
      phone
      |> assert_has("#match-draw-stage")
      |> assert_has(~s|#match-turn-timer[role="timer"]|, text: "0:30")
      |> assert_has(
        "#match-offline-turn-notice",
        text: "#{@long} caiu da conexão. Se não voltar em 0:30, a vez passa para lia."
      )
      |> assert_in_view(["#match-turn-timer", "#match-offline-turn-notice"])
      |> assert_no_side_scroll(screen: "draw offline countdown", widths: [320, 375])

    # Deadline expires while host is on the draw; play returns to lia once she enters the board.
    expire_turn!(game.id)

    phone
    |> assert_has("#match-draw-stage")
    |> refute_has("#match-offline-turn-notice")
    |> refute_has("#match-turn-timer")
    |> click_button("#draw-continue-button", "Bora jogar!")
    |> refute_has("#match-draw-stage")
    |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
    |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
    |> assert_has("#match-turn-timeout-notice",
      text: "#{@long} estava sem conexão e perdeu a vez."
    )
    |> click(~s|#match-keyboard button[data-letter="B"]|)
    |> assert_has("#match-player-score-#{owner.id}", text: "10 pts")
  end

  defp start_guest_room(conn, context, order) do
    owner = insert(:player, username: "lia")
    category = insert(:category, name: "Escola", language: "pt")
    for word <- @words, do: insert(:word, text: word, category: category)
    scope = Scope.for_player(owner)

    {:ok, game} =
      Games.create_room(scope, %{
        name: "Sala da Lia",
        max_players: 2,
        turn_seconds: nil,
        word_options: %{language: "pt", category_ids: [category.id]}
      })

    room = ~p"/rooms/#{game.id}"
    match = ~p"/rooms/#{game.id}/match"
    phone = conn |> log_in(owner) |> visit(room) |> assert_has(@connected)

    desktop =
      context
      |> second_session(@desktop)
      |> visit(~p"/rooms/#{game.id}/join")
      |> assert_has(@connected)
      |> click("#invite-guest-link")
      |> assert_has("#guest-name:focus")
      |> fill_in("Como a turma vai te chamar?", with: @long)
      |> click_button("#guest-join-submit", "Entrar na sala")
      |> assert_path(room)
      |> assert_has(@connected)

    {:ok, %{players: players}} = Games.get_room_lobby(scope, game.id)
    %{id: guest_id} = Enum.find(players, &(&1.username == @long))

    player_order =
      case order do
        :owner_first -> [owner.id, guest_id]
        :guest_first -> [guest_id, owner.id]
      end

    :ok = fix_match_draw(player_order: player_order, word_order: @words)

    phone =
      phone
      |> assert_has("#room-lobby-player-#{guest_id}", text: @long)
      |> click_button("#start-match-button", "Começar partida")

    %{
      game: game,
      owner: owner,
      guest_id: guest_id,
      phone: phone,
      desktop: desktop,
      match: match
    }
  end

  defp enter_match(session, path) do
    session
    |> assert_path(path)
    |> assert_has(@connected)
    |> assert_has("#match-draw-stage")
    |> click_button("#draw-continue-button", "Bora jogar!")
    |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
  end

  # Every selector is inside the phone's viewport at the same time, with no scrolling.
  # Waits for finite animations (such as status_toast's .forka-pop scale) to settle first.
  defp assert_in_view(session, selectors) do
    script = """
    async () => {
      const finite = document.getAnimations().filter((a) => a.effect && a.effect.getComputedTiming().iterations !== Infinity);
      await Promise.all(finite.map((a) => a.finished.catch(() => null)));
      await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
      return #{Jason.encode!(selectors)}.filter((selector) => {
        const box = document.querySelector(selector)?.getBoundingClientRect();
        return !box || box.top < 0 || box.left < 0 ||
          box.bottom > window.innerHeight || box.right > window.innerWidth;
      });
    }
    """

    evaluate(session, script, [is_function: true], fn outside ->
      assert outside == [], "not in view at 375x812: #{inspect(outside)}"
    end)
  end

  # Closing the page ends the tab and its LiveView websocket while keeping the BrowserContext
  # alive so Playwright tracing stops cleanly in on_exit under PW_TRACE=true.
  defp close_browser(session) do
    assert {:ok, _} = Page.close(session.page_id, timeout: Config.global(:timeout))
    :ok
  end
end
