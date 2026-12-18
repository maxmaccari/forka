defmodule ForkaWeb.E2E.MatchWordClueTest do
  # Runs in Chromium (`mix test.e2e`). `async: false` (shared sandbox): rooms run under
  # `Forka.GamesSupervisor`, and the tests fix `:match_draw` and the games clock.
  use ForkaWeb.E2ECase, async: false

  import ForkaWeb.E2E.NoSideScroll
  import Forka.TestHelpers, only: [fix_match_draw: 1, set_games_clock: 1, track_seated!: 2]

  alias Forka.Games
  alias Forka.Scope
  alias Forka.WorstCaseContent

  @journey_hint "Mamífero que come formigas"

  # Waits for finite animations and two frames (app signals), then measures the board.
  @clue_metrics_js """
  async () => {
    const finite = document.getAnimations().filter((a) => a.effect && a.effect.getComputedTiming().iterations !== Infinity);
    await Promise.all(finite.map((a) => a.finished.catch(() => null)));
    await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));

    const q = (s) => document.querySelector(s);
    const box = (el) => {
      if (!el) return null;
      const r = el.getBoundingClientRect();
      return {top: r.top, bottom: r.bottom, left: r.left, right: r.right, width: r.width, height: r.height};
    };
    const shown = (el) => !!el && getComputedStyle(el).display !== 'none' && el.getBoundingClientRect().width > 1;

    const frame = q('#match-word');
    const legend = q('#match-word-category');
    const pill = q('#match-word-category-pill');
    const pillText = q('#match-word-category-pill > span > span');
    const mode = shown(pill) ? 'pill' : (shown(legend) ? 'legend' : 'none');
    const label = mode === 'pill' ? q('#match-word-category-pill > span') : (mode === 'legend' ? legend : null);
    const labelTextEl = mode === 'pill' ? pillText : legend;
    const tiles = Array.from(document.querySelectorAll('#match-word-tiles [data-word-row] > span'));
    const rowTops = Array.from(new Set(tiles.map((t) => Math.round(t.getBoundingClientRect().top)))).sort((a, b) => a - b);
    const frameBox = box(frame);
    const tilesOutside = tiles.filter((t) => {
      const r = t.getBoundingClientRect();
      return r.left < Math.max(0, frameBox.left) - 0.5 || r.right > Math.min(window.innerWidth, frameBox.right) + 0.5;
    }).length;
    const tilesBottom = Math.max(...tiles.map((t) => t.getBoundingClientRect().bottom));
    const hint = q('#match-word-hint');
    const designedTruncation = new Set([legend, pillText]);
    const board = [q('#match-first-word'), q('#match-turn-banner'), q('header[data-match-header]')].filter(Boolean);
    const overflowing = [];
    for (const root of board) {
      for (const el of [root, ...root.querySelectorAll('*')]) {
        if (designedTruncation.has(el)) continue;
        const s = getComputedStyle(el);
        if (s.overflowX === 'visible' || s.display === 'none') continue;
        // Designed truncation (room name, player names) and visually hidden text are not clipping bugs.
        if (s.textOverflow === 'ellipsis') continue;
        if (el.closest('.sr-only') || (el.clientWidth <= 1 && el.clientHeight <= 1)) continue;
        if (el.scrollWidth > el.clientWidth + 0.5) {
          overflowing.push(el.tagName.toLowerCase() + (el.id ? '#' + el.id : '') + ' ' + el.scrollWidth + '>' + el.clientWidth);
        }
      }
    }
    return {
      vw: window.innerWidth,
      vh: window.innerHeight,
      mode,
      frame: frameBox,
      label: box(label),
      labelText: labelTextEl ? labelTextEl.textContent.trim() : null,
      labelTitle: mode === 'pill' ? pill.getAttribute('title') : (legend ? legend.getAttribute('title') : null),
      labelEllipsis: labelTextEl ? getComputedStyle(labelTextEl).textOverflow : null,
      labelOffset: label ? box(label).top - frameBox.top : null,
      labelToTiles: label && rowTops.length ? rowTops[0] - box(label).bottom : null,
      tileCount: tiles.length,
      rowCount: rowTops.length,
      tilesBottom,
      tilesOutside,
      hint: hint ? Object.assign(box(hint), {overflow: hint.scrollWidth > hint.clientWidth + 0.5}) : null,
      timer: box(q('#match-turn-timer')),
      overflowing
    };
  }
  """

  setup do
    set_games_clock(~U[2030-01-01 12:00:00Z])
    :ok
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "category and word sit together at desktop width", %{conn: conn} do
    %{game: game, guest: guest} = journey_room()

    {_session, m} =
      conn
      |> log_in(guest)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("fieldset#match-word > legend#match-word-category", text: "Animais")
      |> assert_has("#match-word-hint", text: @journey_hint)
      |> assert_has("#match-turn-timer", text: "1:00")
      |> clue_metrics()

    assert m["mode"] == "legend", inspect(m)
    assert m["frame"]["width"] <= 448.5, "frame does not hug an 8-letter word: #{inspect(m)}"
    assert_clue_with_word(m, "Animais", 1, hint: true)
    assert_on_first_screen(m)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 667}, is_mobile: true]
  test "category and word sit together at phone width", %{conn: conn} do
    %{game: game, guest: guest} = journey_room()

    {session, m} =
      conn
      |> log_in(guest)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("fieldset#match-word > legend#match-word-category", text: "Animais")
      |> assert_has("#match-word-hint", text: @journey_hint)
      |> assert_has("#match-turn-timer", text: "1:00")
      |> clue_metrics()

    assert m["mode"] == "legend", inspect(m)
    assert_clue_with_word(m, "Animais", 1, hint: true)
    assert_on_first_screen(m)
    assert_no_side_scroll(session, screen: "match board with clue", widths: [375])
  end

  for {width, height} <- [{320, 568}, {360, 640}, {375, 667}] do
    @tag browser_context_opts: [viewport: %{width: width, height: height}, is_mobile: true]
    test "worst-case clue reads the same at #{width}px", %{conn: conn} do
      width = unquote(width)
      category = WorstCaseContent.longest_category()

      %{game: game, owner: owner, guests: guests} =
        WorstCaseContent.stage_started_match("desenvolvimentista", 2,
          hints: %{"desenvolvimentista" => WorstCaseContent.long_hint(), "vento" => nil}
        )

      _screens = track_seated!(game.id, Enum.map(guests, & &1.id))

      {session, with_hint} =
        conn
        |> log_in(owner)
        |> visit(~p"/rooms/#{game.id}/match")
        |> assert_has("[data-phx-main].phx-connected")
        |> assert_has("#match-word-length", text: "18 letras")
        |> assert_has("#match-word-hint")
        |> assert_has("#match-turn-timer", text: "1:00")
        |> clue_metrics()

      session = assert_no_side_scroll(session, screen: "worst-case clue, hint", widths: [width])
      owner_scope = Scope.for_player(owner)
      for letter <- ~w(d e s n v o l i m t a), do: :ok = Games.guess(owner_scope, game.id, letter)

      {session, without_hint} =
        session
        |> assert_has("#match-word-complete-stage")
        |> click_button("#word-complete-continue-button", "Próxima palavra")
        |> refute_has("#match-word-complete-stage")
        |> assert_has("#match-word-progress", text: "Palavra 2 de 4")
        |> assert_has("#match-word-length", text: "5 letras")
        |> refute_has("#match-word-hint")
        |> clue_metrics()

      assert_no_side_scroll(session, screen: "worst-case clue, no hint", widths: [width])

      expected_mode = if width <= 360, do: "pill", else: "legend"

      for {m, rows, hint?} <- [{with_hint, 2, true}, {without_hint, 1, false}] do
        assert m["vw"] == width
        assert m["mode"] == expected_mode, inspect(m)
        assert_clue_with_word(m, category, rows, hint: hint?)
        assert m["labelTitle"] == category, inspect(m)
        assert m["labelEllipsis"] == "ellipsis", inspect(m)
      end

      # The long hint wraps onto more lines (one line is 32px with its top padding).
      assert with_hint["hint"]["height"] >= 52, "long hint did not wrap: #{inspect(with_hint)}"

      for key <- ~w(labelOffset labelToTiles) do
        assert abs(with_hint[key] - without_hint[key]) <= 1,
               "#{key} moves with the hint: #{with_hint[key]} vs #{without_hint[key]}"
      end

      assert abs(with_hint["label"]["width"] - without_hint["label"]["width"]) <= 1,
             "label width moves with the hint: #{inspect({with_hint["label"], without_hint["label"]})}"
    end
  end

  defp journey_room do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Animais", language: "pt")
    insert(:word, text: "tamanduá", category: cat, hint: @journey_hint)
    for text <- ~w(baleia girafa coruja), do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Sala da Lia",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)

    fix_match_draw(
      player_order: [guest.id, owner.id],
      word_order: ["tamanduá", "baleia", "girafa", "coruja"]
    )

    :ok = Games.start_game(Scope.for_player(owner), game.id)
    %{game: game, owner: owner, guest: guest}
  end

  defp clue_metrics(session) do
    session =
      evaluate(session, @clue_metrics_js, [is_function: true], &send(self(), {:clue_metrics, &1}))

    assert_received {:clue_metrics, metrics}
    {session, metrics}
  end

  # The category sits directly above the word, inside the screen, never on a tile row,
  # and the countdown chip never covers it.
  defp assert_clue_with_word(m, category, rows, hint: hint?) do
    vw = m["vw"]
    label = m["label"]

    assert m["labelText"] == category, inspect(m)
    assert label["left"] >= -0.5 and label["right"] <= vw + 0.5, "label off screen: #{inspect(m)}"
    assert m["labelToTiles"] >= 0, "label overlaps the tiles: #{inspect(m)}"
    assert m["labelToTiles"] <= 72, "label is not next to the word: #{inspect(m)}"
    assert m["rowCount"] == rows, "word took #{m["rowCount"]} rows: #{inspect(m)}"
    assert m["tilesOutside"] == 0, "tiles outside the frame or the screen: #{inspect(m)}"
    assert m["overflowing"] == [], "clipped content: #{inspect(m["overflowing"])}"

    timer = m["timer"]
    assert timer, "countdown chip missing: #{inspect(m)}"

    assert timer["bottom"] <= label["top"] + 0.5 or timer["top"] >= label["bottom"] - 0.5,
           "countdown chip overlaps the category: #{inspect(m)}"

    case {hint?, m["hint"]} do
      {true, hint} when is_map(hint) ->
        assert hint["top"] >= m["tilesBottom"] - 0.5, "hint is not under the word: #{inspect(m)}"

        assert hint["left"] >= -0.5 and hint["right"] <= vw + 0.5,
               "hint off screen: #{inspect(m)}"

        refute hint["overflow"], "hint text clipped: #{inspect(m)}"

      {false, nil} ->
        :ok

      {expected, got} ->
        flunk("hint expected #{expected}, got #{inspect(got)}")
    end
  end

  defp assert_on_first_screen(m) do
    assert m["label"]["top"] >= 0, "category above the screen: #{inspect(m)}"
    assert m["tilesBottom"] <= m["vh"], "word below the first screen: #{inspect(m)}"
  end
end
