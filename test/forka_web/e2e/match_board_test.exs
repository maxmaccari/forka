defmodule ForkaWeb.E2E.MatchBoardTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]

  alias Forka.Games
  alias Forka.Scope

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "MAX-27: phone and desktop live match board", %{conn: conn} = context do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Tecnologia", language: "pt")

    for text <- ["computação quântica", "vento", "nuvem", "trovão"],
        do: insert(:word, text: text, category: cat, hint: "Física avançada")

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)

    fix_match_draw(
      player_order: [guest.id, owner.id],
      word_order: ["computação quântica", "vento", "nuvem", "trovão"]
    )

    :ok = Games.start_game(Scope.for_player(owner), game.id)

    desktop_session =
      conn
      |> log_in(guest)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("header[data-match-header]")
      |> refute_has("header[data-player-header]")
      |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, bruno!")
      |> assert_has("#match-word-tiles[data-word-count='2']")
      |> assert_has("#match-player-score-#{guest.id}", text: "0 pts")
      |> assert_has("#match-player-score-#{owner.id}", text: "0 pts")
      |> assert_has("#match-viewer-rope", text: "6 de 6")

    phone_session =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> log_in(owner)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("header[data-match-header]")
      |> refute_has("header[data-player-header]")
      |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
      |> assert_has("h1#match-turn-heading", text: "Vez de bruno")
      |> assert_has("#match-word-tiles[data-word-count='2']")
      |> assert_has("#match-player-score-#{guest.id}", text: "0 pts")
      |> assert_has("#match-player-score-#{owner.id}", text: "0 pts")
      |> assert_has("#match-viewer-rope", text: "6 de 6")

    # Answer never reaches either browser DOM
    for session <- [desktop_session, phone_session] do
      evaluate(
        session,
        "() => document.documentElement.innerHTML.toLowerCase()",
        [is_function: true],
        fn html ->
          refute html =~ "computação"
          refute html =~ "quântica"
          refute html =~ "física avançada"
        end
      )
    end

    # Live update (no reload): hit "c" reveals C and Ç and updates score to 30 pts on both browsers
    :ok = Games.guess(Scope.for_player(guest), game.id, "c")

    desktop_session =
      desktop_session
      |> assert_has("#match-word-tiles", text: "Ç")
      |> assert_has("#match-player-score-#{guest.id}", text: "30 pts")

    phone_session =
      phone_session
      |> assert_has("#match-word-tiles", text: "Ç")
      |> assert_has("#match-player-score-#{guest.id}", text: "30 pts")

    # Live miss (no reload): rope drops to 5 and turn passes to lia on both browsers
    :ok = Games.guess(Scope.for_player(guest), game.id, "z")

    desktop_session =
      desktop_session
      |> assert_has("h1#match-turn-heading", text: "Vez de lia")
      |> assert_has("#match-viewer-rope", text: "5 de 6")
      |> assert_has(~s|#match-player-#{owner.id}[aria-current="true"]|)

    phone_session =
      phone_session
      |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
      |> assert_has("#match-viewer-rope", text: "6 de 6")
      |> assert_has(~s|#match-player-#{owner.id}[aria-current="true"]|)

    # Phone player reloads -> both browsers still show identical masked word, player cards, scores, ropes, and turn
    phone_session
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> refute_has("header[data-player-header]")
    |> assert_has("#match-word-tiles", text: "Ç")
    |> assert_has("#match-player-score-#{guest.id}", text: "30 pts")
    |> assert_has("#match-player-score-#{owner.id}", text: "0 pts")
    |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
    |> assert_has(~s|#match-player-#{owner.id}[aria-current="true"]|)
    |> assert_has("#match-viewer-rope", text: "6 de 6")

    desktop_session
    |> assert_has("#match-word-tiles", text: "Ç")
    |> assert_has("#match-player-score-#{guest.id}", text: "30 pts")
    |> assert_has("#match-player-score-#{owner.id}", text: "0 pts")
    |> assert_has("h1#match-turn-heading", text: "Vez de lia")
    |> assert_has(~s|#match-player-#{owner.id}[aria-current="true"]|)
    |> assert_has("#match-viewer-rope", text: "5 de 6")
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "MAX-27: 18-letter word wraps as one at 320px", %{conn: conn} do
    assert_wrapped_single_word(conn, "desenvolvimentista", 320)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "MAX-27: 18-letter word wraps as one at 375px", %{conn: conn} do
    assert_wrapped_single_word(conn, "desenvolvimentista", 375)
  end

  @tag browser_context_opts: [viewport: %{width: 1024, height: 768}]
  test "MAX-27: 12, 14, 16 fit one row and 18 wraps at 1024px", %{conn: conn} do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Ciência", language: "pt")

    for text <- ~w(desenvolvida constitucional inconstitucional desenvolvimentista),
        do: insert(:word, text: text, category: cat)

    session = log_in(conn, guest)

    session =
      Enum.reduce(
        [
          {"desenvolvida", 1, 0},
          {"constitucional", 1, 0},
          {"inconstitucional", 1, 0},
          {"desenvolvimentista", 2, 1}
        ],
        session,
        fn {word_text, expected_rows, expected_marks}, sess ->
          {:ok, game} =
            Games.create_game(owner.id, %{
              name: "Noite de palavras",
              max_players: 4,
              word_options: %{language: "pt", category_ids: [cat.id]}
            })

          {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
          fix_match_draw(player_order: [guest.id, owner.id], word_order: [word_text])
          :ok = Games.start_game(Scope.for_player(owner), game.id)

          sess =
            sess
            |> visit(~p"/rooms/#{game.id}/match")
            |> assert_has("[data-phx-main].phx-connected")
            |> assert_has("#match-word-tiles[data-word-count='1']")
            |> evaluate(
              """
              () => {
                const doc = document.documentElement;
                const panel = document.querySelector('#match-first-word');
                const panelRect = panel.getBoundingClientRect();
                const tilesRoot = document.querySelector('#match-word-tiles');
                const groups = Array.from(tilesRoot.querySelectorAll('[data-word-group]'));
                const tiles = Array.from(tilesRoot.querySelectorAll('[data-word-group] span'));
                const marks = Array.from(tilesRoot.querySelectorAll('[data-word-continuation]'));
                const rowTops = new Set(tiles.map((t) => Math.round(t.getBoundingClientRect().top)));
                const visibleMarks = marks.filter((el) => getComputedStyle(el).display !== 'none').length;
                const outsidePanel = tiles.filter((t) => {
                  const r = t.getBoundingClientRect();
                  return r.left < panelRect.left - 0.5 || r.right > panelRect.right + 0.5;
                }).length;
                return {
                  docScrollWidth: doc.scrollWidth,
                  innerWidth: window.innerWidth,
                  tilesWidth: tilesRoot.clientWidth,
                  groupCount: groups.length,
                  tileCount: tiles.length,
                  rowCount: rowTops.size,
                  visibleMarks,
                  outsidePanel,
                  overflowingGroups: groups.filter((g) => g.scrollWidth > g.clientWidth).length
                };
              }
              """,
              [is_function: true],
              fn m ->
                assert m["docScrollWidth"] <= 1024, "#{word_text}: #{inspect(m)}"
                assert m["groupCount"] == 1
                assert m["tileCount"] == String.length(word_text)
                assert m["outsidePanel"] == 0, "#{word_text}: #{inspect(m)}"
                assert m["overflowingGroups"] == 0, "#{word_text}: #{inspect(m)}"

                assert m["rowCount"] == expected_rows,
                       "expected #{expected_rows} row(s) for #{word_text} (#{String.length(word_text)}) at 1024px (tilesWidth=#{m["tilesWidth"]}): #{inspect(m)}"

                assert m["visibleMarks"] == expected_marks,
                       "expected #{expected_marks} mark(s) for #{word_text}: #{inspect(m)}"
              end
            )
            |> visit(~p"/")
            |> assert_has("[data-phx-main].phx-connected")

          :ok = Games.give_up_game(Scope.for_player(owner), game.id)
          :ok = Games.give_up_game(Scope.for_player(guest), game.id)
          :ok = Games.archive_game(Scope.for_player(owner), game.id)
          sess
        end
      )

    _ = session
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "MAX-27: long one-word room name fits at 320px", %{conn: conn} do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    for text <- ~w(alfa bravo charlie delta), do: insert(:word, text: text)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Supercalifragilisticexpialidocious",
        max_players: 4
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    :ok = Games.start_game(Scope.for_player(owner), game.id)

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-room-name", text: "Supercalifragilisticexpialidocious")
    |> evaluate(
      "() => ({ innerWidth: window.innerWidth, docScrollWidth: document.documentElement.scrollWidth })",
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == 320
        assert m["docScrollWidth"] <= 320, "overflow at 320px: #{inspect(m)}"
      end
    )
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "MAX-27: 10-letter word fits one row at 375px", %{conn: conn} do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Tech", language: "pt")
    for text <- ~w(computação vento nuvem trovão), do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    fix_match_draw(player_order: [guest.id, owner.id], word_order: ["computação"])
    :ok = Games.start_game(Scope.for_player(owner), game.id)

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-word-tiles[data-word-count='1']")
    |> evaluate(
      """
      () => {
        const tiles = Array.from(document.querySelectorAll('#match-word-tiles [data-word-group] span'));
        const rowTops = new Set(tiles.map((t) => Math.round(t.getBoundingClientRect().top)));
        return {
          innerWidth: window.innerWidth,
          docScrollWidth: document.documentElement.scrollWidth,
          tileCount: tiles.length,
          rowCount: rowTops.size
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == 375
        assert m["docScrollWidth"] <= 375, "overflow at 375px: #{inspect(m)}"
        assert m["tileCount"] == 10
        assert m["rowCount"] == 1, "expected 10-letter word on 1 row at 375px: #{inspect(m)}"
      end
    )
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "MAX-27: long category fits header at 320px", %{conn: conn} do
    assert_long_category_header(conn, 320)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "MAX-27: long category fits header at 375px", %{conn: conn} do
    assert_long_category_header(conn, 375)
  end

  @tag browser_context_opts: [viewport: %{width: 1024, height: 800}]
  test "MAX-27: on-turn card full name at 1024px", %{conn: conn} do
    assert_desktop_on_turn_card_names(conn, 1024)
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "MAX-27: on-turn card full name at 1280px", %{conn: conn} do
    assert_desktop_on_turn_card_names(conn, 1280)
  end

  @tag browser_context_opts: [viewport: %{width: 1110, height: 800}]
  test "MAX-27: 18-letter word fits one row at 1110px", %{conn: conn} do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Ciência", language: "pt")

    for text <- ~w(desenvolvimentista vento nuvem trovão),
        do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    fix_match_draw(player_order: [guest.id, owner.id], word_order: ["desenvolvimentista"])
    :ok = Games.start_game(Scope.for_player(owner), game.id)

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-word-tiles[data-word-count='1']")
    |> evaluate(
      """
      () => {
        const tilesRoot = document.querySelector('#match-word-tiles');
        const tiles = Array.from(tilesRoot.querySelectorAll('[data-word-group] span'));
        const marks = Array.from(tilesRoot.querySelectorAll('[data-word-continuation]'));
        const rowTops = new Set(tiles.map((t) => Math.round(t.getBoundingClientRect().top)));
        return {
          tilesWidth: tilesRoot.clientWidth,
          rowCount: rowTops.size,
          visibleMarks: marks.filter((el) => getComputedStyle(el).display !== 'none').length
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["tilesWidth"] >= 732 and m["tilesWidth"] < 768,
               "expected container between 732px and 768px: #{inspect(m)}"

        assert m["rowCount"] == 1,
               "expected 18-letter word on 1 row at #{m["tilesWidth"]}px: #{inspect(m)}"

        assert m["visibleMarks"] == 0, "expected 0 continuation marks: #{inspect(m)}"
      end
    )
  end

  defp assert_long_category_header(conn, width) do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")

    cat =
      insert(:category,
        name: "Ciências da Computação e Engenharia de Software",
        language: "pt"
      )

    for text <- ~w(algoritmo vento nuvem trovão),
        do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Supercalifragilisticexpialidocious",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    fix_match_draw(player_order: [guest.id, owner.id], word_order: ["algoritmo"])
    :ok = Games.start_game(Scope.for_player(owner), game.id)

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
    |> evaluate(
      """
      () => {
        const doc = document.documentElement;
        const header = document.querySelector('header[data-match-header]');
        const title = document.querySelector('#match-room-name');
        const progress = document.querySelector('#match-word-progress');
        const category = document.querySelector('#match-word-category');
        const toggle = document.querySelector('[data-theme-toggle]');
        const rect = (el) => {
          const r = el.getBoundingClientRect();
          return {left: r.left, right: r.right, width: r.width, height: r.height};
        };
        return {
          innerWidth: window.innerWidth,
          docScrollWidth: doc.scrollWidth,
          headerHeight: Math.round(header.getBoundingClientRect().height),
          title: rect(title),
          progress: rect(progress),
          category: rect(category),
          toggle: rect(toggle)
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == width
        assert m["docScrollWidth"] <= width, "horizontal overflow at #{width}px: #{inspect(m)}"
        assert m["headerHeight"] <= 140, "header too tall at #{width}px: #{inspect(m)}"

        for key <- ~w(title progress category toggle) do
          box = m[key]
          assert box["width"] > 0 and box["height"] > 0, "#{key} collapsed: #{inspect(m)}"
          assert box["left"] >= 0 and box["right"] <= width, "#{key} out of bounds: #{inspect(m)}"
        end
      end
    )
  end

  defp assert_desktop_on_turn_card_names(conn, width) do
    owner = insert(:player, username: "beatrizlima")
    guest = insert(:player, username: "alexandrino")
    cat = insert(:category, name: "Ciência", language: "pt")

    for text <- ~w(paralelepipedo maravilhosas vento nuvem),
        do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)

    fix_match_draw(
      player_order: [guest.id, owner.id],
      word_order: ~w(paralelepipedo maravilhosas vento nuvem)
    )

    :ok = Games.start_game(Scope.for_player(owner), game.id)

    session =
      conn
      |> log_in(guest)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-player-#{guest.id}[aria-current='true']")

    # Own player reaches 100 pts while still on turn
    for letter <- ~w(e p a l), do: :ok = Games.guess(Scope.for_player(guest), game.id, letter)

    session =
      session
      |> assert_has("#match-player-score-#{guest.id}", text: "100 pts")
      |> assert_card_name_not_truncated(guest.id, "alexandrino", true, "100 pts", width)

    # Miss passes turn; other player closes word 1 and reaches 180 pts on turn
    :ok = Games.guess(Scope.for_player(guest), game.id, "z")
    for letter <- ~w(r i d o), do: :ok = Games.guess(Scope.for_player(owner), game.id, letter)

    session
    |> assert_has("#match-player-#{owner.id}[aria-current='true']")
    |> assert_has("#match-player-score-#{owner.id}", text: "180 pts")
    |> assert_card_name_not_truncated(owner.id, "beatrizlima", false, "180 pts", width)
  end

  defp assert_card_name_not_truncated(
         session,
         player_id,
         username,
         viewer?,
         expected_score,
         width
       ) do
    evaluate(
      session,
      """
      () => {
        const playerId = #{inspect(player_id)};
        const username = #{inspect(username)};
        const card = document.querySelector(`#match-player-${playerId}`);
        const nameEl = Array.from(card.querySelectorAll('span')).find((el) =>
          el.textContent.trim().startsWith(username)
        );
        const scoreEl = document.querySelector(`#match-player-score-${playerId}`);
        const cardRect = card.getBoundingClientRect();
        const nameRect = nameEl.getBoundingClientRect();
        return {
          cardText: card.textContent.replace(/\\s+/g, ' ').trim(),
          nameText: nameEl.textContent.replace(/\\s+/g, ' ').trim(),
          scoreText: scoreEl.textContent.trim(),
          nameScrollWidth: nameEl.scrollWidth,
          nameClientWidth: nameEl.clientWidth,
          nameOverflowX: nameRect.right > cardRect.right + 0.5,
          docScrollWidth: document.documentElement.scrollWidth
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["docScrollWidth"] <= width
        assert m["nameText"] =~ username
        if viewer?, do: assert(m["nameText"] =~ "· você")
        assert m["cardText"] =~ "Na vez"
        assert m["scoreText"] == expected_score
        refute m["nameOverflowX"], "name overflows card at #{width}px: #{inspect(m)}"

        assert m["nameScrollWidth"] <= m["nameClientWidth"],
               "name truncated at #{width}px: #{inspect(m)}"
      end
    )
  end

  defp assert_wrapped_single_word(conn, word_text, width) do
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

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-word-tiles[data-word-count='1']")
    |> evaluate(
      """
      () => {
        const doc = document.documentElement;
        const header = document.querySelector('header[data-match-header]');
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
          headerHeight: header ? Math.round(header.getBoundingClientRect().height) : 0,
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
        assert m["docScrollWidth"] <= width, "horizontal overflow at #{width}px: #{inspect(m)}"
        assert m["headerHeight"] >= 56, "expected >= 56px phone header: #{inspect(m)}"
        assert m["groupCount"] == 1
        assert m["tileCount"] == 18
        assert m["rowCount"] >= 2, "expected 18-letter word to wrap at #{width}px: #{inspect(m)}"

        assert m["visibleMarks"] == m["rowCount"] - 1,
               "expected non-hyphen continuation mark between wrapped rows: #{inspect(m)}"

        assert m["overflowingGroups"] == 0
        assert m["outOfBounds"] == 0, "tiles/chips clipped at #{width}px: #{inspect(m)}"

        assert m["hasFrame"],
               "expected visible single-word frame around wrapped word: #{inspect(m)}"
      end
    )
  end
end
