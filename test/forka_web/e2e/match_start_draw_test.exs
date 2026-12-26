defmodule ForkaWeb.E2E.MatchStartDrawTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]
  import Forka.WorstCaseContent, only: [assert_pt_br: 1, long_username: 1]
  import ForkaWeb.E2E.NoSideScroll

  alias Forka.Games
  alias Forka.Scope

  test "two browsers draw order then first word", %{conn: conn} = context do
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
      |> assert_has("#match-draw-subtitle",
        text: "A ordem gira a cada palavra: quem vem depois na ordem começa a próxima."
      )
      |> assert_has("#match-draw-slot-1", text: "bruno")
      |> assert_has("#match-draw-slot-1", text: "começa a 1ª palavra")
      |> assert_has("#match-draw-slot-2", text: "lia")
      |> assert_has("#match-draw-slot-2", text: "você")
      |> refute_has("#match-draw-slot-2", text: "começa a 1ª palavra")

    guest_session =
      guest_session
      |> assert_path(~p"/rooms/#{game.id}/match")
      |> assert_has("#match-draw-stage")
      |> assert_has("#match-draw-heading", text: "Sorteando a ordem")
      |> assert_has("#match-draw-subtitle",
        text: "A ordem gira a cada palavra: quem vem depois na ordem começa a próxima."
      )
      |> assert_has("#match-draw-slot-1", text: "bruno")
      |> assert_has("#match-draw-slot-1", text: "começa a 1ª palavra")
      |> assert_has("#match-draw-slot-1", text: "você")
      |> assert_has("#match-draw-slot-2", text: "lia")
      |> refute_has("#match-draw-slot-2", text: "começa a 1ª palavra")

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

    # Reloading /rooms/:id/match after closing never replays the draw.
    # Revisiting /rooms/:id before the first move replays it; after the first move it opens the board.
    owner_session =
      owner_session
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> refute_has("#match-draw-stage")
      |> assert_has("#match-stage-card")
      |> assert_has("#match-turn-heading", text: "Vez de bruno")
      |> visit(~p"/rooms/#{game.id}")
      |> assert_path(~p"/rooms/#{game.id}/match", query_params: %{draw: "1"})
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-draw-stage")
      |> click_button("#draw-continue-button", "Bora jogar!")
      |> refute_has("#match-draw-stage")
      |> assert_has("#match-stage-card")

    guest_session
    |> click_button(~s|#match-keyboard button[data-letter="G"]|, "G")
    |> assert_has("#match-move-log > li[data-move-tick]")

    owner_session
    |> assert_has("#match-move-log > li[data-move-tick]")
    |> visit(~p"/rooms/#{game.id}")
    |> assert_path(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> refute_has("#match-draw-stage")
    |> assert_has("#match-stage-card")
  end

  test "guest sees draw when lobby reloads after match starts while disconnected",
       %{conn: conn} = context do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Clima", language: "pt")
    words = ~w(vento nuvem sol mar)
    for text <- words, do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Sala Desconectada",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    fix_match_draw(player_order: [guest.id, owner.id], word_order: words)

    owner_session =
      conn
      |> log_in(owner)
      |> visit_lobby(game.id, "Sala Desconectada")

    guest_session =
      context
      |> second_session()
      |> log_in(guest)
      |> visit_lobby(game.id, "Sala Desconectada")
      |> evaluate("() => new Promise((done) => window.liveSocket.disconnect(done))",
        is_function: true
      )

    owner_session
    |> click_button("#start-match-button", "Começar partida")
    |> assert_has("#match-draw-stage")

    guest_session
    |> visit(~p"/rooms/#{game.id}")
    |> assert_path(~p"/rooms/#{game.id}/match", query_params: %{draw: "1"})
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-draw-stage")
  end

  test "guest on home page returns to draw before first move", %{conn: conn} = context do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Clima", language: "pt")
    words = ~w(vento nuvem sol mar)
    for text <- words, do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Sala Home",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    fix_match_draw(player_order: [guest.id, owner.id], word_order: words)

    owner_session =
      conn
      |> log_in(owner)
      |> visit_lobby(game.id, "Sala Home")

    guest_session =
      context
      |> second_session()
      |> log_in(guest)
      |> visit(~p"/")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#seat-card-return", text: "Voltar para a sala")

    owner_session
    |> click_button("#start-match-button", "Começar partida")
    |> assert_has("#match-draw-stage")

    guest_session
    |> assert_has("#seat-card-return", text: "Voltar para a partida")
    |> click("#seat-card-return")
    |> assert_path(~p"/rooms/#{game.id}/match", query_params: %{draw: "1"})
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-draw-stage")
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "draw screen with long names fits at 320px", %{conn: conn} do
    assert_long_names_draw_layout(conn, 320)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "draw screen with long names fits at 375px", %{conn: conn} do
    assert_long_names_draw_layout(conn, 375)
  end

  defp assert_long_names_draw_layout(conn, width) do
    owner = insert(:player, username: long_username(0))
    guests = for i <- 1..3, do: insert(:player, username: long_username(i))
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- ~w(alfa bravo charlie delta eco foxtrot golfe hotel) do
      insert(:word, text: text, category: cat)
    end

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Sala Sorteio Longo",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    for guest <- guests, do: {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    fix_match_draw(player_order: [owner.id | Enum.map(guests, & &1.id)])

    conn
    |> log_in(owner)
    |> visit_lobby(game.id, "Sala Sorteio Longo")
    |> click_button("#start-match-button", "Começar partida")
    |> assert_path(~p"/rooms/#{game.id}/match")
    |> assert_has("#match-draw-stage")
    |> assert_has("#match-draw-subtitle",
      text: "A ordem gira a cada palavra: quem vem depois na ordem começa a próxima."
    )
    |> assert_has("#match-draw-slot-1", text: "começa a 1ª palavra")
    |> assert_pt_br()
    |> assert_no_side_scroll(screen: "turn-order draw long names", widths: [width])
    |> evaluate(
      """
      () => {
        const stage = document.querySelector('#match-draw-stage');
        const slot1 = document.querySelector('#match-draw-slot-1');
        return {
          innerWidth: window.innerWidth,
          stageScrollWidth: stage.scrollWidth,
          stageClientWidth: stage.clientWidth,
          slot1ScrollWidth: slot1.scrollWidth,
          slot1ClientWidth: slot1.clientWidth
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == width

        assert m["stageScrollWidth"] <= m["stageClientWidth"],
               "draw stage overflowed at #{width}px: #{inspect(m)}"

        assert m["slot1ScrollWidth"] <= m["slot1ClientWidth"],
               "draw slot 1 overflowed at #{width}px: #{inspect(m)}"
      end
    )
  end

  test "six-player draw keeps every seat visible from first paint",
       %{conn: conn} do
    owner = insert(:player, username: "lia")
    guests = for i <- 1..5, do: insert(:player, username: "jog#{i}")
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- ~w(alfa bravo charlie delta eco foxtrot golfe hotel india juliet kilo lima) do
      insert(:word, text: text, category: cat)
    end

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Sala Seis",
        max_players: 6,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    for guest <- guests do
      {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    end

    fix_match_draw(player_order: [owner.id | Enum.map(guests, & &1.id)])

    conn
    |> log_in(owner)
    |> visit_lobby(game.id, "Sala Seis")
    |> click_button("#start-match-button", "Começar partida")
    |> assert_path(~p"/rooms/#{game.id}/match")
    |> assert_has("#match-draw-stage")
    |> assert_has("#draw-continue-button:not([disabled])")
    |> evaluate(
      """
      () => Array.from(document.querySelectorAll('#match-draw-order > li')).map((el) => {
        const s = getComputedStyle(el);
        return { id: el.id, opacity: s.opacity, visibility: s.visibility, anim: s.animationName };
      })
      """,
      [is_function: true],
      fn slots ->
        assert length(slots) == 6

        for slot <- slots do
          assert slot["opacity"] == "1",
                 "expected #{slot["id"]} visible from first paint, got #{inspect(slot)}"

          assert slot["visibility"] == "visible"
          assert slot["anim"] == "forka-draw-rise"
        end
      end
    )
  end

  @tag browser_context_opts: [reduced_motion: "reduce"]
  test "reduced motion stops the draw animation, keeps six slots",
       %{conn: conn} do
    owner = insert(:player, username: "lia")
    guests = for i <- 1..5, do: insert(:player, username: "jog#{i}")
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- ~w(alfa bravo charlie delta eco foxtrot golfe hotel india juliet kilo lima) do
      insert(:word, text: text, category: cat)
    end

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Sala Reduzida",
        max_players: 6,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    for guest <- guests do
      {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    end

    fix_match_draw(player_order: [owner.id | Enum.map(guests, & &1.id)])

    conn
    |> log_in(owner)
    |> visit_lobby(game.id, "Sala Reduzida")
    |> click_button("#start-match-button", "Começar partida")
    |> assert_path(~p"/rooms/#{game.id}/match")
    |> assert_has("#match-draw-stage")
    |> evaluate(
      """
      () => Array.from(document.querySelectorAll('#match-draw-order > li')).map((el) => {
        const s = getComputedStyle(el);
        return { id: el.id, opacity: s.opacity, anim: s.animationName, delay: s.animationDelay };
      })
      """,
      [is_function: true],
      fn slots ->
        assert length(slots) == 6

        for slot <- slots do
          assert slot["opacity"] == "1"
          assert slot["anim"] == "none"
          assert slot["delay"] == "0s"
        end
      end
    )
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "first word with 11 tiles and hyphen fits at 375px", %{conn: conn} do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- ~w(super-herói vento nuvem trovão), do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)

    fix_match_draw(
      player_order: [guest.id, owner.id],
      word_order: ["super-herói", "vento", "nuvem", "trovão"]
    )

    :ok = Games.start_game(Scope.for_player(owner), game.id)

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-stage-card")
    |> assert_has("#match-word-tiles")
    |> evaluate(
      """
      () => {
        const doc = document.documentElement;
        const section = document.querySelector('#match-first-word');
        const tiles = document.querySelector('#match-word-tiles');
        const row = tiles.querySelector('div[aria-hidden="true"] > div');
        const tileRect = tiles.getBoundingClientRect();
        const sectionRect = section.getBoundingClientRect();
        const rowRect = row.getBoundingClientRect();
        return {
          innerWidth: window.innerWidth,
          docScrollWidth: doc.scrollWidth,
          tileLeft: Math.round(tileRect.left),
          tileRight: Math.round(tileRect.right),
          sectionLeft: Math.round(sectionRect.left),
          sectionRight: Math.round(sectionRect.right),
          rowScrollWidth: row.scrollWidth,
          rowClientWidth: row.clientWidth,
          rowRight: Math.round(rowRect.right)
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == 375

        assert m["docScrollWidth"] <= m["innerWidth"],
               "expected no horizontal page overflow at 375px, got #{inspect(m)}"

        assert m["tileLeft"] >= 0 and m["tileRight"] <= m["innerWidth"],
               "expected tiles inside 375px viewport, got #{inspect(m)}"

        assert m["rowRight"] <= m["sectionRight"],
               "expected tile row inside section, got #{inspect(m)}"

        assert m["rowScrollWidth"] <= m["rowClientWidth"],
               "expected all 11 tiles visible without horizontal clipping, got #{inspect(m)}"
      end
    )
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "long first word shows all boxes without horizontal scroll at 320px", %{conn: conn} do
    assert_long_word_fits(conn, "neuroendocrinologia", 320)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "long first word shows all boxes without horizontal scroll at 375px", %{conn: conn} do
    assert_long_word_fits(conn, "desenvolvimentista", 375)
  end

  @tag browser_context_opts: [viewport: %{width: 390, height: 844}, is_mobile: true]
  test "match room name is readable in full at 390px", %{conn: conn} do
    assert_full_room_name(conn, "Noite de palavras", 390)
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "match room name is readable in full at 320px", %{conn: conn} do
    assert_full_room_name(conn, "Noite de palavras", 320)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "long single-word room name does not overflow at 375px", %{conn: conn} do
    assert_full_room_name(conn, "Supercalifragilisticexpialidocious", 375)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "10-letter word fits at 375px", %{conn: conn} do
    assert_word_fits_panel(conn, "computação", 375)
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "10-letter word fits at 320px", %{conn: conn} do
    assert_word_fits_panel(conn, "computação", 320)
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "10-letter word shows a continuation mark at 320px", %{conn: conn} do
    m = assert_word_fits_panel(conn, "computação", 320)
    assert m["rowTileCounts"] == [5, 5]
    assert m["visibleMarks"] == 1
  end

  @tag browser_context_opts: [viewport: %{width: 347, height: 740}, is_mobile: true]
  test "10-letter word shows a continuation mark at 347px", %{conn: conn} do
    m = assert_word_fits_panel(conn, "computação", 347)
    assert m["rowTileCounts"] == [5, 5]
    assert m["visibleMarks"] == 1
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "10-letter word stays on one row with no mark at 375px", %{conn: conn} do
    m = assert_word_fits_panel(conn, "computação", 375)
    assert m["rowTileCounts"] == [10]
    assert m["visibleMarks"] == 0
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "seeded phrase keeps artificial in one row at 320px", %{conn: conn} do
    m = assert_word_fits_panel(conn, "inteligência artificial", 320)
    assert [first, second] = m["groupMetrics"]
    assert first["rowTileCounts"] == [6, 6]
    assert first["visibleMarks"] == 1
    assert second["rowTileCounts"] == [10]
    assert second["visibleMarks"] == 0
  end

  @tag browser_context_opts: [viewport: %{width: 347, height: 740}, is_mobile: true]
  test "seeded phrase keeps artificial in one row at 347px", %{conn: conn} do
    m = assert_word_fits_panel(conn, "inteligência artificial", 347)
    assert [first, second] = m["groupMetrics"]
    assert first["rowTileCounts"] == [6, 6]
    assert first["visibleMarks"] == 1
    assert second["rowTileCounts"] == [10]
    assert second["visibleMarks"] == 0
  end

  @tag browser_context_opts: [viewport: %{width: 1440, height: 900}]
  test "18-letter word fits one row at 1440px", %{conn: conn} do
    m = assert_word_fits_panel(conn, "desenvolvimentista", 1440)
    assert m["rowCount"] == 1
    assert m["rowTileCounts"] == [18]
    assert m["visibleMarks"] == 0
  end

  @tag browser_context_opts: [viewport: %{width: 1024, height: 768}]
  test "18-letter word wraps cleanly at 1024px", %{conn: conn} do
    m = assert_word_fits_panel(conn, "desenvolvimentista", 1024)
    assert m["rowCount"] == 2
    assert m["rowTileCounts"] == [9, 9]
    assert m["visibleMarks"] == 1
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "8-letter word stays one row with no mark at 320px", %{conn: conn} do
    m = assert_word_fits_panel(conn, "abacates", 320)
    assert m["rowCount"] == 1
    assert m["visibleMarks"] == 0
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "8-letter board keeps one row with no mark below 292px", %{conn: conn} do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Frutas", language: "pt")
    for text <- ~w(abacates vento nuvem trovão), do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    fix_match_draw(player_order: [guest.id, owner.id], word_order: ["abacates"])
    :ok = Games.start_game(Scope.for_player(owner), game.id)

    parent = self()

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-word-tiles")
    |> evaluate(
      """
      () => {
        const tilesRoot = document.querySelector('#match-word-tiles');
        tilesRoot.style.width = '281px';
        tilesRoot.getBoundingClientRect();
        const rows = Array.from(tilesRoot.querySelectorAll('[data-word-row]'));
        const marks = Array.from(tilesRoot.querySelectorAll('[data-word-continuation]'));
        return {
          width: Math.round(tilesRoot.getBoundingClientRect().width),
          domRowCounts: rows.map((r) => r.querySelectorAll('span').length),
          visibleMarks: marks.filter((el) => getComputedStyle(el).display !== 'none').length
        };
      }
      """,
      [is_function: true],
      fn m -> send(parent, {:narrow_board, m}) end
    )

    assert_receive {:narrow_board, m}
    assert m["width"] == 281
    assert m["domRowCounts"] == [8]
    assert m["visibleMarks"] == 0
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "8-letter word fits one row at 375px", %{conn: conn} do
    m = assert_word_fits_panel(conn, "abacates", 375)
    assert m["rowCount"] == 1
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "9-letter word fits one row at 375px", %{conn: conn} do
    m = assert_word_fits_panel(conn, "chocolate", 375)
    assert m["rowCount"] == 1
  end

  defp assert_long_word_fits(conn, word_text, width) do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Ciência", language: "pt")

    for text <- [word_text, "vento", "nuvem", "trovão"],
        do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    fix_match_draw(player_order: [guest.id, owner.id], word_order: [word_text])
    :ok = Games.start_game(Scope.for_player(owner), game.id)

    expected_count = String.length(word_text)

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-word-tiles")
    |> evaluate(
      """
      () => {
        const doc = document.documentElement;
        const tilesRoot = document.querySelector('#match-word-tiles');
        const spans = Array.from(tilesRoot.querySelectorAll('div[aria-hidden="true"] span'));
        const groups = Array.from(tilesRoot.querySelectorAll('div[aria-hidden="true"] > div'));
        return {
          innerWidth: window.innerWidth,
          docScrollWidth: doc.scrollWidth,
          tileCount: spans.length,
          outOfBounds: spans.filter((s) => {
            const r = s.getBoundingClientRect();
            return r.left < 0 || r.right > window.innerWidth;
          }).length,
          overflowingGroups: groups.filter((g) => g.scrollWidth > g.clientWidth).length
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == width

        assert m["docScrollWidth"] <= width,
               "expected no page scroll at #{width}px: #{inspect(m)}"

        assert m["tileCount"] == expected_count
        assert m["outOfBounds"] == 0, "expected all tiles inside #{width}px: #{inspect(m)}"

        assert m["overflowingGroups"] == 0,
               "expected no hidden sideways-scrolling row at #{width}px: #{inspect(m)}"
      end
    )
  end

  defp assert_word_fits_panel(conn, word_text, width) do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Ciência", language: "pt")

    for text <- [word_text, "vento", "nuvem", "trovão"],
        do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    fix_match_draw(player_order: [guest.id, owner.id], word_order: [word_text])
    :ok = Games.start_game(Scope.for_player(owner), game.id)

    expected_count = word_text |> String.replace(" ", "") |> String.length()
    parent = self()

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-word-tiles")
    |> evaluate(
      """
      () => {
        const doc = document.documentElement;
        const panel = document.querySelector('#match-first-word');
        const panelRect = panel.getBoundingClientRect();
        const tilesRoot = document.querySelector('#match-word-tiles');
        const groups = Array.from(tilesRoot.querySelectorAll('[data-word-group]'));
        const spans = Array.from(tilesRoot.querySelectorAll('div[aria-hidden="true"] span'));
        const marks = Array.from(tilesRoot.querySelectorAll('[data-word-continuation]'));
        const visibleMarks = marks.filter((el) => getComputedStyle(el).display !== 'none').length;

        const rowBuckets = new Map();
        for (const span of spans) {
          const top = Math.round(span.getBoundingClientRect().top);
          rowBuckets.set(top, (rowBuckets.get(top) || 0) + 1);
        }

        const outsidePanel = spans.filter((s) => {
          const r = s.getBoundingClientRect();
          return r.left < panelRect.left - 0.5 || r.right > panelRect.right + 0.5;
        }).length;

        const outsideGroup = groups.reduce((acc, g) => {
          const gr = g.getBoundingClientRect();
          const gSpans = Array.from(g.querySelectorAll('span'));
          return acc + gSpans.filter((s) => {
            const r = s.getBoundingClientRect();
            return r.left < gr.left - 0.5 || r.right > gr.right + 0.5;
          }).length;
        }, 0);

        return {
          innerWidth: window.innerWidth,
          docScrollWidth: doc.scrollWidth,
          tileCount: spans.length,
          rowCount: rowBuckets.size,
          rowTileCounts: Array.from(rowBuckets.entries()).sort((a, b) => a[0] - b[0]).map((e) => e[1]),
          visibleMarks,
          outsidePanel,
          outsideGroup,
          overflowingGroups: groups.filter((g) => g.scrollWidth > g.clientWidth).length,
          groupMetrics: groups.map((g) => {
            const gSpans = Array.from(g.querySelectorAll('span'));
            const gRows = new Map();
            for (const s of gSpans) {
              const top = Math.round(s.getBoundingClientRect().top);
              gRows.set(top, (gRows.get(top) || 0) + 1);
            }
            const gMarks = Array.from(g.querySelectorAll('[data-word-continuation]'));
            return {
              rowTileCounts: Array.from(gRows.entries()).sort((a, b) => a[0] - b[0]).map((e) => e[1]),
              visibleMarks: gMarks.filter((el) => getComputedStyle(el).display !== 'none').length
            };
          })
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == width
        assert m["docScrollWidth"] <= width, "page overflow at #{width}px: #{inspect(m)}"
        assert m["tileCount"] == expected_count

        assert m["outsidePanel"] == 0,
               "tiles outside #match-first-word at #{width}px: #{inspect(m)}"

        assert m["outsideGroup"] == 0,
               "tiles outside [data-word-group] at #{width}px: #{inspect(m)}"

        assert m["overflowingGroups"] == 0, "overflowing group at #{width}px: #{inspect(m)}"
        send(parent, {:word_metrics, m})
      end
    )

    assert_receive {:word_metrics, metrics}
    metrics
  end

  defp assert_full_room_name(conn, room_name, width) do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    for text <- ~w(alfa bravo charlie delta), do: insert(:word, text: text)

    {:ok, game} = Games.create_game(owner.id, %{name: room_name, max_players: 4})
    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    :ok = Games.start_game(Scope.for_player(owner), game.id)

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
    |> evaluate(
      """
      () => {
        const roomName = document.querySelector('#match-room-name');
        const doc = document.documentElement;
        return {
          text: roomName.textContent.trim(),
          scrollWidth: roomName.scrollWidth,
          clientWidth: roomName.clientWidth,
          innerWidth: window.innerWidth,
          docScrollWidth: doc.scrollWidth
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["text"] == room_name
        assert m["innerWidth"] == width
        assert m["docScrollWidth"] <= width

        assert m["scrollWidth"] <= m["clientWidth"],
               "expected full room name at #{width}px: #{inspect(m)}"
      end
    )
  end

  defp visit_lobby(session, game_id, room_name) do
    session
    |> visit(~p"/rooms/#{game_id}")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("h1", text: room_name)
  end
end
