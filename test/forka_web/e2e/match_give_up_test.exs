defmodule ForkaWeb.E2E.MatchGiveUpTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]

  alias Forka.Games
  alias Forka.Scope
  alias PhoenixTest.Playwright.Config
  alias PlaywrightEx.BrowserContext

  defp stage_match(opts \\ []) do
    word_1 = Keyword.get(opts, :word_1, "lição")
    room_name = Keyword.get(opts, :room_name, "Noite de palavras")
    p1_letters = Keyword.get(opts, :p1_letters, ~w(c a))

    p1 = insert(:player, username: "lia")
    p2 = insert(:player, username: "bruno")
    cat = insert(:category, name: "Escola", language: "pt")

    for text <- [word_1, "vento", "nuvem", "trovão"],
        do: insert(:word, text: text, category: cat, hint: "Dica secreta")

    {:ok, game} =
      Games.create_game(p1.id, %{
        name: room_name,
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    p1_scope = Scope.for_player(p1)
    p2_scope = Scope.for_player(p2)
    {:ok, :joined} = Games.join_room(p2_scope, game.id)

    fix_match_draw(
      player_order: [p1.id, p2.id],
      word_order: [word_1, "vento", "nuvem", "trovão"]
    )

    :ok = Games.start_game(p1_scope, game.id)
    for l <- p1_letters, do: :ok = Games.guess(p1_scope, game.id, l)

    %{game: game, p1: p1, p2: p2}
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "give-up locks the score and passes the turn on", %{conn: conn} = context do
    %{game: game, p1: p1, p2: p2} = stage_match()

    p1_session =
      conn
      |> log_in(p1)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
      |> assert_has("#match-player-score-#{p1.id}", text: "20 pts")

    p2_session =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> log_in(p2)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("h1#match-turn-heading", text: "Vez de lia")

    # Open menu -> rules shown -> choose give up -> confirm focuses Cancel -> cancel changes nothing
    p1_session =
      p1_session
      |> click_button("#match-menu-button", "Menu da partida")
      |> assert_has("#match-menu-sheet-container")
      |> assert_has("#match-menu-rules", text: "10 pontos por letra e você joga de novo.")
      |> assert_has("#match-menu-rules", text: "a corda desgasta e a vez passa.")
      |> assert_has("#match-menu-rules", text: "bônus de 10 por letra e corda nova.")
      |> assert_has("#match-menu-rules",
        text: "A ordem gira a cada palavra: quem vem depois na ordem começa a próxima."
      )
      |> click_button("#match-menu-give-up-button", "Desistir da partida")
      |> refute_has("#match-menu-sheet-container")
      |> assert_has("#match-give-up-sheet")
      |> assert_has("#give-up-heading", text: "Desistir da partida?")
      |> assert_has("#give-up-description", text: "seus 20 pontos ficam travados")
      |> assert_has("#give-up-cancel-button:focus")
      |> evaluate(
        "() => getComputedStyle(document.body).overflow",
        [is_function: true],
        fn overflow -> assert overflow == "hidden" end
      )
      |> click_button("#give-up-cancel-button", "Continuar jogando")
      |> refute_has("#match-give-up-sheet")
      |> assert_has("#match-menu-button:focus")
      |> evaluate(
        "() => getComputedStyle(document.body).overflow",
        [is_function: true],
        fn overflow -> refute overflow == "hidden" end
      )
      |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
      |> assert_has("#match-viewer-rope", text: "6 de 6")
      |> assert_has("#match-player-score-#{p1.id}", text: "20 pts")
      |> assert_has(~s|section#match-keyboard[data-disabled="false"]|)

    p2_session = assert_has(p2_session, "h1#match-turn-heading", text: "Vez de lia")

    # Give up again and confirm -> p1 out with locked points, neutral wait copy, both browsers show p2 on turn
    p1_session =
      p1_session
      |> click_button("#match-menu-button", "Menu da partida")
      |> click_button("#match-menu-give-up-button", "Desistir da partida")
      |> click_button("#give-up-confirm-button", "Desistir")
      |> refute_has("#match-give-up-sheet")
      |> refute_has("#match-eliminated-stage")
      |> assert_has("#match-menu-button:focus")
      |> assert_has("#match-give-up-notice", text: "Você desistiu. Seus pontos ficaram travados.")
      |> assert_has("h1#match-turn-heading", text: "Você está assistindo · vez de bruno")
      |> assert_has("#match-player-#{p1.id}", text: "Fora")
      |> assert_has("#match-player-score-#{p1.id}", text: "20 pts")
      |> assert_has("#match-player-score-#{p1.id} .hero-lock-closed-micro")
      |> assert_has(~s|section#match-keyboard[data-disabled="true"]|)
      |> assert_has(
        "#match-keyboard [data-keyboard-desktop-note]",
        text: "Você está fora. Você acompanha as letras de bruno ao vivo."
      )

    p2_session =
      p2_session
      |> refute_has("#match-give-up-notice")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, bruno!")
      |> assert_has("#match-player-#{p1.id}", text: "Fora")
      |> assert_has("#match-player-score-#{p1.id}", text: "20 pts")
      |> assert_has("#match-player-score-#{p1.id} .hero-lock-closed-micro")
      |> click(~s|#match-keyboard button[data-letter="L"]|)
      |> assert_has("#match-player-score-#{p2.id}", text: "10 pts")

    _ =
      p1_session
      |> refute_has("#match-give-up-notice")
      |> assert_has("#match-player-score-#{p2.id}", text: "10 pts")

    _ = p2_session
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "last player gives up", %{conn: conn} = context do
    %{game: game, p1: p1, p2: p2} = stage_match()

    p1_session =
      conn
      |> log_in(p1)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")

    p2_session =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> log_in(p2)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")

    # Player 1 gives up
    p1_session =
      p1_session
      |> click_button("#match-menu-button", "Menu da partida")
      |> click_button("#match-menu-give-up-button", "Desistir da partida")
      |> click_button("#give-up-confirm-button", "Desistir")
      |> assert_has("h1#match-turn-heading", text: "Você está assistindo · vez de bruno")

    # Last remaining player (Player 2, phone) gives up -> Todo mundo caiu! on both browsers
    p2_session =
      p2_session
      |> assert_has("h1#match-turn-heading", text: "Sua vez, bruno!")
      |> assert_has(~s|#match-menu-button[aria-label="Menu da partida"]|)
      |> click("#match-menu-button")
      |> click_button("#match-menu-give-up-button", "Desistir da partida")
      |> click_button("#give-up-confirm-button", "Desistir")

    for session <- [p1_session, p2_session] do
      session
      |> refute_has("#match-give-up-sheet")
      |> refute_has("#match-keyboard")
      |> assert_has("#match-all-out-stage h2#all-out-heading", text: "Todo mundo caiu!")
      |> assert_has("#all-out-subtitle", text: "lia termina na frente com 20 pontos.")
      |> assert_has("#all-out-continue-button:focus")
      |> evaluate(
        "() => getComputedStyle(document.body).overflow",
        [is_function: true],
        fn overflow -> assert overflow == "hidden" end
      )
    end
  end

  # MAX-84: the menu sheet stays on screen for its 200ms close transition after
  # "Desistir da partida" opens the confirm sheet. A tap on "Desistir" in that
  # window is a click outside the closing menu, so LiveView runs the menu's
  # phx-click-away (close_match_menu) before the button's confirm_give_up.
  #
  # The page runs on Playwright's fake clock, paused across the hand-over, so the
  # tap lands after the confirm sheet's two show frames and before the menu's
  # 200ms hide timer on every run, whatever the machine's speed.
  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "a Desistir tap while the menu sheet is still closing gives up", %{conn: conn} do
    %{game: game, p1: p1} = stage_match()

    conn
    |> log_in(p1)
    |> install_clock()
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
    |> click_button("#match-menu-button", "Menu da partida")
    |> assert_has("#match-menu-give-up-button")
    # Lets the menu's 300ms open transition end, then stops every page timer and frame.
    |> pause_clock(1_000)
    |> click_button("#match-menu-give-up-button", "Desistir da partida")
    # The patch that swaps the sheets has landed: the confirm sheet is in the DOM,
    # waiting for its show frames, and the menu's hide timer is pending.
    |> evaluate(
      """
      () => new Promise((resolve) => {
        const ready = () => document.querySelector('#give-up-confirm-button');
        if (ready()) return resolve(true);
        const observer = new MutationObserver(() => {
          if (!ready()) return;
          observer.disconnect();
          resolve(true);
        });
        observer.observe(document.body, {subtree: true, childList: true});
      })
      """,
      is_function: true
    )
    # Two show frames (16ms each) run; the menu's 200ms hide timer does not.
    |> run_clock_for(100)
    |> evaluate(
      """
      () => {
        const visible = (el) => !!el && el.getClientRects().length > 0;
        const confirm = document.querySelector('#give-up-confirm-button');
        const state = {
          confirmVisible: visible(confirm),
          menuClosing: visible(document.querySelector('#match-menu-sheet-container'))
        };
        confirm.click();
        return state;
      }
      """,
      [is_function: true],
      fn state ->
        assert state == %{"confirmVisible" => true, "menuClosing" => true},
               "the tap must land on the visible confirm button while the menu sheet is still closing: #{inspect(state)}"
      end
    )
    |> resume_clock()
    |> assert_has("#match-give-up-notice", text: "Você desistiu. Seus pontos ficaram travados.")
    |> assert_has("h1#match-turn-heading", text: "Você está assistindo · vez de bruno")
    |> assert_has(~s|section#match-keyboard[data-disabled="true"]|)
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}, reduced_motion: "reduce"]
  test "menu Esc, X, reduced motion", %{conn: conn} do
    %{game: game, p1: p1} = stage_match()

    conn
    |> log_in(p1)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    # Open menu -> verify reduced motion, ARIA, keyboard suppression, and X close button focus + scroll unlock
    |> click_button("#match-menu-button", "Menu da partida")
    |> assert_has("#match-menu-sheet-container")
    |> assert_has(~s|#match-menu-sheet-close[aria-label="Fechar menu"]:focus|)
    |> press("body", "l")
    |> assert_has("#match-player-score-#{p1.id}", text: "20 pts")
    |> evaluate(
      """
      () => {
        const dialog = document.querySelector('#match-menu-sheet [role="dialog"]');
        const panel = getComputedStyle(document.querySelector('#match-menu-sheet-container'));
        const bg = getComputedStyle(document.querySelector('#match-menu-sheet-bg'));
        return {
          modal: dialog.getAttribute('aria-modal'),
          labelledBy: dialog.getAttribute('aria-labelledby'),
          describedBy: dialog.getAttribute('aria-describedby'),
          panelTransition: panel.transitionProperty,
          bgTransition: bg.transitionProperty,
          animation: panel.animationName
        };
      }
      """,
      [is_function: true],
      fn result ->
        assert result == %{
                 "modal" => "true",
                 "labelledBy" => "match-menu-sheet-title",
                 "describedBy" => "match-menu-rules",
                 "panelTransition" => "none",
                 "bgTransition" => "none",
                 "animation" => "none"
               }
      end
    )
    |> click("#match-menu-sheet-close")
    |> refute_has("#match-menu-sheet-container")
    |> assert_has("#match-menu-button:focus")
    |> evaluate(
      "() => getComputedStyle(document.body).overflow",
      [is_function: true],
      fn overflow -> refute overflow == "hidden" end
    )
    # Reopen menu -> Escape closes, returns focus, unlocks body scroll
    |> click_button("#match-menu-button", "Menu da partida")
    |> assert_has("#match-menu-sheet-close:focus")
    |> press("#match-menu-sheet-close", "Escape")
    |> refute_has("#match-menu-sheet-container")
    |> assert_has("#match-menu-button:focus")
    |> evaluate(
      "() => getComputedStyle(document.body).overflow",
      [is_function: true],
      fn overflow -> refute overflow == "hidden" end
    )
    # Reopen menu -> open confirm -> verify alertdialog, Cancel focus, reduced motion, Escape closes + unlocks
    |> click_button("#match-menu-button", "Menu da partida")
    |> click_button("#match-menu-give-up-button", "Desistir da partida")
    |> assert_has("#match-give-up-sheet")
    |> assert_has("#give-up-cancel-button:focus")
    |> press("body", "l")
    |> assert_has("#match-player-score-#{p1.id}", text: "20 pts")
    |> evaluate(
      """
      () => {
        const dialog = document.querySelector('#match-give-up-sheet [role="alertdialog"]');
        const panel = getComputedStyle(document.querySelector('#match-give-up-sheet-container'));
        const bg = getComputedStyle(document.querySelector('#match-give-up-sheet-bg'));
        return {
          modal: dialog.getAttribute('aria-modal'),
          labelledBy: dialog.getAttribute('aria-labelledby'),
          describedBy: dialog.getAttribute('aria-describedby'),
          panelTransition: panel.transitionProperty,
          bgTransition: bg.transitionProperty,
          animation: panel.animationName
        };
      }
      """,
      [is_function: true],
      fn result ->
        assert result == %{
                 "modal" => "true",
                 "labelledBy" => "give-up-heading",
                 "describedBy" => "give-up-description",
                 "panelTransition" => "none",
                 "bgTransition" => "none",
                 "animation" => "none"
               }
      end
    )
    |> press("#give-up-cancel-button", "Escape")
    |> refute_has("#match-give-up-sheet")
    |> assert_has("#match-menu-button:focus")
    |> evaluate(
      "() => getComputedStyle(document.body).overflow",
      [is_function: true],
      fn overflow -> refute overflow == "hidden" end
    )
    |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "give-up menu and board fit without overflow at 320px", %{conn: conn} do
    assert_phone_layout(conn, 320)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "give-up menu and board fit without overflow at 375px", %{conn: conn} do
    assert_phone_layout(conn, 375)
  end

  # Playwright's fake clock drives the page's timers, animation frames and Date.
  # It runs at real speed until paused.
  defp install_clock(conn) do
    unwrap(conn, fn %{context_id: context_id} ->
      assert {:ok, _} = BrowserContext.clock_install(context_id, timeout: Config.global(:timeout))
    end)
  end

  defp pause_clock(conn, after_ms) do
    evaluate(conn, "() => Date.now()", [is_function: true], fn now ->
      clock_command(conn, :clock_pause_at, %{time_number: now + after_ms})
    end)
  end

  defp run_clock_for(conn, ms), do: clock_command(conn, :clock_run_for, %{ticks_number: ms})

  defp resume_clock(conn), do: clock_command(conn, :clock_resume, %{})

  defp clock_command(conn, method, params) do
    unwrap(conn, fn %{context_id: context_id} ->
      # Void protocol methods reply `%{id: _}` with no `:result`; failures carry `:error`.
      response =
        PlaywrightEx.send(%{guid: context_id, method: method, params: params},
          timeout: Config.global(:timeout)
        )

      refute Map.has_key?(response, :error), "#{method} failed: #{inspect(response)}"
    end)
  end

  defp assert_phone_layout(conn, width) do
    %{game: game, p1: p1} =
      stage_match(
        word_1: "desenvolvimentista",
        room_name: "Supercalifragilisticoespialidosoincrivelsala",
        p1_letters: ~w(d)
      )

    session =
      conn
      |> log_in(p1)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_phone_board_and_header(width, "before give-up")

    session =
      session
      |> assert_has(~s|#match-menu-button[aria-label="Menu da partida"]|)
      |> click("#match-menu-button")
      |> assert_has("#match-menu-sheet-container")
      |> evaluate(
        """
        async () => {
          await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
          const finite = document.getAnimations().filter((a) => a.effect && a.effect.getComputedTiming().iterations !== Infinity);
          await Promise.all(finite.map((a) => a.finished.catch(() => {})));
          await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
          const panel = document.querySelector('#match-menu-sheet-container');
          const rect = (sel) => {
            const r = document.querySelector(sel).getBoundingClientRect();
            return {left: Math.round(r.left), right: Math.round(r.right), top: Math.round(r.top), bottom: Math.round(r.bottom), height: Math.round(r.height)};
          };
          return {
            innerWidth: window.innerWidth,
            innerHeight: window.innerHeight,
            docScrollWidth: document.documentElement.scrollWidth,
            panelClientWidth: panel.clientWidth,
            panelScrollWidth: panel.scrollWidth,
            panelRight: Math.round(panel.getBoundingClientRect().right),
            closeBtn: rect('#match-menu-sheet-close'),
            giveUpBtn: rect('#match-menu-give-up-button')
          };
        }
        """,
        [is_function: true],
        fn m ->
          assert m["docScrollWidth"] <= width, "menu sheet overflow at #{width}px: #{inspect(m)}"

          assert m["panelScrollWidth"] <= m["panelClientWidth"],
                 "menu panel overflow: #{inspect(m)}"

          assert m["panelRight"] <= width + 1

          for key <- ~w(closeBtn giveUpBtn) do
            box = m[key]
            assert box["height"] >= 44, "#{key} < 44px at #{width}px: #{inspect(m)}"

            assert box["left"] >= 0 and box["right"] <= width + 1,
                   "#{key} clipped X: #{inspect(m)}"

            assert box["top"] >= 0 and box["bottom"] <= m["innerHeight"],
                   "#{key} clipped Y: #{inspect(m)}"
          end
        end
      )

    session =
      session
      |> click_button("#match-menu-give-up-button", "Desistir da partida")
      |> assert_has("#match-give-up-sheet-container")
      |> evaluate(
        """
        async () => {
          await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
          const finite = document.getAnimations().filter((a) => a.effect && a.effect.getComputedTiming().iterations !== Infinity);
          await Promise.all(finite.map((a) => a.finished.catch(() => {})));
          await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
          const panel = document.querySelector('#match-give-up-sheet-container');
          const rect = (sel) => {
            const r = document.querySelector(sel).getBoundingClientRect();
            return {left: Math.round(r.left), right: Math.round(r.right), top: Math.round(r.top), bottom: Math.round(r.bottom), height: Math.round(r.height)};
          };
          return {
            innerWidth: window.innerWidth,
            innerHeight: window.innerHeight,
            docScrollWidth: document.documentElement.scrollWidth,
            panelClientWidth: panel.clientWidth,
            panelScrollWidth: panel.scrollWidth,
            panelRight: Math.round(panel.getBoundingClientRect().right),
            confirmBtn: rect('#give-up-confirm-button'),
            cancelBtn: rect('#give-up-cancel-button')
          };
        }
        """,
        [is_function: true],
        fn m ->
          assert m["docScrollWidth"] <= width,
                 "confirm sheet overflow at #{width}px: #{inspect(m)}"

          assert m["panelScrollWidth"] <= m["panelClientWidth"],
                 "confirm panel overflow: #{inspect(m)}"

          assert m["panelRight"] <= width + 1

          for key <- ~w(confirmBtn cancelBtn) do
            box = m[key]
            assert box["height"] >= 44, "#{key} < 44px at #{width}px: #{inspect(m)}"

            assert box["left"] >= 0 and box["right"] <= width + 1,
                   "#{key} clipped X: #{inspect(m)}"

            assert box["top"] >= 0 and box["bottom"] <= m["innerHeight"],
                   "#{key} clipped Y: #{inspect(m)}"
          end
        end
      )

    session
    |> click_button("#give-up-confirm-button", "Desistir")
    |> refute_has("#match-give-up-sheet")
    |> assert_has("#match-give-up-notice", text: "Você desistiu. Seus pontos ficaram travados.")
    |> assert_phone_board_and_header(width, "after give-up")
    |> evaluate(
      """
      () => {
        const notice = document.querySelector('#match-give-up-notice');
        const r = notice.getBoundingClientRect();
        return {
          left: Math.round(r.left),
          right: Math.round(r.right),
          clientWidth: notice.clientWidth,
          scrollWidth: notice.scrollWidth
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["left"] >= 0 and m["right"] <= width + 1,
               "notice clipped at #{width}px: #{inspect(m)}"

        assert m["scrollWidth"] <= m["clientWidth"],
               "notice overflow at #{width}px: #{inspect(m)}"
      end
    )
  end

  defp assert_phone_board_and_header(session, width, phase) do
    session
    |> assert_has("#match-word-tiles[data-word-count='1']")
    |> evaluate(
      """
      async () => {
        await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
        const finite = document.getAnimations().filter((a) => a.effect && a.effect.getComputedTiming().iterations !== Infinity);
        await Promise.all(finite.map((a) => a.finished.catch(() => {})));
        await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
        const doc = document.documentElement;
        const menuBtn = document.querySelector('#match-menu-button');
        const rect = (sel) => {
          const r = document.querySelector(sel).getBoundingClientRect();
          return {left: Math.round(r.left), right: Math.round(r.right), width: Math.round(r.width), height: Math.round(r.height)};
        };
        const groups = Array.from(document.querySelectorAll('#match-word-tiles [data-word-group]'));
        const tiles = Array.from(document.querySelectorAll('#match-word-tiles [data-word-group] span'));
        const marks = Array.from(document.querySelectorAll('#match-word-tiles [data-word-continuation]'));
        const chips = Array.from(document.querySelectorAll('#match-players-order > li'));
        const rowTops = new Set(tiles.map((t) => Math.round(t.getBoundingClientRect().top)));
        const outOfBounds = [...tiles, ...chips].filter((el) => {
          const r = el.getBoundingClientRect();
          return r.left < 0 || r.right > window.innerWidth;
        }).length;
        const groupStyle = groups[0] ? getComputedStyle(groups[0]) : null;
        const visibleMarks = marks.filter((el) => getComputedStyle(el).display !== 'none').length;
        return {
          innerWidth: window.innerWidth,
          docScrollWidth: doc.scrollWidth,
          menuAriaLabel: menuBtn.getAttribute('aria-label'),
          title: rect('#match-room-name'),
          progress: rect('#match-word-progress'),
          category: rect(window.innerWidth <= 360 ? '#match-word-category-pill > span' : '#match-word-category'),
          toggle: rect('[data-theme-toggle]'),
          menuBtn: rect('#match-menu-button'),
          groupCount: groups.length,
          tileCount: tiles.length,
          rowCount: rowTops.size,
          visibleMarks,
          overflowingGroups: groups.filter((g) => g.scrollWidth > g.clientWidth).length,
          outOfBounds,
          hasFrame: Boolean(groupStyle && groupStyle.boxShadow !== 'none')
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == width
        assert m["docScrollWidth"] <= width, "overflow (#{phase}) at #{width}px: #{inspect(m)}"
        assert m["menuAriaLabel"] == "Menu da partida"
        assert m["menuBtn"]["width"] >= 44 and m["menuBtn"]["height"] >= 44

        for key <- ~w(title progress category toggle menuBtn) do
          box = m[key]

          assert box["width"] > 0 and box["height"] > 0,
                 "#{key} collapsed (#{phase}): #{inspect(m)}"

          assert box["left"] >= 0 and box["right"] <= width + 1,
                 "#{key} clipped (#{phase}): #{inspect(m)}"
        end

        assert m["groupCount"] == 1
        assert m["tileCount"] == 18

        assert m["rowCount"] >= 2,
               "18-letter word did not wrap (#{phase}) at #{width}px: #{inspect(m)}"

        assert m["visibleMarks"] == m["rowCount"] - 1,
               "bad continuation mark (#{phase}): #{inspect(m)}"

        assert m["overflowingGroups"] == 0, "word group clipped (#{phase}): #{inspect(m)}"
        assert m["outOfBounds"] == 0, "tiles/chips out of bounds (#{phase}): #{inspect(m)}"
        assert m["hasFrame"], "missing word frame (#{phase}): #{inspect(m)}"
      end
    )
  end
end
