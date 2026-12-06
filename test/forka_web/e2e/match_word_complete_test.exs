defmodule ForkaWeb.E2E.MatchWordCompleteTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]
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
      |> assert_has("#word-complete-next-word", text: "bruno começa a próxima")
      |> assert_has("#word-complete-next-word", text: "Palavra 2 de 4.")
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

    # Both advance to Word 2 with player 1 on turn and renewed 6 de 6 rope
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
      |> assert_has("h1#match-turn-heading", text: "Sua vez, bruno!")
      |> assert_has("#match-viewer-rope", text: "6 de 6")
      |> assert_has(~s|#match-player-#{guest.id}[aria-current="true"]|)
      |> assert_has(~s|#match-keyboard button[data-letter="V"]:not([disabled])|)

    phone =
      phone
      |> click_button("#word-complete-continue-button", "Próxima palavra")
      |> refute_has("#match-word-complete-stage")
      |> assert_has("#match-word-progress", text: "Palavra 2 de 4")
      |> assert_has("h1#match-turn-heading", text: "Vez de bruno")
      |> assert_has(~s|#match-player-#{guest.id}[aria-current="true"]|)
      |> assert_has("#match-player-score-#{guest.id}", text: "100 pts")

    # Reloading lands directly on Word 2 without replaying Cura
    phone
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> refute_has("#match-word-complete-stage")
    |> assert_has("#match-word-progress", text: "Palavra 2 de 4")
    |> assert_has("h1#match-turn-heading", text: "Vez de bruno")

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

    for l <- ~w(s o l m a r l u a c e), do: :ok = Games.guess(guest_scope, game.id, l)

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
        await Promise.all(document.getAnimations().map((a) => a.finished.catch(() => {})));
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
          await Promise.all(document.getAnimations().map((a) => a.finished.catch(() => {})));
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
end
