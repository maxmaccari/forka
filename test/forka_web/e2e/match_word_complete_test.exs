defmodule ForkaWeb.E2E.MatchWordCompleteTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]
  import Forka.WorstCaseContent, only: [assert_pt_br: 1, long_username: 1]
  import ForkaWeb.E2E.NoSideScroll

  alias Forka.Games
  alias Forka.Scope
  alias PlaywrightEx.Page

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "closing a word shows Cura and starts the next word", %{conn: conn} = context do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Escola", language: "pt")

    for text <- ["lição", "vento", "nuvem", "trovão"],
        do: insert(:word, text: text, category: cat, hint: "Dica secreta")

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    owner_scope = Scope.for_player(owner)
    guest_scope = Scope.for_player(guest)
    {:ok, :joined} = Games.join_room(guest_scope, game.id)

    fix_match_draw(
      player_order: [guest.id, owner.id],
      word_order: ["lição", "vento", "nuvem", "trovão"]
    )

    :ok = Games.start_game(owner_scope, game.id)

    # Stage word 1 ("lição") one letter ("o") from complete on player 1's turn with worn rope (5 de 6)
    :ok = Games.guess(guest_scope, game.id, "z")
    :ok = Games.guess(owner_scope, game.id, "x")
    for l <- ~w(l i c a), do: :ok = Games.guess(guest_scope, game.id, l)

    desktop =
      conn
      |> log_in(guest)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, bruno!")
      |> assert_has("#match-viewer-rope", text: "5 de 6")

    phone =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> log_in(owner)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
      |> assert_has("h1#match-turn-heading", text: "Vez de bruno")

    # Player 1 guesses the final letter ("O")
    desktop = click(desktop, ~s|#match-keyboard button[data-letter="O"]|)

    # Both browsers show final letter, guess points, bonus, renewed rope, and closer opens next word
    for session <- [desktop, phone] do
      session
      |> assert_has("#match-word-complete-stage")
      |> assert_has("#word-complete-gain", text: "+60 pts")
      |> assert_has("#word-complete-heading", text: "Palavra completa!")
      |> assert_has("#word-complete-subtitle", text: "bruno acertou o O e fechou a palavra.")
      |> assert_has("#word-complete-word-tiles", text: "Palavra: L, I, Ç, Ã, O")
      |> assert_has("#word-complete-heal-card", text: "Cura!")
      |> assert_has("#word-complete-heal-card", text: "bruno ganhou uma corda nova")
      |> assert_has(~s|#word-complete-heal-card [data-tries="6"]:visible|)
      |> assert_has("#word-complete-letter-points", text: "+10")
      |> assert_has("#word-complete-bonus-points", text: "+50")
      |> assert_has("#word-complete-closer-total", text: "100")
      |> assert_has("#word-complete-next-heading", text: "Próxima palavra, nova ordem")
      |> assert_has("#word-complete-next-opener", text: "lia começa a próxima")
      |> assert_has("#word-complete-next-word", text: "Palavra 2 de 4.")
      |> refute_has("#word-complete-next-word", text: "Quem fecha a palavra abre a seguinte.")
      |> refute_has("#word-complete-next-word", text: "Fase 2")
      |> assert_has(
        ~s|#word-complete-order-#{owner.id}[data-order-position="1"][data-next-opener="true"]|,
        text: "lia"
      )
      |> assert_has(
        ~s|#word-complete-order-#{guest.id}[data-order-position="2"][data-next-opener="false"]|,
        text: "bruno"
      )
      |> evaluate(
        "() => document.documentElement.innerHTML.toLowerCase()",
        [is_function: true],
        fn html ->
          refute html =~ "vento"
          refute html =~ "dica secreta"
        end
      )
    end

    # DR-02: the dialog takes focus on its continue button in both browsers
    for session <- [desktop, phone] do
      session
      |> assert_has("#word-complete-continue-button:focus")
      |> evaluate(
        "document.activeElement && document.activeElement.id",
        &assert(&1 == "word-complete-continue-button")
      )
    end

    # Typing while completion dialog is open is ignored by GameKeyboard
    desktop =
      desktop
      |> press("body", "v")
      |> assert_has("#match-word-complete-stage")
      |> assert_has("#match-player-score-#{guest.id}", text: "100 pts")

    # Both advance to Word 2 with player 2 (lia) on turn and player 1's (bruno) renewed 6 de 6 rope
    desktop =
      desktop
      |> click_button("#word-complete-continue-button", "Próxima palavra")
      |> refute_has("#match-word-complete-stage")
      |> assert_has("#match-turn-heading:focus")
      |> evaluate(
        "document.activeElement && document.activeElement.id",
        &assert(&1 == "match-turn-heading")
      )
      |> assert_has("#match-word-progress", text: "Palavra 2 de 4")
      |> assert_has("h1#match-turn-heading", text: "Vez de lia")
      |> assert_has("#match-viewer-rope", text: "6 de 6")
      |> assert_has(~s|#match-player-#{owner.id}[aria-current="true"]|)
      |> assert_has(~s|section#match-keyboard[data-disabled="true"]|)

    phone =
      phone
      |> click_button("#word-complete-continue-button", "Próxima palavra")
      |> refute_has("#match-word-complete-stage")
      |> assert_has("#match-word-progress", text: "Palavra 2 de 4")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
      |> assert_has(~s|#match-player-#{owner.id}[aria-current="true"]|)
      |> assert_has("#match-player-score-#{guest.id}", text: "100 pts")
      |> assert_has(~s|#match-keyboard button[data-letter="V"]:not([disabled])|)

    # Reloading lands directly on Word 2 with the same order and opener (lia) without replaying Cura
    phone
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> refute_has("#match-word-complete-stage")
    |> assert_has("#match-word-progress", text: "Palavra 2 de 4")
    |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")

    _ = desktop
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "final word reaches results", %{conn: conn} = context do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- ["sol", "mar", "lua", "céu"], do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Fim de jogo",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    owner_scope = Scope.for_player(owner)
    guest_scope = Scope.for_player(guest)
    {:ok, :joined} = Games.join_room(guest_scope, game.id)
    fix_match_draw(player_order: [guest.id, owner.id], word_order: ["sol", "mar", "lua", "céu"])
    :ok = Games.start_game(owner_scope, game.id)

    for {scope, l} <-
          Enum.map(~w(s o l), &{guest_scope, &1}) ++
            [{owner_scope, "z"} | Enum.map(~w(m a r), &{guest_scope, &1})] ++
            Enum.map(~w(l u a), &{guest_scope, &1}) ++
            [{owner_scope, "z"} | Enum.map(~w(c e), &{guest_scope, &1})],
        do: :ok = Games.guess(scope, game.id, l)

    desktop =
      conn
      |> log_in(guest)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-word-progress", text: "Palavra 4 de 4")

    phone =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> log_in(owner)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")

    desktop = click(desktop, ~s|#match-keyboard button[data-letter="U"]|)

    for session <- [desktop, phone] do
      session
      |> assert_has("#match-word-complete-stage")
      |> refute_has("#word-complete-next-word")
      |> refute_has("#word-complete-next-order")
      |> assert_has("#word-complete-final-note", text: "Última palavra da partida!")
      |> click_button("#word-complete-continue-button", "Ver placar final")
      |> refute_has("#match-word-complete-stage")
      |> assert_has("#match-results")
      |> assert_has("h1#match-results-heading", text: "venceu")
      |> refute_has("#match-keyboard")
    end
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "18-letter complete at 320px", %{conn: conn} do
    assert_long_word_completion_layout(conn, 320)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "18-letter complete at 375px", %{conn: conn} do
    assert_long_word_completion_layout(conn, 375)
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "8-letter complete wraps 4+4 with mark at 320px", %{conn: conn} do
    m = assert_word_completion_tiles(conn, "elefante", ~w(l f a n t), "E", 320)
    assert m["rowTileCounts"] == [4, 4]
    assert m["visibleMarks"] == 1
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "8-letter complete stays one row without mark at 375px", %{conn: conn} do
    m = assert_word_completion_tiles(conn, "elefante", ~w(l f a n t), "E", 375)
    assert m["rowTileCounts"] == [8]
    assert m["visibleMarks"] == 0
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "7-letter complete stays one row without mark at 320px", %{conn: conn} do
    m = assert_word_completion_tiles(conn, "abacaxi", ~w(b c x i), "A", 320)
    assert m["rowTileCounts"] == [7]
    assert m["visibleMarks"] == 0
  end

  defp assert_word_completion_tiles(conn, word_text, pre_guesses, final_letter, width) do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Animais", language: "pt")

    for text <- [word_text, "vento", "nuvem", "trovão"],
        do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    owner_scope = Scope.for_player(owner)
    guest_scope = Scope.for_player(guest)
    {:ok, :joined} = Games.join_room(guest_scope, game.id)

    fix_match_draw(
      player_order: [guest.id, owner.id],
      word_order: [word_text, "vento", "nuvem", "trovão"]
    )

    :ok = Games.start_game(owner_scope, game.id)
    for l <- pre_guesses, do: :ok = Games.guess(guest_scope, game.id, l)

    parent = self()

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> click(~s|#match-keyboard button[data-letter="#{final_letter}"]|)
    |> assert_has("#match-word-complete-stage")
    |> assert_no_side_scroll(screen: "word complete dialog", widths: [width])
    |> evaluate(
      """
      () => {
        const tilesRoot = document.querySelector('#word-complete-word-tiles');
        const groups = Array.from(tilesRoot.querySelectorAll('[data-word-group]'));
        const spans = Array.from(tilesRoot.querySelectorAll('[data-word-group] span'));
        const marks = Array.from(tilesRoot.querySelectorAll('[data-word-continuation]'));
        const rows = new Map();
        for (const s of spans) {
          const top = Math.round(s.getBoundingClientRect().top);
          rows.set(top, (rows.get(top) || 0) + 1);
        }
        const outsideGroup = groups.reduce((acc, g) => {
          const gr = g.getBoundingClientRect();
          return acc + Array.from(g.querySelectorAll('span')).filter((s) => {
            const r = s.getBoundingClientRect();
            return r.left < gr.left - 0.5 || r.right > gr.right + 0.5;
          }).length;
        }, 0);
        return {
          tileCount: spans.length,
          rowTileCounts: Array.from(rows.entries()).sort((a, b) => a[0] - b[0]).map((e) => e[1]),
          visibleMarks: marks.filter((el) => getComputedStyle(el).display !== 'none').length,
          outsideGroup,
          overflowingGroups: groups.filter((g) => g.scrollWidth > g.clientWidth).length
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["tileCount"] == String.length(word_text)
        assert m["outsideGroup"] == 0, "tiles outside group: #{inspect(m)}"
        assert m["overflowingGroups"] == 0, "overflowing group: #{inspect(m)}"
        send(parent, {:dialog_metrics, m})
      end
    )

    assert_receive {:dialog_metrics, m}
    m
  end

  defp assert_long_word_completion_layout(conn, width) do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Ciência", language: "pt")

    for text <- ["desenvolvimentista", "vento", "nuvem", "trovão"],
        do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Supercalifragilisticoespialidosoincrivelsala",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    owner_scope = Scope.for_player(owner)
    guest_scope = Scope.for_player(guest)
    {:ok, :joined} = Games.join_room(guest_scope, game.id)

    fix_match_draw(
      player_order: [guest.id, owner.id],
      word_order: ["desenvolvimentista", "vento", "nuvem", "trovão"]
    )

    :ok = Games.start_game(owner_scope, game.id)

    # Leave "desenvolvimentista" one letter ("a") from complete
    for l <- ~w(d e s n v o l i m t), do: :ok = Games.guess(guest_scope, game.id, l)

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> click(~s|#match-keyboard button[data-letter="A"]|)
    |> assert_has("#match-word-complete-stage")
    |> assert_has("#word-complete-bonus-points", text: "+180")
    |> evaluate(
      """
      async () => {
        const doc = document.documentElement;
        const dialog = document.querySelector('#match-word-complete-stage');
        const container = document.querySelector('#match-word-complete-stage-container');
        const finite = document.getAnimations().filter((a) => a.effect && a.effect.getComputedTiming().iterations !== Infinity);
        await Promise.all(finite.map((a) => a.finished.catch(() => {})));
        const tilesRoot = document.querySelector('#word-complete-word-tiles');
        const groups = Array.from(tilesRoot.querySelectorAll('[data-word-group]'));
        const tiles = Array.from(tilesRoot.querySelectorAll('[data-word-group] span'));
        const marks = Array.from(tilesRoot.querySelectorAll('[data-word-continuation]'));
        const rope = document.querySelector('#word-complete-rope-md');
        const scores = document.querySelector('#word-complete-scores');
        const btn = document.querySelector('#word-complete-continue-button');
        const outOfBounds = (els) => els.filter((el) => {
          const r = el.getBoundingClientRect();
          return r.left < -0.5 || r.right > window.innerWidth + 0.5;
        }).length;
        return {
          innerWidth: window.innerWidth,
          docScrollWidth: doc.scrollWidth,
          dialogScrollWidth: dialog.scrollWidth,
          containerBottom: Math.round(container.getBoundingClientRect().bottom),
          viewportHeight: window.innerHeight,
          containerRight: Math.round(container.getBoundingClientRect().right),
          groupCount: groups.length,
          tileCount: tiles.length,
          visibleMarks: marks.filter((el) => getComputedStyle(el).display !== 'none').length,
          overflowingGroups: groups.filter((g) => g.scrollWidth > g.clientWidth).length,
          tilesOutOfBounds: outOfBounds(tiles),
          ropeWidth: Math.round(rope.getBoundingClientRect().width),
          ropeRight: Math.round(rope.getBoundingClientRect().right),
          scoresScrollWidth: scores.scrollWidth,
          scoresClientWidth: scores.clientWidth,
          btnHeight: Math.round(btn.getBoundingClientRect().height),
          btnRight: Math.round(btn.getBoundingClientRect().right)
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == width
        assert m["docScrollWidth"] <= width, "doc overflow at #{width}px: #{inspect(m)}"
        assert m["dialogScrollWidth"] <= width, "dialog overflow at #{width}px: #{inspect(m)}"
        assert m["containerRight"] <= width + 1, "container clipped at #{width}px: #{inspect(m)}"
        assert m["containerBottom"] >= m["viewportHeight"] - 24
        assert m["groupCount"] == 1
        assert m["tileCount"] == 18
        assert m["visibleMarks"] >= 1, "expected continuation mark at #{width}px: #{inspect(m)}"
        assert m["overflowingGroups"] == 0, "group overflow at #{width}px: #{inspect(m)}"
        assert m["tilesOutOfBounds"] == 0, "tiles clipped at #{width}px: #{inspect(m)}"
        assert m["ropeWidth"] > 0 and m["ropeRight"] <= width + 1, "rope clipped: #{inspect(m)}"

        assert m["scoresScrollWidth"] <= m["scoresClientWidth"] + 1,
               "scores overflow: #{inspect(m)}"

        assert m["btnHeight"] >= 44, "CTA button < 44px: #{inspect(m)}"
        assert m["btnRight"] <= width + 1, "CTA button clipped: #{inspect(m)}"
      end
    )
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "Cura bottom sheet closes on Escape and backdrop click and restores focus to turn heading",
       %{conn: conn} = context do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- ["sol", "mar", "lua", "céu"], do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Folha inferior",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    owner_scope = Scope.for_player(owner)
    guest_scope = Scope.for_player(guest)
    {:ok, :joined} = Games.join_room(guest_scope, game.id)
    fix_match_draw(player_order: [guest.id, owner.id], word_order: ["sol", "mar", "lua", "céu"])
    :ok = Games.start_game(owner_scope, game.id)

    for l <- ~w(s o), do: :ok = Games.guess(guest_scope, game.id, l)

    desktop =
      conn
      |> log_in(guest)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-word-progress", text: "Palavra 1 de 4")

    other =
      context
      |> second_session()
      |> log_in(owner)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")

    # Complete word 1 -> Cura opens anchored at the bottom
    desktop =
      desktop
      |> click(~s|#match-keyboard button[data-letter="L"]|)
      |> assert_has("#match-word-complete-stage")
      |> assert_has("#word-complete-continue-button:focus")
      |> evaluate(
        """
        async () => {
          const finite = document.getAnimations().filter((a) => a.effect && a.effect.getComputedTiming().iterations !== Infinity);
          await Promise.all(finite.map((a) => a.finished.catch(() => {})));
          const rect = document.querySelector('#match-word-complete-stage-container').getBoundingClientRect();
          return {bottom: Math.round(rect.bottom), viewportHeight: window.innerHeight};
        }
        """,
        [is_function: true],
        fn %{"bottom" => bottom, "viewportHeight" => vh} ->
          assert bottom >= vh - 24
        end
      )

    other =
      other
      |> assert_has("#match-word-complete-stage")
      |> assert_has("#word-complete-continue-button:focus")

    # Escape closes Cura on desktop, advances to Word 2, and moves focus to the turn heading
    desktop =
      desktop
      |> press("#word-complete-continue-button", "Escape")
      |> refute_has("#match-word-complete-stage")
      |> assert_has("#match-turn-heading:focus")
      |> assert_has("#match-word-progress", text: "Palavra 2 de 4")

    # Backdrop click (outside the sheet) closes Cura and moves focus to the turn heading
    other
    |> step("click backdrop", fn %{page_id: page_id} = session ->
      {:ok, _} = Page.mouse_move(page_id, x: 16, y: 16, timeout: 2000)
      {:ok, _} = Page.mouse_down(page_id, timeout: 2000)
      {:ok, _} = Page.mouse_up(page_id, timeout: 2000)
      session
    end)
    |> refute_has("#match-word-complete-stage")
    |> assert_has("#match-turn-heading:focus")
    |> assert_has("#match-word-progress", text: "Palavra 2 de 4")

    _ = desktop
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}, reduced_motion: "reduce"]
  test "Cura sheet stays still with reduced motion", %{conn: conn} do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Escola", language: "pt")

    for text <- ["lição", "vento", "nuvem", "trovão"],
        do: insert(:word, text: text, category: cat, hint: "Dica secreta")

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    guest_scope = Scope.for_player(guest)
    {:ok, :joined} = Games.join_room(guest_scope, game.id)

    fix_match_draw(
      player_order: [guest.id, owner.id],
      word_order: ["lição", "vento", "nuvem", "trovão"]
    )

    :ok = Games.start_game(Scope.for_player(owner), game.id)
    for l <- ~w(l i c a), do: :ok = Games.guess(guest_scope, game.id, l)

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> click(~s|#match-keyboard button[data-letter="O"]|)
    |> assert_has("#match-word-complete-stage")
    |> evaluate(
      """
      () => {
        const panel = getComputedStyle(document.querySelector('#match-word-complete-stage-container'));
        const bg = getComputedStyle(document.querySelector('#match-word-complete-stage-bg'));
        return {
          translate: panel.translate,
          scale: panel.scale,
          panelTransition: panel.transitionProperty,
          bgTransition: bg.transitionProperty
        };
      }
      """,
      [is_function: true],
      fn result ->
        assert result == %{
                 "translate" => "none",
                 "scale" => "none",
                 "panelTransition" => "none",
                 "bgTransition" => "none"
               }
      end
    )
    |> press("#word-complete-continue-button", "Escape")
    |> refute_has("#match-word-complete-stage")
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "two browsers rotate opener across words and reload", %{conn: conn} = context do
    p1 = insert(:player, username: "lia")
    p2 = insert(:player, username: "bruno")
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- ~w(sol mar lua céu),
        do: insert(:word, text: text, category: cat, hint: "Dica secreta")

    {:ok, game} =
      Games.create_game(p1.id, %{
        name: "Jornada Rotação",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(p2), game.id)
    fix_match_draw(player_order: [p1.id, p2.id], word_order: ~w(sol mar lua céu))

    p1_session =
      conn
      |> log_in(p1)
      |> visit(~p"/rooms/#{game.id}")
      |> assert_has("[data-phx-main].phx-connected")

    p2_session =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> log_in(p2)
      |> visit(~p"/rooms/#{game.id}")
      |> assert_has("[data-phx-main].phx-connected")

    # Start match -> both see draw screen with p1 opening word 1, then dismiss to word 1
    p1_session =
      p1_session
      |> click_button("#start-match-button", "Começar partida")
      |> assert_path(~p"/rooms/#{game.id}/match")
      |> assert_has("#match-draw-subtitle",
        text: "A ordem gira a cada palavra: quem vem depois na ordem começa a próxima."
      )
      |> assert_has("#match-draw-slot-1", text: "lia")
      |> assert_has("#match-draw-slot-1", text: "começa a 1ª palavra")
      |> click_button("#draw-continue-button", "Bora jogar!")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")

    p2_session =
      p2_session
      |> assert_path(~p"/rooms/#{game.id}/match")
      |> assert_has("#match-draw-slot-1", text: "começa a 1ª palavra")
      |> click_button("#draw-continue-button", "Bora jogar!")
      |> assert_has("h1#match-turn-heading", text: "Vez de lia")

    # Player 1 completes word 1 ("sol") -> Cura shows player 2 (bruno) opening word 2
    p1_session =
      p1_session
      |> click(~s|#match-keyboard button[data-letter="S"]|)
      |> click(~s|#match-keyboard button[data-letter="O"]|)
      |> click(~s|#match-keyboard button[data-letter="L"]|)

    for session <- [p1_session, p2_session] do
      session
      |> assert_has("#match-word-complete-stage")
      |> assert_has("#word-complete-next-heading", text: "Próxima palavra, nova ordem")
      |> assert_has("#word-complete-next-opener", text: "bruno começa a próxima")
      |> assert_has(
        ~s|#word-complete-order-#{p2.id}[data-order-position="1"][data-next-opener="true"]|,
        text: "bruno"
      )
      |> assert_has(
        ~s|#word-complete-order-#{p1.id}[data-order-position="2"][data-next-opener="false"]|,
        text: "lia"
      )
    end

    p1_session =
      p1_session
      |> click_button("#word-complete-continue-button", "Próxima palavra")
      |> assert_has("#match-word-progress", text: "Palavra 2 de 4")
      |> assert_has("h1#match-turn-heading", text: "Vez de bruno")

    p2_session =
      p2_session
      |> click_button("#word-complete-continue-button", "Próxima palavra")
      |> assert_has("#match-word-progress", text: "Palavra 2 de 4")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, bruno!")

    # Reload on word 2 preserves same order and opener (bruno)
    p1_session =
      p1_session
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-word-progress", text: "Palavra 2 de 4")
      |> assert_has("h1#match-turn-heading", text: "Vez de bruno")
      |> assert_has(~s|#match-player-#{p1.id}[data-turn-position="1"]|)
      |> assert_has(~s|#match-player-#{p2.id}[data-turn-position="2"][aria-current="true"]|)

    # Player 2 completes word 2 ("mar") -> Cura shows player 1 (lia) opening word 3
    p2_session =
      p2_session
      |> click(~s|#match-keyboard button[data-letter="M"]|)
      |> click(~s|#match-keyboard button[data-letter="A"]|)
      |> click(~s|#match-keyboard button[data-letter="R"]|)

    for session <- [p1_session, p2_session] do
      session
      |> assert_has("#match-word-complete-stage")
      |> assert_has("#word-complete-next-opener", text: "lia começa a próxima")
      |> assert_has(
        ~s|#word-complete-order-#{p1.id}[data-order-position="1"][data-next-opener="true"]|,
        text: "lia"
      )
    end

    p1_session =
      p1_session
      |> click_button("#word-complete-continue-button", "Próxima palavra")
      |> assert_has("#match-word-progress", text: "Palavra 3 de 4")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
      |> assert_has(~s|#match-player-#{p1.id}[aria-current="true"]|)

    p2_session =
      p2_session
      |> click_button("#word-complete-continue-button", "Próxima palavra")
      |> assert_has("#match-word-progress", text: "Palavra 3 de 4")
      |> assert_has("h1#match-turn-heading", text: "Vez de lia")
      |> assert_has(~s|#match-player-#{p1.id}[aria-current="true"]|)

    # Reload on word 3 confirms same starting order and opener (lia)
    p2_session
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-word-progress", text: "Palavra 3 de 4")
    |> assert_has("h1#match-turn-heading", text: "Vez de lia")
    |> assert_has(~s|#match-player-#{p1.id}[data-turn-position="1"][aria-current="true"]|)
    |> assert_has(~s|#match-player-#{p2.id}[data-turn-position="2"]|)

    _ = p1_session
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "word complete order row fits at 320px with long names", %{conn: conn} do
    assert_long_names_order_row_layout(conn, 320)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "word complete order row fits at 375px with long names", %{conn: conn} do
    assert_long_names_order_row_layout(conn, 375)
  end

  defp assert_long_names_order_row_layout(conn, width) do
    players = for i <- 0..3, do: insert(:player, username: long_username(i))
    [owner | guests] = players
    cat = insert(:category, name: "Clima", language: "pt")

    words = ~w(sol mar lua céu paz luz rio fim)
    for text <- words, do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Sala Ordem Longa",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    owner_scope = Scope.for_player(owner)
    for guest <- guests, do: {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    fix_match_draw(player_order: Enum.map(players, & &1.id), word_order: words)
    :ok = Games.start_game(owner_scope, game.id)

    for l <- ~w(s o), do: :ok = Games.guess(owner_scope, game.id, l)

    conn
    |> log_in(owner)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> click(~s|#match-keyboard button[data-letter="L"]|)
    |> assert_has("#match-word-complete-stage")
    |> assert_has("#word-complete-next-heading", text: "Próxima palavra, nova ordem")
    |> assert_has("#word-complete-next-opener",
      text: "#{Enum.at(players, 1).username} começa a próxima"
    )
    |> assert_pt_br()
    |> assert_no_side_scroll(screen: "word complete order row", widths: [width])
    |> evaluate(
      """
      async () => {
        const finite = document.getAnimations().filter((a) => a.effect && a.effect.getComputedTiming().iterations !== Infinity);
        await Promise.all(finite.map((a) => a.finished.catch(() => {})));
        const panel = document.querySelector('#match-word-complete-stage-container');
        const content = document.querySelector('#match-word-complete-stage-content');
        const order = document.querySelector('#word-complete-next-order');
        return {
          innerWidth: window.innerWidth,
          panelClientWidth: panel.clientWidth,
          panelScrollWidth: panel.scrollWidth,
          contentClientWidth: content.clientWidth,
          contentScrollWidth: content.scrollWidth,
          orderClientWidth: order.clientWidth,
          orderScrollWidth: order.scrollWidth
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == width

        assert m["panelScrollWidth"] <= m["panelClientWidth"],
               "word complete sheet panel overflow at #{width}px: #{inspect(m)}"

        assert m["contentScrollWidth"] <= m["contentClientWidth"],
               "word complete sheet content overflow at #{width}px: #{inspect(m)}"

        assert m["orderScrollWidth"] <= m["orderClientWidth"],
               "word complete order row overflow at #{width}px: #{inspect(m)}"
      end
    )
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "three-player sit-out skips opener on word complete", %{conn: conn} = context do
    p1 = insert(:player, username: "ana")
    p2 = insert(:player, username: "hugo")
    p3 = insert(:player, username: "caio")
    cat = insert(:category, name: "Clima", language: "pt")

    words = ~w(sol mar lua céu paz luz)
    for text <- words, do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(p1.id, %{
        name: "Pula Sentado",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    p1_scope = Scope.for_player(p1)
    p2_scope = Scope.for_player(p2)
    p3_scope = Scope.for_player(p3)
    {:ok, :joined} = Games.join_room(p2_scope, game.id)
    {:ok, :joined} = Games.join_room(p3_scope, game.id)
    fix_match_draw(player_order: [p1.id, p2.id, p3.id], word_order: words)
    :ok = Games.start_game(p1_scope, game.id)

    # Word 1 ("sol"): p1 and p2 sit out (6 misses each), p3 reveals "s", "o"
    for {scope, letter} <- [
          {p1_scope, "a"},
          {p2_scope, "b"},
          {p3_scope, "c"},
          {p1_scope, "d"},
          {p2_scope, "e"},
          {p3_scope, "f"},
          {p1_scope, "g"},
          {p2_scope, "h"},
          {p3_scope, "i"},
          {p1_scope, "j"},
          {p2_scope, "k"},
          {p3_scope, "m"},
          {p1_scope, "n"},
          {p2_scope, "p"},
          {p3_scope, "q"},
          {p1_scope, "r"},
          {p2_scope, "t"},
          {p3_scope, "s"},
          {p3_scope, "o"}
        ],
        do: :ok = Games.guess(scope, game.id, letter)

    p3_browser =
      conn
      |> log_in(p3)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, caio!")

    p2_browser =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> log_in(p2)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("h1#match-turn-heading", text: "Vez de caio")

    p3_browser = click(p3_browser, ~s|#match-keyboard button[data-letter="L"]|)

    for session <- [p3_browser, p2_browser] do
      session
      |> assert_has("#match-word-complete-stage")
      |> assert_has("#word-complete-next-heading", text: "Próxima palavra, nova ordem")
      |> assert_has("#word-complete-next-opener", text: "caio começa a próxima")
      |> assert_has(
        ~s|#word-complete-order-#{p3.id}[data-order-position="1"][data-next-opener="true"]|,
        text: "caio"
      )
      |> assert_has(
        ~s|#word-complete-order-#{p1.id}[data-order-position="2"][data-next-opener="false"]|,
        text: "ana"
      )
      |> assert_has(
        ~s|#word-complete-order-#{p2.id}[data-order-position="3"][data-next-opener="false"]|,
        text: "hugo"
      )
    end

    p3_browser
    |> click_button("#word-complete-continue-button", "Próxima palavra")
    |> assert_has("#match-word-progress", text: "Palavra 2 de 6")
    |> assert_has("h1#match-turn-heading", text: "Sua vez, caio!")

    p2_browser
    |> click_button("#word-complete-continue-button", "Próxima palavra")
    |> assert_has("#match-word-progress", text: "Palavra 2 de 6")
    |> assert_has("h1#match-turn-heading", text: "Vez de caio")
    |> assert_has("#match-viewer-rope", text: "6 de 6")
  end
end
