defmodule ForkaWeb.E2E.MatchMoveLogTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]

  alias Forka.Games
  alias Forka.Scope
  alias PhoenixTest.Playwright.Config
  alias PlaywrightEx.{Connection, Supervisor}

  defp stage_match(opts \\ []) do
    words = Keyword.get(opts, :words, ["lição", "vento", "nuvem", "trovão"])
    p1_name = Keyword.get(opts, :p1_name, "bruno")
    p2_name = Keyword.get(opts, :p2_name, "lia")
    p1 = insert(:player, username: p1_name)
    p2 = insert(:player, username: p2_name)
    cat = insert(:category, name: "Escola", language: "pt")

    for text <- words, do: insert(:word, text: text, category: cat, hint: "Dica secreta")

    {:ok, game} =
      Games.create_game(p2.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    p1_scope = Scope.for_player(p1)
    p2_scope = Scope.for_player(p2)
    {:ok, :joined} = Games.join_room(p1_scope, game.id)
    p3 = join_third_player(game, Keyword.get(opts, :p3_name))
    player_order = Enum.map(Enum.reject([p1, p2, p3], &is_nil/1), & &1.id)
    fix_match_draw(player_order: player_order, word_order: words)
    :ok = Games.start_game(p2_scope, game.id)

    %{game: game, p1: p1, p2: p2, p3: p3, p1_scope: p1_scope, p2_scope: p2_scope}
  end

  defp join_third_player(_game, nil), do: nil

  defp join_third_player(game, username) do
    player = insert(:player, username: username)
    {:ok, :joined} = Games.join_room(Scope.for_player(player), game.id)
    player
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "move log lists newest first, live and after reload", %{conn: conn} = context do
    %{game: game, p1: p1, p2: p2} = stage_match()

    p1_session =
      conn
      |> log_in(p1)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-move-log-heading", text: "Lances")
      |> assert_has("#match-move-log-empty", text: "Nenhum lance ainda.")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, bruno!")

    p2_session =
      context
      |> second_session(%{browser_context_opts: [viewport: %{width: 1280, height: 800}]})
      |> log_in(p2)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-move-log-heading", text: "Lances")
      |> assert_has("#match-move-log-empty", text: "Nenhum lance ainda.")
      |> assert_has("h1#match-turn-heading", text: "Vez de bruno")

    # Player 1 guesses right letter C (+10, keeps turn), then misses X (passes turn to Player 2)
    p1_session =
      p1_session
      |> click(~s|#match-keyboard button[data-letter="C"]|)
      |> assert_has("#match-move-log li[data-move-tick]", text: "bruno chutou C")
      |> click(~s|#match-keyboard button[data-letter="X"]|)
      |> assert_has("h1#match-turn-heading", text: "Vez de lia")

    # Player 2 sees both moves live with no reload, then guesses wrong letter Z
    p2_session =
      p2_session
      |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
      |> click(~s|#match-keyboard button[data-letter="Z"]|)
      |> assert_has("h1#match-turn-heading", text: "Vez de bruno")

    p1_session = assert_has(p1_session, "h1#match-turn-heading", text: "Sua vez, bruno!")

    # Both browsers show the exact same moves in newest-first order with no reload
    expected = [
      "lia chutou Z errou",
      "bruno chutou X errou",
      "bruno chutou C +10"
    ]

    for session <- [p1_session, p2_session] do
      assert_log_order(session, expected)
    end

    # Player 2 reloads and sees the same moves made so far from server state
    p2_session
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    # The match loads after the socket connects.
    |> assert_has("#match-move-log li[data-move-tick]", text: "lia chutou Z")
    |> assert_log_order(expected)
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "eliminated player's log grows live across words", %{conn: conn} = context do
    # Three players need six words (two each).
    words = ["lição", "vento", "nuvem", "trovão", "praia", "campo"]
    %{game: game, p1: bruno, p2: lia, p3: caio} = stage_match(p3_name: "caio", words: words)
    desktop = %{browser_context_opts: [viewport: %{width: 1280, height: 800}]}

    [watcher, lia_session, caio_session] =
      for {session, player} <- [
            {conn, bruno},
            {second_session(context, desktop), lia},
            {second_session(context, desktop), caio}
          ] do
        session
        |> log_in(player)
        |> visit(~p"/rooms/#{game.id}/match")
        |> assert_has("[data-phx-main].phx-connected")
        |> assert_has("#match-move-log-empty", text: "Nenhum lance ainda.")
      end

    # Bruno scores once, then gives up: out for the whole Match, still on the Match screen.
    watcher =
      watcher
      |> click(~s|#match-keyboard button[data-letter="C"]|)
      |> assert_has("#match-move-log li[data-move-tick]", text: "bruno chutou C")
      |> click_button("#match-menu-button", "Menu da partida")
      |> click_button("#match-menu-give-up-button", "Desistir da partida")
      |> click_button("#give-up-confirm-button", "Desistir")
      |> assert_has("h1#match-turn-heading", text: "Você está assistindo · vez de lia")
      |> evaluate("window.__noReload = true")

    # A reload would drop the marker: each move below must arrive over the live socket.
    log = ["bruno chutou C +10"]

    lia_session =
      lia_session
      |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
      |> click(~s|#match-keyboard button[data-letter="X"]|)

    log = ["lia chutou X errou" | log]
    watcher = assert_live_log(watcher, log)

    caio_session =
      caio_session
      |> assert_has("h1#match-turn-heading", text: "Sua vez, caio!")
      |> click(~s|#match-keyboard button[data-letter="L"]|)

    log = ["caio chutou L +10" | log]
    watcher = assert_live_log(watcher, log)

    # Caio solves "lição" (C, L already open) and the next word starts.
    caio_session = click(caio_session, ~s|#match-keyboard button[data-letter="I"]|)
    log = ["caio chutou I +10" | log]
    watcher = assert_live_log(watcher, log)

    caio_session = click(caio_session, ~s|#match-keyboard button[data-letter="A"]|)
    log = ["caio chutou A +10" | log]
    watcher = assert_live_log(watcher, log)

    caio_session
    |> click(~s|#match-keyboard button[data-letter="O"]|)
    |> click_button("#word-complete-continue-button", "Próxima palavra")

    log = ["caio chutou O +60" | log]

    watcher =
      watcher
      |> click_button("#word-complete-continue-button", "Próxima palavra")
      |> assert_has("#match-word-progress", text: "Palavra 2 de 6")
      |> assert_live_log(log)

    # Word 2 ("vento") opens with lia, next in the starting order after bruno.
    _ =
      lia_session
      |> click_button("#word-complete-continue-button", "Próxima palavra")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
      |> click(~s|#match-keyboard button[data-letter="V"]|)

    assert_live_log(watcher, ["lia chutou V +10" | log])
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "phone 320px hides log", %{conn: conn} do
    assert_phone_hides_log(conn, 320)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "phone 375px hides log", %{conn: conn} do
    assert_phone_hides_log(conn, 375)
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "long log scrolls in panel", %{conn: conn} do
    %{game: game, p1: p1} = stage_long_match()

    session =
      conn
      |> log_in(p1)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-word-progress", text: "Palavra 2 de 4")
      |> assert_panel_scrolls_with_newest_visible(20, "D")

    # One more live guess keeps newest move at top and in view with no page scroll,
    # then Tab reaches the list with visible focus and keyboard scrolling works.
    session
    |> click(~s|#match-keyboard button[data-letter="A"]|)
    |> assert_has(~s|#match-keyboard button[data-letter="A"][disabled]|)
    |> assert_panel_scrolls_with_newest_visible(21, "A")
    |> press("#match-keyboard-shortcuts-toggle", "Tab")
    |> assert_log_keyboard_focus()
    |> page_press("PageDown")
    |> assert_log_keyboard_scrolled()
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 600}]
  test "short xl viewport keeps board", %{conn: conn} do
    %{game: game, p1: p1} = stage_long_match()

    conn
    |> log_in(p1)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-keyboard [data-keyboard-desktop-note]")
    |> evaluate(
      """
      () => {
        const doc = document.documentElement;
        const header = document.querySelector('header[data-match-header]');
        const stage = document.querySelector('#match-stage');
        const banner = document.querySelector('#match-turn-banner');
        const word = document.querySelector('#match-first-word');
        const tiles = document.querySelector('#match-word-tiles');
        const rope = document.querySelector('#match-viewer-rope');
        const kb = document.querySelector('#match-keyboard');
        const keys = Array.from(kb.querySelectorAll('button[data-letter]'));
        const keyRects = keys.map((k) => k.getBoundingClientRect());
        const firstRowTop = Math.round(keyRects[0].top);
        const firstRowCount = keyRects.filter((r) => Math.abs(Math.round(r.top) - firstRowTop) <= 2).length;
        const panel = document.querySelector('#match-move-log-panel');
        const list = document.querySelector('#match-move-log');
        return {
          innerWidth: window.innerWidth,
          docScrollWidth: doc.scrollWidth,
          headerBottom: header.getBoundingClientRect().bottom,
          bannerTop: banner.getBoundingClientRect().top,
          bannerBottom: banner.getBoundingClientRect().bottom,
          wordTop: word.getBoundingClientRect().top,
          wordBottom: word.getBoundingClientRect().bottom,
          tilesTop: tiles.getBoundingClientRect().top,
          tilesBottom: tiles.getBoundingClientRect().bottom,
          ropeTop: rope.getBoundingClientRect().top,
          ropeBottom: rope.getBoundingClientRect().bottom,
          kbTop: kb.getBoundingClientRect().top,
          firstRowCount,
          stageHeight: stage.getBoundingClientRect().height,
          panelHeight: panel.getBoundingClientRect().height,
          listScrollHeight: list.scrollHeight,
          listClientHeight: list.clientHeight,
          listScrollWidth: list.scrollWidth,
          listClientWidth: list.clientWidth
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["docScrollWidth"] <= m["innerWidth"], "horizontal overflow: #{inspect(m)}"
        assert m["firstRowCount"] == 13, "keyboard lost 13-key width: #{inspect(m)}"

        assert m["bannerTop"] >= m["headerBottom"] - 1,
               "turn banner clipped above header: #{inspect(m)}"

        assert m["bannerBottom"] <= m["wordTop"] + 1,
               "turn banner overlaps word section: #{inspect(m)}"

        assert m["tilesTop"] >= m["bannerBottom"] - 1,
               "word tiles spill over banner: #{inspect(m)}"

        assert m["tilesBottom"] <= m["ropeTop"] + 1, "word tiles spill over rope: #{inspect(m)}"
        assert m["wordBottom"] <= m["ropeTop"] + 1, "word section overlaps rope: #{inspect(m)}"
        assert m["ropeBottom"] <= m["kbTop"] + 1, "rope overlaps keyboard: #{inspect(m)}"

        assert m["panelHeight"] <= m["stageHeight"] + 1,
               "log panel stretched stage: #{inspect(m)}"

        assert m["listScrollWidth"] <= m["listClientWidth"], "log overflowed X: #{inspect(m)}"

        assert m["listScrollHeight"] > m["listClientHeight"],
               "expected log to scroll: #{inspect(m)}"
      end
    )
  end

  defp stage_long_match do
    staged =
      stage_match(
        words: ["desenvolvimentista", "computador", "algoritmo", "programa"],
        p1_name: "alexandrinomuito"
      )

    %{game: game, p1_scope: p1_scope, p2_scope: p2_scope} = staged

    # Stage 20 moves across word 1 -> word 2 (hits + misses + word completion + heal)
    for letter <- ~w(d e s n v o l i m t),
        do: :ok = Games.guess(p1_scope, game.id, letter)

    :ok = Games.guess(p1_scope, game.id, "z")
    :ok = Games.guess(p2_scope, game.id, "x")
    # Complete word 1 with "a" (heals p1, opens word 2 "computador" with p2)
    :ok = Games.guess(p1_scope, game.id, "a")
    # p2 misses "z" (move 14) so p1 takes the next 6 hits (20 total, newest "D", p1 on turn)
    :ok = Games.guess(p2_scope, game.id, "z")

    for letter <- ~w(c o m p u d),
        do: :ok = Games.guess(p1_scope, game.id, letter)

    staged
  end

  # `assert_log_order/2` reads the DOM once, so wait for the newest entry first.
  defp assert_live_log(session, [newest | _] = expected_lines) do
    [username, _, letter | _] = String.split(newest)

    session
    |> assert_has("#match-move-log li[data-move-tick]", text: "#{username} chutou #{letter}")
    |> assert_log_order(expected_lines)
    |> assert_not_reloaded()
  end

  defp assert_not_reloaded(session) do
    evaluate(session, "window.__noReload === true", fn kept? ->
      assert kept?, "the page reloaded: the log was not updated live"
    end)
  end

  defp assert_log_order(session, expected_lines) do
    evaluate(
      session,
      """
      () => {
        const panel = document.querySelector('#match-move-log-panel');
        const empty = document.querySelector('#match-move-log-empty');
        const items = Array.from(document.querySelectorAll('#match-move-log > li[data-move-tick]'));
        const visibleText = (li) =>
          Array.from(li.children)
            .filter((el) => el.getAttribute('aria-hidden') !== 'true')
            .map((el) => el.textContent.replace(/\\s+/g, ' ').trim())
            .join(' ');
        return {
          panelVisible: getComputedStyle(panel).display !== 'none',
          emptyHidden: getComputedStyle(empty).display === 'none',
          lines: items.map(visibleText)
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["panelVisible"]
        assert m["emptyHidden"]
        assert m["lines"] == expected_lines
      end
    )
  end

  defp assert_phone_hides_log(conn, width) do
    %{game: game, p1: p1, p1_scope: p1_scope} = stage_match()
    :ok = Games.guess(p1_scope, game.id, "c")

    conn
    |> log_in(p1)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    # The match loads after the socket connects.
    |> assert_has("h1#match-turn-heading")
    |> evaluate(
      """
      () => {
        const panel = document.querySelector('#match-move-log-panel');
        const r = panel.getBoundingClientRect();
        return {
          innerWidth: window.innerWidth,
          docScrollWidth: document.documentElement.scrollWidth,
          panelDisplay: getComputedStyle(panel).display,
          panelWidth: r.width,
          panelHeight: r.height
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == width
        assert m["docScrollWidth"] <= width, "phone overflow at #{width}px: #{inspect(m)}"
        assert m["panelDisplay"] == "none"
        assert m["panelWidth"] == 0
        assert m["panelHeight"] == 0
      end
    )
  end

  defp assert_panel_scrolls_with_newest_visible(session, expected_count, newest_letter) do
    evaluate(
      session,
      """
      () => {
        const doc = document.documentElement;
        const list = document.querySelector('#match-move-log');
        const items = Array.from(list.querySelectorAll('li[data-move-tick]'));
        const newest = items[0];
        const listRect = list.getBoundingClientRect();
        const newestRect = newest.getBoundingClientRect();
        return {
          innerWidth: window.innerWidth,
          innerHeight: window.innerHeight,
          docScrollWidth: doc.scrollWidth,
          docScrollHeight: doc.scrollHeight,
          count: items.length,
          newestText: newest.textContent.replace(/\\s+/g, ' ').trim(),
          listScrollHeight: list.scrollHeight,
          listClientHeight: list.clientHeight,
          listScrollWidth: list.scrollWidth,
          listClientWidth: list.clientWidth,
          listScrollTop: list.scrollTop,
          newestTop: newestRect.top,
          newestBottom: newestRect.bottom,
          listTop: listRect.top,
          listBottom: listRect.bottom
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["count"] == expected_count
        assert m["newestText"] =~ "chutou #{newest_letter}"
        assert m["docScrollWidth"] <= m["innerWidth"], "horizontal overflow: #{inspect(m)}"
        assert m["docScrollHeight"] <= m["innerHeight"], "page scrolled vertically: #{inspect(m)}"
        assert m["listScrollWidth"] <= m["listClientWidth"], "log overflowed X: #{inspect(m)}"

        assert m["listScrollHeight"] > m["listClientHeight"],
               "expected log to scroll: #{inspect(m)}"

        assert m["listScrollTop"] == 0
        assert m["newestTop"] >= m["listTop"] - 1
        assert m["newestBottom"] <= m["listBottom"] + 1
      end
    )
  end

  defp assert_log_keyboard_focus(session) do
    evaluate(
      session,
      """
      () => {
        const list = document.querySelector('#match-move-log');
        const active = document.activeElement;
        const style = getComputedStyle(list);
        return {
          activeId: active ? active.id : null,
          tabIndexAttr: list.getAttribute('tabindex'),
          ariaLabelledby: list.getAttribute('aria-labelledby'),
          focusVisible: list.matches(':focus-visible'),
          outlineStyle: style.outlineStyle,
          outlineWidth: parseFloat(style.outlineWidth) || 0,
          outlineOffset: style.outlineOffset
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["activeId"] == "match-move-log",
               "expected Tab to reach #match-move-log, got: #{inspect(m)}"

        assert m["tabIndexAttr"] == "0",
               "expected tabindex=\"0\" on #match-move-log, got: #{inspect(m)}"

        assert m["ariaLabelledby"] == "match-move-log-heading",
               "expected aria-labelledby=\"match-move-log-heading\", got: #{inspect(m)}"

        assert m["focusVisible"],
               "expected :focus-visible on #match-move-log, got: #{inspect(m)}"

        assert m["outlineStyle"] == "solid" and m["outlineWidth"] >= 2 and
                 m["outlineOffset"] == "2px",
               "expected [tabindex]:focus-visible ring on #match-move-log, got: #{inspect(m)}"
      end
    )
  end

  defp assert_log_keyboard_scrolled(session) do
    evaluate(
      session,
      """
      () => new Promise((resolve) => {
        requestAnimationFrame(() => {
          requestAnimationFrame(() => {
            const list = document.querySelector('#match-move-log');
            resolve({
              activeId: document.activeElement ? document.activeElement.id : null,
              scrollTop: list.scrollTop
            });
          });
        });
      })
      """,
      [is_function: true],
      fn m ->
        assert m["activeId"] == "match-move-log"

        assert m["scrollTop"] > 0,
               "expected PageDown to scroll #match-move-log, got: #{inspect(m)}"
      end
    )
  end

  defp page_press(session, key) do
    timeout = Config.global(:timeout)
    conn = Supervisor.connection_name()

    for method <- [:keyboard_down, :keyboard_up] do
      resp =
        Connection.send(
          conn,
          %{guid: session.page_id, method: method, params: %{key: key}},
          timeout
        )

      refute Map.has_key?(resp, :error),
             "Playwright #{method}(#{inspect(key)}) failed: #{inspect(resp)}"
    end

    session
  end
end
