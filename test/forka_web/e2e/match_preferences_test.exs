defmodule ForkaWeb.E2E.MatchPreferencesTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]
  import ForkaWeb.E2E.NoSideScroll

  alias Forka.{Games, Scope}

  @connected "[data-phx-main].phx-connected"
  @words ~w(sol mar lua céu)
  @desktop [viewport: %{width: 1280, height: 800}]
  # `has_touch` is what makes Chromium report a coarse pointer, as a phone does.
  @phone [viewport: %{width: 375, height: 812}, is_mobile: true, has_touch: true]

  # Player 1 (bruno) opens; player 2 (lia) owns the room.
  defp stage_match do
    p1 = insert(:player, username: "bruno")
    p2 = insert(:player, username: "lia")
    cat = insert(:category, name: "Clima", language: "pt")
    for text <- @words, do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(p2.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    p1_scope = Scope.for_player(p1)
    p2_scope = Scope.for_player(p2)
    {:ok, :joined} = Games.join_room(p1_scope, game.id)
    fix_match_draw(player_order: [p1.id, p2.id], word_order: @words)
    :ok = Games.start_game(p2_scope, game.id)
    %{game: game, p1: p1, p2: p2, p1_scope: p1_scope, p2_scope: p2_scope}
  end

  # Player 1 closes three words and holds the turn on "céu", with only "U" to find.
  # Player 2 opens words 2 and 4 with a miss, so that rope is frayed.
  defp stage_last_letter do
    %{game: game, p1_scope: p1_scope, p2_scope: p2_scope} = stage = stage_match()

    for {scope, letters} <- [
          {p1_scope, ~w(s o l)},
          {p2_scope, ~w(z)},
          {p1_scope, ~w(m a r l u a)},
          {p2_scope, ~w(z)},
          {p1_scope, ~w(c e)}
        ],
        letter <- letters,
        do: :ok = Games.guess(scope, game.id, letter)

    stage
  end

  defp open_match(session, player, game) do
    session |> log_in(player) |> visit(~p"/rooms/#{game.id}/match") |> assert_has(@connected)
  end

  defp open_menu(session) do
    session |> click("#match-menu-button") |> assert_has("#match-menu-sheet-close:focus")
  end

  defp close_menu(session) do
    session |> click("#match-menu-sheet-close") |> refute_has("#match-menu-sheet")
  end

  defp press_key(session, letter),
    do: click(session, ~s|#match-keyboard button[data-letter="#{letter}"]|)

  defp see_results(session) do
    session
    |> assert_has("#match-word-complete-stage")
    |> click("#word-complete-continue-button")
    |> refute_has("#match-word-complete-stage")
    |> assert_has("#match-results-heading")
  end

  defp assert_js(session, script, expected) do
    evaluate(session, script, [is_function: true], fn value -> assert value == expected end)
  end

  defp style_of(selector, property),
    do: "() => getComputedStyle(document.querySelector('#{selector}')).#{property}"

  @tag browser_context_opts: @phone
  test "JOURNEY: a win drops confetti for player 1 and not for player 2, who turned Animações off",
       %{conn: conn} = context do
    %{game: game, p1: p1, p2: p2} = stage_last_letter()
    fray = style_of("#match-viewer-rope .forka-rope-fray", "animationName")

    p1_session = open_match(conn, p1, game)

    p2_session =
      context
      |> second_session(%{browser_context_opts: @desktop})
      |> open_match(p2, game)
      |> assert_js(fray, "forka-rope-fray")
      |> open_menu()
      |> assert_has("#match-animations-switch[aria-checked='true']")
      |> click("#match-animations-switch")
      |> assert_has("#match-animations-switch[aria-checked='false']")
      |> assert_js(fray, "none")
      |> close_menu()

    p1_session =
      p1_session
      |> press_key("U")
      |> see_results()
      |> assert_has("#results-confetti")
      |> assert_js(style_of("#results-confetti > i", "animationName"), "forka-confetti-fall")
      |> assert_js(style_of("#results-confetti > i", "animationIterationCount"), "1")
      |> assert_js(style_of("#results-podium .forka-rise", "animationName"), "forka-rise")
      |> assert_js("() => document.documentElement.scrollWidth", 375)

    # The server sent player 2 the same confetti: only this browser's choice hides it.
    p2_session =
      p2_session
      |> see_results()
      |> assert_js(style_of("#results-confetti", "display"), "none")
      |> assert_js(style_of("#results-podium .forka-rise", "animationName"), "none")
      |> evaluate(
        """
        () => {
          window.__savedAnimations = localStorage.getItem("forka:animations");
          localStorage.removeItem("forka:animations");
          window.dispatchEvent(new StorageEvent("storage", {key: "forka:animations"}));
        }
        """,
        is_function: true
      )
      |> assert_js("() => document.documentElement.dataset.animations ?? null", nil)
      |> assert_js(style_of("#results-confetti > i", "animationName"), "none")
      |> evaluate(
        """
        () => {
          if (window.__savedAnimations === null) {
            localStorage.removeItem("forka:animations");
          } else {
            localStorage.setItem("forka:animations", window.__savedAnimations);
          }
          window.dispatchEvent(new StorageEvent("storage", {key: "forka:animations"}));
        }
        """,
        is_function: true
      )

    p1_session
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has(@connected)
    |> assert_has("#match-results-heading")
    |> assert_js("() => document.querySelectorAll('#results-confetti').length", 0)

    p2_session =
      p2_session
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has(@connected)
      |> assert_has("#results-rematch-button")
      |> assert_js("() => document.documentElement.dataset.animations", "off")
      |> click("#results-rematch-button")
      |> assert_has("#start-match-button")

    # The menu exists only while playing: the next Match shows the switch still off.
    fix_match_draw(player_order: [p2.id, p1.id], word_order: @words)

    p2_session
    |> click("#start-match-button")
    |> click("#draw-continue-button")
    |> open_menu()
    |> assert_has("#match-animations-switch[aria-checked='false']")
    |> click("#match-animations-switch")
    |> assert_has("#match-animations-switch[aria-checked='true']")
    |> assert_js("() => document.documentElement.dataset.animations ?? null", nil)
  end

  @record_buzzes """
  () => {
    window.buzzes = [];
    navigator.vibrate = (ms) => { window.buzzes.push(ms); return true; };
  }
  """

  @tag browser_context_opts: @phone
  test "AC-05: with Vibração on, only the player's own miss buzzes, once; the choice survives a reload",
       %{conn: conn} do
    %{game: game, p1: p1, p2_scope: p2_scope} = stage_match()
    path = ~p"/rooms/#{game.id}/match"

    session =
      conn
      |> open_match(p1, game)
      |> evaluate(@record_buzzes, is_function: true)
      # Off by default
      |> press_key("B")
      |> assert_has("#match-viewer-rope", text: "5 de 6")
      |> assert_js("() => window.buzzes", [])
      |> open_menu()
      |> assert_has("#match-vibration-switch[aria-checked='false']")
      |> click("#match-vibration-switch")
      |> assert_has("#match-vibration-switch[aria-checked='true']")
      |> assert_touch_targets()
      |> assert_no_side_scroll(screen: "match menu", widths: [320, 375])
      |> close_menu()

    # Player 2's miss passes the turn back without a buzz here
    :ok = Games.guess(p2_scope, game.id, "d")

    session =
      session
      |> assert_has("#match-keyboard[data-disabled='false']")
      |> assert_js("() => window.buzzes", [])
      |> press_key("F")
      |> assert_has("#match-viewer-rope", text: "4 de 6")
      |> assert_js("() => window.buzzes", [50])

    :ok = Games.guess(p2_scope, game.id, "g")

    session
    |> visit(path)
    |> assert_has(@connected)
    |> evaluate(@record_buzzes, is_function: true)
    |> press_key("H")
    |> assert_has("#match-viewer-rope", text: "3 de 6")
    |> assert_js("() => window.buzzes", [50])
    |> open_menu()
    |> assert_has("#match-vibration-switch[aria-checked='true']")
  end

  defp assert_touch_targets(session) do
    evaluate(
      session,
      """
      () => [...document.querySelectorAll('#match-preferences [role=switch]')].map((el) => {
        const box = el.getBoundingClientRect();
        return [box.width, box.height];
      })
      """,
      [is_function: true],
      fn boxes ->
        assert length(boxes) == 2
        assert Enum.all?(List.flatten(boxes), &(&1 >= 44)), "too small: #{inspect(boxes)}"
      end
    )
  end

  @tag browser_context_opts: @phone
  test "EDGE-04: a phone without vibration, as an iPhone, has no Vibração switch", %{conn: conn} do
    %{game: game, p1: p1} = stage_match()

    conn
    |> open_match(p1, game)
    |> evaluate("() => { Object.defineProperty(navigator, 'vibrate', {value: undefined}) }",
      is_function: true
    )
    |> open_menu()
    |> assert_has("#match-animations-switch")
    |> refute_has("#match-vibration-switch")
  end

  # Collects every movement that starts: after each DOM change and while a button is held down.
  # Colour changes are not movement.
  @record_motion """
  () => {
    window.moved = [];
    const moves = /^(translate|transform|scale|rotate|top|right|bottom|left|width|height)$/;
    const record = () => document.getAnimations().forEach((a) => {
      if (a.animationName || moves.test(a.transitionProperty)) {
        window.moved.push(a.animationName || a.transitionProperty);
      }
    });
    document.addEventListener("mousedown", record, true);
    new MutationObserver(record).observe(document.documentElement, {
      subtree: true, childList: true, attributes: true
    });
  }
  """

  # The delays asked for while a page load starts: the loading bar asks for 300 ms.
  @loading_bar_starts """
  () => {
    const delays = [];
    const timeout = window.setTimeout;
    window.setTimeout = (fn, ms, ...args) => { delays.push(ms); return timeout(fn, ms, ...args); };
    window.dispatchEvent(new CustomEvent("phx:page-loading-start", {detail: {}}));
    window.setTimeout = timeout;
    window.dispatchEvent(new CustomEvent("phx:page-loading-stop", {detail: {}}));
    return delays.includes(300);
  }
  """

  @show_offline_notice """
  () => {
    document.documentElement.classList.add("phx-client-error");
    document.querySelector("#client-error").removeAttribute("hidden");
  }
  """

  @tag browser_context_opts: @phone ++ [reduced_motion: "reduce"]
  test "AC-04: with reduce motion on the device nothing moves, though Animações is on", %{
    conn: conn
  } do
    %{game: game, p1: p1, p2_scope: p2_scope} = stage_last_letter()

    session =
      conn
      |> open_match(p1, game)
      |> assert_js(@loading_bar_starts, false)
      |> evaluate(@record_motion, is_function: true)
      |> evaluate(@show_offline_notice, is_function: true)
      |> assert_has("#client-error")
      |> evaluate("() => document.documentElement.classList.remove('phx-client-error')",
        is_function: true
      )
      |> open_menu()
      |> click("#match-animations-switch")
      |> assert_has("#match-animations-switch[aria-checked='false']")
      |> click("#match-animations-switch")
      |> assert_has("#match-animations-switch[aria-checked='true']")
      |> close_menu()
      |> press_key("X")
      |> assert_has("#match-viewer-rope", text: "5 de 6")

    :ok = Games.guess(p2_scope, game.id, "u")

    session
    |> see_results()
    |> assert_js(style_of("#results-confetti", "display"), "none")
    |> assert_js("() => [...new Set(window.moved)]", [])
  end
end
