defmodule ForkaWeb.E2E.MatchGuessTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]

  alias Forka.Games
  alias Forka.Scope

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "guess reveals folded letter and scores live for both", %{conn: conn} = context do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Escola", language: "pt")

    for text <- ["lição", "vento", "nuvem", "trovão"],
        do: insert(:word, text: text, category: cat, hint: "Tarefa secreta")

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)

    fix_match_draw(
      player_order: [guest.id, owner.id],
      word_order: ["lição", "vento", "nuvem", "trovão"]
    )

    :ok = Games.start_game(Scope.for_player(owner), game.id)

    # Player 1 (bruno) on desktop (1280x800); Player 2 (lia) on phone (375x812)
    desktop =
      conn
      |> log_in(guest)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, bruno!")
      |> assert_has(~s|section#match-keyboard[aria-label="Letras"][data-disabled="false"]|)
      |> assert_has(
        "#match-keyboard [data-keyboard-desktop-note]",
        text: "Clique numa letra ou digite no teclado. Acentos e Ç contam como a letra base."
      )

    phone =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> log_in(owner)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("h1#match-turn-heading", text: "Vez de bruno")
      |> assert_has(~s|section#match-keyboard[aria-label="Letras"][data-disabled="true"]|)
      |> assert_has("#match-keyboard [data-keyboard-phone-wait]", text: "Aguarde sua vez")

    # Player 1 taps on-screen C -> reveals Ç (+10 pts) on both browsers
    desktop =
      desktop
      |> click(~s|#match-keyboard button[data-letter="C"]|)
      |> assert_has("#match-word-tiles", text: "Ç")
      |> assert_has("#match-player-score-#{guest.id}", text: "10 pts")
      |> assert_has(~s|#match-keyboard button[data-letter="C"][disabled][aria-label="C, certa"]|)

    phone =
      phone
      |> assert_has("#match-word-tiles", text: "Ç")
      |> assert_has("#match-player-score-#{guest.id}", text: "10 pts")
      |> assert_has(~s|#match-keyboard button[data-letter="C"][disabled][aria-label="C, certa"]|)

    # Player 2 tries out of turn: keys disabled with aria-describedby, physical keypress does nothing
    phone =
      phone
      |> assert_has(
        ~s|#match-keyboard button[data-letter="L"][disabled][aria-describedby="match-keyboard-wait-note"]|
      )
      |> press("body", "l")
      |> assert_has("h1#match-turn-heading", text: "Vez de bruno")
      |> assert_has("#match-player-score-#{owner.id}", text: "0 pts")

    # Key repeat and IME composition events are ignored by GameKeyboard hook;
    # then typing "a" on desktop physical keyboard reveals Ã (+10 pts -> 20 pts)
    # and flushes the socket so L and I staying enabled proves repeat/IME were ignored.
    desktop =
      desktop
      |> evaluate(
        """
        () => {
          window.dispatchEvent(new KeyboardEvent('keydown', { key: 'l', repeat: true, bubbles: true }));
          window.dispatchEvent(new KeyboardEvent('keydown', { key: 'i', isComposing: true, bubbles: true }));
          return true;
        }
        """,
        [is_function: true],
        fn ok -> assert ok end
      )
      |> press("body", "a")
      |> assert_has("#match-word-tiles", text: "Ã")
      |> assert_has("#match-player-score-#{guest.id}", text: "20 pts")
      |> assert_has(~s|#match-keyboard button[data-letter="A"][disabled][aria-label="A, certa"]|)
      |> assert_has(~s|#match-keyboard button[data-letter="L"]:not([disabled])|)
      |> assert_has(~s|#match-keyboard button[data-letter="I"]:not([disabled])|)

    phone =
      phone
      |> assert_has("#match-word-tiles", text: "Ã")
      |> assert_has("#match-player-score-#{guest.id}", text: "20 pts")
      |> assert_has(~s|#match-keyboard button[data-letter="A"][disabled][aria-label="A, certa"]|)

    # Player 1 types wrong letter "z" on desktop -> rope drops to 5, turn passes to player 2
    desktop =
      desktop
      |> press("body", "z")
      |> assert_has(~s|#match-keyboard button[data-letter="Z"][disabled][aria-label="Z, errada"]|)
      |> assert_has("#match-viewer-rope", text: "5 de 6")
      |> assert_has("h1#match-turn-heading", text: "Vez de lia")
      |> assert_has(~s|section#match-keyboard[data-disabled="true"]|)

    # Narrow width (375px): typing switch is visible; when off, physical keys are ignored
    # while on-screen keys still guess
    phone =
      phone
      |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
      |> assert_has(~s|section#match-keyboard[data-disabled="false"]|)
      |> assert_has(~s|#match-keyboard button[data-letter="Z"][disabled][aria-label="Z, errada"]|)
      |> assert_has("#match-keyboard-shortcuts-toggle",
        text: "Atalho de digitação: ligado. Desligar"
      )
      |> click("#match-keyboard-shortcuts-toggle")
      |> assert_has(~s|section#match-keyboard[data-shortcuts="off"]|)
      |> assert_has("#match-keyboard-shortcuts-toggle",
        text: "Atalho de digitação: desligado. Ligar"
      )
      |> press("body", "l")

    # Player 2 taps wrong letter X on phone -> rope drops to 5, turn passes back to player 1, L stayed unguessed
    phone =
      phone
      |> click(~s|#match-keyboard button[data-letter="X"]|)
      |> assert_has(~s|#match-keyboard button[data-letter="X"][disabled][aria-label="X, errada"]|)
      |> assert_has(~s|#match-keyboard button[data-letter="L"][aria-label="L"]|)
      |> refute_has("#match-word-tiles [data-word-group]", text: "L")
      |> assert_has("#match-player-score-#{owner.id}", text: "0 pts")
      |> assert_has("#match-viewer-rope", text: "5 de 6")
      |> assert_has("h1#match-turn-heading", text: "Vez de bruno")
      |> assert_has(~s|section#match-keyboard[data-disabled="true"]|)

    desktop =
      desktop
      |> assert_has("h1#match-turn-heading", text: "Sua vez, bruno!")
      |> assert_has(~s|section#match-keyboard[data-disabled="false"]|)
      |> assert_has(~s|#match-keyboard button[data-letter="X"][disabled][aria-label="X, errada"]|)

    # End: both browsers show identical word, scores, used keys, and player on turn, with no leaked answer
    for session <- [desktop, phone] do
      session
      |> assert_has("#match-word-tiles", text: "Ç")
      |> assert_has("#match-word-tiles", text: "Ã")
      |> assert_has("#match-player-score-#{guest.id}", text: "20 pts")
      |> assert_has("#match-player-score-#{owner.id}", text: "0 pts")
      |> assert_has(~s|#match-player-#{guest.id}[aria-current="true"]|)
      |> evaluate(
        "() => document.documentElement.innerHTML.toLowerCase()",
        [is_function: true],
        fn html ->
          refute html =~ "lição"
          assert html =~ "tarefa secreta"
        end
      )
    end
  end

  @tag browser_context_opts: [viewport: %{width: 640, height: 800}]
  test "shortcut switch works at 640px", %{conn: conn} do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Escola", language: "pt")
    for text <- ~w(lição vento nuvem trovão), do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    fix_match_draw(player_order: [guest.id, owner.id], word_order: ["lição"])
    :ok = Games.start_game(Scope.for_player(owner), game.id)

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-keyboard-shortcuts-toggle",
      text: "Atalho de digitação: ligado. Desligar"
    )
    |> click("#match-keyboard-shortcuts-toggle")
    |> assert_has(~s|section#match-keyboard[data-shortcuts="off"]|)
    |> press("body", "l")
    |> click(~s|#match-keyboard button[data-letter="C"]|)
    |> assert_has("#match-word-tiles", text: "Ç")
    |> assert_has("#match-player-score-#{guest.id}", text: "10 pts")
    |> assert_has(~s|#match-keyboard button[data-letter="L"]:not([disabled])|)
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "keyboard fits 18-letter word at 320px", %{conn: conn} = context do
    assert_phone_keyboard_layout(conn, context, 320, 568, 6, fits_in_viewport?: false)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "keyboard fits 18-letter word at 375px", %{conn: conn} = context do
    assert_phone_keyboard_layout(conn, context, 375, 812, 7, fits_in_viewport?: true)
  end

  defp assert_phone_keyboard_layout(conn, context, width, height, expected_cols, opts) do
    fits_in_viewport? = Keyword.fetch!(opts, :fits_in_viewport?)
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Ciência", language: "pt")

    for text <- ["desenvolvimentista", "vento", "nuvem", "trovão"],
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

    # Keep owner connected too so this keyboard-fit check does not include the offline badge.
    context
    |> second_session()
    |> log_in(owner)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")

    # Active turn: horizontal fit, touch targets, non-overlap, and bottom pinning
    session =
      conn
      |> log_in(guest)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> refute_has("#match-player-offline-#{owner.id}")
      |> assert_has("#match-word-tiles[data-word-count='1']")
      |> assert_has(~s|section#match-keyboard[data-disabled="false"]|)
      |> evaluate(
        """
        () => {
          const main = document.querySelector('#match-stage-card');
          const rope = document.querySelector('#match-viewer-rope');
          const kb = document.querySelector('#match-keyboard');
          const toggle = document.querySelector('#match-keyboard-shortcuts-toggle');
          const toggleRect = toggle.getBoundingClientRect();
          const keys = Array.from(kb.querySelectorAll('button[data-letter]'));
          const rects = keys.map((k) => k.getBoundingClientRect());
          const firstRowTop = Math.round(rects[0].top);
          const firstRowCount = rects.filter((r) => Math.abs(Math.round(r.top) - firstRowTop) <= 2).length;
          const minWidth = Math.min(...rects.map((r) => r.width));
          const minHeight = Math.min(...rects.map((r) => r.height));
          const lastKeyBottom = Math.max(...rects.map((r) => r.bottom));
          const outOfBounds = rects.filter((r) => r.left < 0 || r.right > window.innerWidth + 0.5).length;
          return {
            innerWidth: window.innerWidth,
            innerHeight: window.innerHeight,
            docScrollWidth: document.documentElement.scrollWidth,
            docScrollHeight: document.documentElement.scrollHeight,
            toggleVisible: toggleRect.width > 0 && toggleRect.height > 0,
            toggleHeight: Math.round(toggleRect.height),
            toggleLeft: toggleRect.left,
            toggleRight: toggleRect.right,
            keyCount: keys.length,
            firstRowCount,
            minWidth: Math.round(minWidth),
            minHeight: Math.round(minHeight),
            firstKeyTop: Math.round(rects[0].top),
            lastKeyBottom: Math.round(lastKeyBottom),
            ropeBottom: Math.round(rope.getBoundingClientRect().bottom),
            kbBottom: Math.round(kb.getBoundingClientRect().bottom),
            mainBottom: Math.round(main.getBoundingClientRect().bottom),
            outOfBounds
          };
        }
        """,
        [is_function: true],
        fn m ->
          assert m["innerWidth"] == width
          assert m["innerHeight"] == height
          assert m["docScrollWidth"] <= width, "horizontal overflow at #{width}px: #{inspect(m)}"
          assert m["toggleVisible"], "shortcut switch hidden at #{width}px: #{inspect(m)}"
          assert m["toggleHeight"] >= 44, "shortcut switch < 44px at #{width}px: #{inspect(m)}"

          assert m["toggleLeft"] >= 0 and m["toggleRight"] <= width + 0.5,
                 "shortcut switch clipped at #{width}px: #{inspect(m)}"

          assert m["keyCount"] == 26

          assert m["firstRowCount"] == expected_cols,
                 "expected #{expected_cols} cols at #{width}px: #{inspect(m)}"

          assert m["minWidth"] >= 44, "key width < 44px at #{width}px: #{inspect(m)}"
          assert m["minHeight"] >= 44, "key height < 44px at #{width}px: #{inspect(m)}"
          assert m["outOfBounds"] == 0, "keys clipped at #{width}px: #{inspect(m)}"

          assert m["firstKeyTop"] >= m["ropeBottom"],
                 "keyboard overlaps rope at #{width}px: #{inspect(m)}"

          assert abs(m["mainBottom"] - m["kbBottom"]) <= 20,
                 "keyboard not pinned to bottom of stage at #{width}px: #{inspect(m)}"

          if fits_in_viewport? do
            assert m["docScrollHeight"] <= height,
                   "unexpected vertical scroll at #{width}x#{height}: #{inspect(m)}"

            assert m["lastKeyBottom"] <= height,
                   "last key row below fold at #{width}x#{height}: #{inspect(m)}"

            assert m["lastKeyBottom"] >= height - 24,
                   "keyboard not pinned near viewport bottom at #{width}x#{height}: #{inspect(m)}"
          end
        end
      )

    # Miss passes turn -> out-of-turn phone wait slot fits with zero overflow and stays pinned
    session
    |> click(~s|#match-keyboard button[data-letter="Z"]|)
    |> assert_has(~s|section#match-keyboard[data-disabled="true"]|)
    |> assert_has("#match-keyboard [data-keyboard-phone-wait]", text: "Aguarde sua vez")
    |> evaluate(
      """
      () => {
        const waitEl = document.querySelector('#match-keyboard [data-keyboard-phone-wait]');
        const r = waitEl.getBoundingClientRect();
        return {
          docScrollWidth: document.documentElement.scrollWidth,
          docScrollHeight: document.documentElement.scrollHeight,
          innerWidth: window.innerWidth,
          innerHeight: window.innerHeight,
          waitLeft: r.left,
          waitRight: r.right,
          waitBottom: Math.round(r.bottom),
          waitHeight: r.height
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["docScrollWidth"] <= width, "waiting overflow at #{width}px: #{inspect(m)}"

        assert m["waitLeft"] >= 0 and m["waitRight"] <= width + 0.5,
               "wait note clipped: #{inspect(m)}"

        assert m["waitHeight"] >= 40, "wait note collapsed: #{inspect(m)}"

        if fits_in_viewport? do
          assert m["docScrollHeight"] <= height,
                 "unexpected waiting vertical scroll at #{width}x#{height}: #{inspect(m)}"

          assert m["waitBottom"] <= height,
                 "wait note below fold at #{width}x#{height}: #{inspect(m)}"
        end
      end
    )
  end
end
