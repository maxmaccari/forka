defmodule ForkaWeb.E2E.MatchOfflineTest do
  # Runs in Chromium (`mix test.e2e`). `async: false` (shared sandbox): it creates a room,
  # which starts a `Forka.Games.GameServer` outside the test's process tree.
  # Two sessions, no fixed waits: each step waits on visible state.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]

  alias Forka.{Games, Scope}
  alias PhoenixTest.Playwright.Config
  alias PlaywrightEx.Page

  @guest String.duplicate("W", 18)
  @words ~w(bolo suco pão mel)
  @connected "[data-phx-main].phx-connected"
  @right_o ~s|#match-keyboard button[data-letter="O"][aria-label*='certa']|

  # Closes the websocket and holds the client offline (as flash_banner_test.exs does).
  @drop_socket """
  () => {
    const socket = window.liveSocket.socket;
    const isWebSocket = socket.conn instanceof WebSocket;
    socket.cancelFallback();
    window.__forkaRestoreReconnect = {
      timerCalc: socket.reconnectTimer.timerCalc,
      longPollFallbackMs: socket.longPollFallbackMs
    };
    socket.longPollFallbackMs = undefined;
    socket.reconnectTimer.timerCalc = () => 60000;
    socket.conn.close();
    return isWebSocket;
  }
  """

  @restore_socket """
  () => {
    const socket = window.liveSocket.socket;
    const saved = window.__forkaRestoreReconnect;
    socket.reconnectTimer.timerCalc = saved.timerCalc;
    socket.longPollFallbackMs = saved.longPollFallbackMs;
    socket.reconnectTimer.reset();
    socket.reconnectTimer.scheduleTimeout();
  }
  """

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "offline mark comes and goes", %{conn: conn} = context do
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
      |> second_session(%{browser_context_opts: [viewport: %{width: 1280, height: 800}]})
      |> visit(~p"/rooms/#{game.id}/join")
      |> assert_has(@connected)
      |> click("#invite-guest-link")
      |> assert_has("#guest-name:focus")
      |> fill_in("Como a turma vai te chamar?", with: @guest)
      |> click_button("#guest-join-submit", "Entrar na sala")
      |> assert_path(room)
      |> assert_has(@connected)

    {:ok, %{players: players}} = Games.get_room_lobby(scope, game.id)
    %{id: guest_id} = Enum.find(players, &(&1.username == @guest))
    :ok = fix_match_draw(player_order: [guest_id, owner.id], word_order: @words)
    guest_mark = "#match-player-offline-#{guest_id}"
    owner_mark = "#match-player-offline-#{owner.id}"
    score = "#match-player-score-#{guest_id}"

    phone =
      phone
      |> assert_has("#room-lobby-player-#{guest_id}", text: @guest)
      |> click_button("#start-match-button", "Começar partida")
      |> enter_match(match)

    desktop = desktop |> enter_match(match) |> refute_has(owner_mark)
    phone = refute_has(phone, guest_mark)

    # A state the reconnect must keep: the guest hits O (two in bolo), 20 pts.
    desktop =
      desktop
      |> assert_has(~s|section#match-keyboard[data-disabled="false"]|)
      |> click(~s|#match-keyboard button[data-letter="O"]|)
      |> assert_has(@right_o)
      |> assert_has(score, text: "20 pts")

    phone = assert_has(phone, score, text: "20 pts")

    # Lost connection (guest, desktop): the phone sees the mark on the guest's card.
    desktop =
      desktop
      |> evaluate(@drop_socket, [is_function: true], fn web_socket? -> assert web_socket? end)
      |> assert_has("[data-phx-main].phx-client-error")

    phone =
      phone
      |> assert_has(guest_mark, text: "sem conexão")
      |> assert_phone_fit("#match-players-order")

    # Back: the mark goes, and the guest carries on where the match is.
    desktop =
      desktop
      |> evaluate(@restore_socket, is_function: true)
      |> assert_has(@connected)
      |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
      |> assert_has(score, text: "20 pts")
      |> assert_has(@right_o)
      |> refute_has(guest_mark)
      |> refute_has(owner_mark)

    phone = refute_has(phone, guest_mark)

    # EDGE-1: a real page reload; the mark clears on the phone and the state stays.
    desktop =
      desktop
      |> evaluate("window.forkaReloadProbe = true")
      |> reload_page()
      |> assert_has(@connected)
      |> evaluate(
        "window.forkaReloadProbe === undefined",
        &assert(&1 == true, "expected a real page reload")
      )
      |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
      |> assert_has(score, text: "20 pts")
      |> assert_has(@right_o)

    phone = phone |> refute_has(guest_mark) |> assert_has(score, text: "20 pts")

    # Closed browser (account, phone): the desktop sees the mark on lia's card.
    :ok = close_browser(phone)
    desktop = assert_has(desktop, owner_mark, text: "sem conexão")

    context
    |> second_session()
    |> log_in(owner)
    |> visit(match)
    |> assert_has(@connected)
    |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
    |> assert_has(score, text: "20 pts")
    |> refute_has(guest_mark)
    |> refute_has(owner_mark)

    refute_has(desktop, owner_mark)
  end

  defp enter_match(session, path) do
    session
    |> assert_path(path)
    |> assert_has(@connected)
    |> assert_has("#match-draw-stage")
    |> click_button("#draw-continue-button", "Bora jogar!")
    |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
  end

  # Closing the page ends the tab and its LiveView websocket while keeping the BrowserContext
  # alive so Playwright tracing stops cleanly in on_exit under PW_TRACE=true.
  defp close_browser(session) do
    assert {:ok, _} =
             Page.close(session.page_id, timeout: Config.global(:timeout))

    :ok
  end

  defp assert_phone_fit(session, anchor) do
    session = assert_has(session, anchor)

    try do
      for theme <- ["light", "dark"], width <- [320, 375] do
        resize_phone(session, width)
        theme_script = "() => document.documentElement.dataset.theme = '#{theme}'"

        evaluate(session, theme_script, [is_function: true], fn updated ->
          assert updated == theme
        end)

        evaluate(session, overflow_probe(), [is_function: true], fn report ->
          assert report["width"] == width
          assert report["count"] > 0
          assert report["scroll"] <= width, "offline #{theme} scrolls at #{width}px"

          assert report["clipped"] == [],
                 "offline #{theme} clips at #{width}px: #{inspect(report["clipped"])}"
        end)
      end
    after
      resize_phone(session, 375)

      evaluate(
        session,
        "() => delete document.documentElement.dataset.theme",
        [is_function: true],
        fn _ -> :ok end
      )
    end

    session
  end

  defp resize_phone(session, width) do
    unwrap(session, fn %{page_id: page_id} ->
      response =
        PlaywrightEx.send(
          %{
            guid: page_id,
            method: :set_viewport_size,
            params: %{viewportSize: %{width: width, height: 812}}
          },
          timeout: 5_000
        )

      refute match?(%{error: _}, response)
    end)
  end

  defp overflow_probe do
    """
    async () => {
      await document.fonts.ready;
      const finite = document.getAnimations().filter((a) => a.effect && a.effect.getComputedTiming().iterations !== Infinity);
      await Promise.all(finite.map((a) => a.finished.catch(() => null)));
      await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
      const root = document.documentElement;
      const candidates = document.querySelectorAll("main *, #match-shell *, [aria-modal=true] *, [aria-modal=true]");
      const clipped = Array.from(candidates).filter((el) => {
        if (!(el instanceof HTMLElement) || !el.checkVisibility({checkVisibilityCSS: true}) ||
            el.clientWidth <= 1 || el.matches("input, textarea") ||
            el.closest("[aria-hidden=true], [inert], .sr-only")) return false;
        const clips = ["hidden", "clip"].includes(getComputedStyle(el).overflowX);
        const sheetPanel = el.id.endsWith("-container") && el.closest("[aria-modal=true]");
        return (clips || sheetPanel) && el.scrollWidth > el.clientWidth;
      }).map((el) => `${el.id || el.tagName.toLowerCase()} ${el.scrollWidth}>${el.clientWidth}`);
      return {width: screen.width, scroll: root.scrollWidth, count: candidates.length, clipped};
    }
    """
  end
end
