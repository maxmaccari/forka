defmodule ForkaWeb.E2E.MatchSoundsTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  #
  # Test names stay short: with PW_TRACE each one names a trace file.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]
  import Forka.WorstCaseContent, only: [assert_pt_br: 1, stage_started_match: 1, word_11: 0]
  import ForkaWeb.E2E.NoSideScroll

  alias Forka.{Games, Scope}

  @connected "[data-phx-main].phx-connected"
  @words ~w(sol mar lua céu)
  @desktop [viewport: %{width: 1280, height: 800}]
  @phone [viewport: %{width: 375, height: 812}, is_mobile: true, has_touch: true]

  # Stands in for Web Audio: it starts locked and `resume` unlocks it, as a browser does.
  # `<html data-sounds="hit miss">` lists the sounds played, in order; `window.soundFiles`
  # lists the files asked for. The files themselves are really fetched.
  @fake_audio ~S"""
  () => {
    const root = document.documentElement;
    const realFetch = window.fetch;
    window.soundFiles = [];
    window.fetch = async (url, options) => {
      const sound = /\/sounds\/([a-z]+)/.exec(String(url))?.[1];
      if (!sound) return realFetch(url, options);
      window.soundFiles.push(sound);
      const response = await realFetch(url, options);
      const bytes = await response.arrayBuffer();
      bytes.sound = sound;
      return {ok: response.ok, status: response.status, arrayBuffer: async () => bytes};
    };
    window.audioCreated = 0;
    window.resumeCalls = 0;
    window.lastAudioContext = null;
    window.AudioContext = class {
      state = "suspended";
      destination = {};
      constructor() {
        window.audioCreated += 1;
        window.lastAudioContext = this;
      }
      async resume() {
        window.resumeCalls += 1;
        this.state = "running";
      }
      async decodeAudioData(bytes) { return {sound: bytes.sound}; }
      createBufferSource() {
        return {
          connect() {},
          start() {
            root.dataset.sounds = [root.dataset.sounds, this.buffer.sound].filter(Boolean).join(" ");
          }
        };
      }
    };
  }
  """

  # Player 1 (bruno) opens the word "sol"; player 2 (lia) owns the room.
  defp stage_match(moves \\ []) do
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

    scopes = %{p1: Scope.for_player(p1), p2: Scope.for_player(p2)}
    {:ok, :joined} = Games.join_room(scopes.p1, game.id)
    fix_match_draw(player_order: [p1.id, p2.id], word_order: @words)
    :ok = Games.start_game(scopes.p2, game.id)

    for {who, letters} <- moves,
        letter <- letters,
        do: :ok = Games.guess(scopes[who], game.id, letter)

    %{game: game, p1: p1, p2: p2, p2_scope: scopes.p2}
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

  defp fake_audio(session), do: evaluate(session, @fake_audio, is_function: true)

  defp turn_sounds_on(session) do
    session
    |> open_menu()
    |> assert_has("#match-sound-switch[aria-checked='false']")
    |> click("#match-sound-switch")
    |> assert_has("#match-sound-switch[aria-checked='true']")
    |> close_menu()
  end

  defp press_key(session, letter),
    do: click(session, ~s|#match-keyboard button[data-letter="#{letter}"]|)

  # Everything this page has played so far, in order.
  defp assert_heard(session, sounds), do: assert_has(session, "html[data-sounds='#{sounds}']")

  defp assert_js(session, script, expected) do
    evaluate(session, script, [is_function: true], fn value -> assert value == expected end)
  end

  @tag browser_context_opts: @phone
  test "JOURNEY: Sons on hears, off is silent", %{conn: conn} = context do
    %{game: game, p1: p1, p2: p2} = stage_match()

    p1_session = conn |> open_match(p1, game) |> fake_audio() |> turn_sounds_on()

    p2_session =
      context
      |> second_session(%{browser_context_opts: @desktop})
      |> open_match(p2, game)
      |> fake_audio()
      |> open_menu()
      |> assert_has("#match-sound-switch[aria-checked='false']")
      |> close_menu()

    p1_session =
      p1_session
      |> press_key("S")
      |> assert_heard("hit")
      |> press_key("B")
      |> assert_heard("hit miss")

    p2_session =
      p2_session
      |> assert_has("#match-keyboard[data-disabled='false']")
      |> assert_js("() => window.soundFiles", [])
      |> press_key("D")
      |> assert_has("#match-viewer-rope", text: "5 de 6")
      |> assert_js("() => window.soundFiles", [])

    # Player 2's miss is heard on player 1's screen only.
    assert_heard(p1_session, "hit miss miss")
    refute_has(p2_session, "html[data-sounds]")
  end

  @tag browser_context_opts: @phone
  test "EDGE-02: a snap plays alone", %{conn: conn} do
    # Five misses each: player 1 has one try left and the turn.
    misses = Enum.zip(Stream.cycle([:p1, :p2]), Enum.map(~w(b c d e f g h i j k), &[&1]))
    %{game: game, p1: p1, p2_scope: p2_scope} = stage_match(misses)

    session =
      conn
      |> open_match(p1, game)
      |> fake_audio()
      |> turn_sounds_on()
      |> press_key("P")
      |> assert_has("#match-eliminated-stage")
      |> assert_heard("snap")

    # The next move shows that nothing else came between.
    :ok = Games.guess(p2_scope, game.id, "s")
    assert_heard(session, "snap hit")
  end

  @tag browser_context_opts: @phone ++ [reduced_motion: "reduce"]
  test "AC-02: the win plays with motion off", %{conn: conn} do
    # Player 1 has the turn on "céu", with only "U" to find.
    %{game: game, p1: p1} =
      stage_match(
        p1: ~w(s o l),
        p2: ~w(z),
        p1: ~w(m a r l u a),
        p2: ~w(z),
        p1: ~w(c e)
      )

    conn
    |> open_match(p1, game)
    |> fake_audio()
    |> turn_sounds_on()
    |> open_menu()
    |> click("#match-animations-switch")
    |> assert_has("#match-animations-switch[aria-checked='false']")
    |> close_menu()
    |> press_key("U")
    |> assert_has("#match-word-complete-stage")
    |> assert_heard("hit")
    |> click("#word-complete-continue-button")
    |> assert_has("#match-results-heading")
    |> assert_heard("hit win")
  end

  @tag browser_context_opts: @phone
  test "AC-04: Sons survives a reload", %{conn: conn} do
    %{game: game, p1: p1} = stage_match()

    conn
    |> open_match(p1, game)
    |> fake_audio()
    |> turn_sounds_on()
    |> press_key("S")
    |> assert_heard("hit")
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has(@connected)
    |> fake_audio()
    |> open_menu()
    |> assert_has("#match-sound-switch[aria-checked='true']")
    |> close_menu()
    # The hit made before the reload is not played again.
    |> assert_js("() => window.soundFiles", [])
    |> press_key("O")
    |> assert_heard("hit")
    # Turned off again, the next move is silent.
    |> open_menu()
    |> click("#match-sound-switch")
    |> assert_has("#match-sound-switch[aria-checked='false']")
    |> close_menu()
    |> press_key("B")
    |> assert_has("#match-viewer-rope", text: "5 de 6")
    |> assert_js("() => window.soundFiles", ["hit"])
    |> assert_js("() => localStorage.getItem('forka:sound')", nil)
  end

  @tag browser_context_opts: @phone
  test "EDGE-01: a reconnection is silent", %{conn: conn} do
    %{game: game, p1: p1, p2_scope: p2_scope} = stage_match()

    session =
      conn
      |> open_match(p1, game)
      |> fake_audio()
      |> turn_sounds_on()
      |> press_key("S")
      |> press_key("B")
      |> assert_heard("hit miss")
      |> evaluate("() => new Promise((done) => window.liveSocket.disconnect(done))",
        is_function: true
      )

    # Player 2 misses while player 1 is away.
    :ok = Games.guess(p2_scope, game.id, "d")

    session
    |> evaluate("() => { window.liveSocket.connect() }", is_function: true)
    |> assert_has(@connected)
    |> assert_has(~s|#match-keyboard[data-disabled='false'] button[data-letter="D"][disabled]|)
    |> press_key("O")
    |> assert_heard("hit miss hit")
  end

  # Four ways a browser fails to play. Uncaught errors land in `window.failures`; `data-decoded`
  # says the file arrived, so the check that follows is not too early.
  @record_failures """
  () => {
    window.failures = [];
    window.addEventListener("error", (e) => window.failures.push(String(e.message)));
    window.addEventListener("unhandledrejection", (e) => window.failures.push(String(e.reason)));
  }
  """

  @no_audio "() => { window.AudioContext = undefined; }"

  @refused_audio """
  () => { window.AudioContext = class { constructor() { throw new Error("refused"); } }; }
  """

  @locked_audio """
  () => {
    window.AudioContext = class {
      state = "suspended";
      resume() { return Promise.reject(new Error("locked")); }
      async decodeAudioData() { document.documentElement.dataset.decoded = "yes"; return {}; }
      createBufferSource() { window.failures.push("played while locked"); return {}; }
    };
  }
  """

  @broken_audio """
  () => {
    window.AudioContext = class {
      state = "running";
      decodeAudioData() {
        document.documentElement.dataset.decoded = "yes";
        return Promise.reject(new Error("broken"));
      }
    };
  }
  """

  for {name, script, settled} <- [
        {"no", @no_audio, "html"},
        {"refused", @refused_audio, "html"},
        {"locked", @locked_audio, "html[data-decoded]"},
        {"broken", @broken_audio, "html[data-decoded]"}
      ] do
    @tag browser_context_opts: @phone
    test "AC-05: #{name} audio, Match goes on", %{conn: conn} do
      %{game: game, p1: p1, p2_scope: p2_scope} = stage_match()

      session =
        conn
        |> open_match(p1, game)
        |> evaluate(@record_failures, is_function: true)
        |> evaluate(unquote(script), is_function: true)
        |> turn_sounds_on()
        |> press_key("B")
        |> assert_has("#match-viewer-rope", text: "5 de 6")
        |> assert_has(unquote(settled))

      :ok = Games.guess(p2_scope, game.id, "d")

      session
      |> assert_has("#match-keyboard[data-disabled='false']")
      |> press_key("F")
      |> assert_has("#match-viewer-rope", text: "4 de 6")
      |> refute_has("#flash-error")
      |> assert_js("() => window.failures", [])
    end
  end

  @menu_box """
  async () => {
    const finite = document.getAnimations().filter((a) =>
      a.effect && a.effect.getComputedTiming().iterations !== Infinity);
    await Promise.all(finite.map((a) => a.finished.catch(() => {})));
    const panel = document.querySelector("#match-menu-sheet-container");
    const content = document.querySelector("#match-menu-sheet-content");
    return {
      width: window.innerWidth,
      panel: [panel.scrollWidth, panel.clientWidth],
      content: [content.scrollWidth, content.clientWidth],
      switches: [...content.querySelectorAll("[role=switch]")].map((el) => {
        const box = el.getBoundingClientRect();
        return {id: el.id, width: box.width, height: box.height, right: box.right};
      })
    };
  }
  """

  for width <- [320, 375] do
    # Names at the 20-character limit, in the widest letter; the room and category names too.
    @tag browser_context_opts: [
           viewport: %{width: width, height: 640},
           is_mobile: true,
           has_touch: true
         ]
    test "menu fits #{width}px", %{conn: conn} do
      %{game: game, owner: owner} = stage_started_match(word_11())
      assert String.length(owner.username) == 20

      conn
      |> open_match(owner, game)
      |> assert_pt_br()
      |> open_menu()
      |> assert_has("#match-sound-switch-label", text: "Sons")
      |> assert_no_side_scroll(screen: "match menu", widths: [unquote(width)])
      |> evaluate(@menu_box, [is_function: true], fn box ->
        assert box["width"] == unquote(width)
        assert [scroll, client] = box["panel"]
        assert scroll <= client, "the sheet's panel overflows: #{inspect(box)}"
        assert [scroll, client] = box["content"]
        assert scroll <= client, "the sheet's content overflows: #{inspect(box)}"

        # A phone that can vibrate shows all three.
        assert Enum.map(box["switches"], & &1["id"]) ==
                 ["match-sound-switch", "match-vibration-switch", "match-animations-switch"]

        for switch <- box["switches"] do
          assert switch["width"] >= 44 and switch["height"] >= 44
          assert switch["right"] <= unquote(width)
        end
      end)
    end
  end

  @tag browser_context_opts: @phone
  test "F-01: listeners live only while the Match hook is mounted", %{conn: conn} do
    %{game: game, p1: p1} = stage_match()

    # Outside the Match screen, even with Sons already saved as on before load, no listener runs.
    session =
      conn
      |> log_in(p1)
      |> visit(~p"/")
      |> assert_has(@connected)
      |> evaluate(~s|() => localStorage.setItem("forka:sound", "on")|, is_function: true)
      |> visit(~p"/")
      |> assert_has(@connected)
      |> assert_js("() => Boolean(document.querySelector('#match-sounds'))", false)
      |> fake_audio()
      |> evaluate(
        """
        () => {
          document.body.click();
          window.dispatchEvent(new KeyboardEvent("keydown", {key: "a"}));
          window.dispatchEvent(new CustomEvent("phx:match-sound", {detail: {url: "/sounds/hit.mp3"}}));
        }
        """,
        is_function: true
      )
      |> assert_js("() => [window.audioCreated, window.resumeCalls, window.soundFiles]", [
        0,
        0,
        []
      ])
      |> refute_has("html[data-sounds]")

    # On the Match screen, the hook mounts, unlocks on the tap, and plays.
    session
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has(@connected)
    |> assert_js("() => Boolean(document.querySelector('#match-sounds'))", true)
    |> fake_audio()
    |> open_menu()
    |> assert_has("#match-sound-switch[aria-checked='true']")
    |> close_menu()
    |> press_key("S")
    |> assert_heard("hit")
    # Tear down the Match view on the same document (no reload) so destroyed() must clean up.
    |> evaluate(
      """
      () => {
        window.liveSocket.destroyViewByEl(document.querySelector("[data-phx-main]"));
        window.lastAudioContext.state = "suspended";
        window.resumeCalls = 0;
        window.soundFiles = [];
        delete document.documentElement.dataset.sounds;
      }
      """,
      is_function: true
    )
    |> evaluate("() => document.body.click()", is_function: true)
    |> assert_js("() => window.resumeCalls", 0)
    |> evaluate(~s|() => window.dispatchEvent(new KeyboardEvent("keydown", {key: "a"}))|,
      is_function: true
    )
    |> assert_js("() => window.resumeCalls", 0)
    |> evaluate(
      ~s|() => window.dispatchEvent(new CustomEvent("phx:match-sound", {detail: {url: "/sounds/hit.mp3"}}))|,
      is_function: true
    )
    |> assert_js("() => window.soundFiles", [])
    |> refute_has("html[data-sounds]")
  end

  # iOS as WebKit describes it: Web Audio is mute in Silent Mode unless the page's audio session
  # is "playback", and a context can say "running" while its audio unit is stopped. `resume` alone
  # does not restart the unit; `suspend` then `resume` does (WebKit bug 276687).
  @fake_iphone ~S"""
  () => {
    const Fake = window.AudioContext;
    const session = {type: "auto"};
    Object.defineProperty(navigator, "audioSession", {value: session, configurable: true});
    window.unitStopped = false;
    window.suspendCalls = 0;
    window.AudioContext = class extends Fake {
      async suspend() {
        window.suspendCalls += 1;
        this.state = "suspended";
        window.unitStopped = false;
      }
      createBufferSource() {
        const source = super.createBufferSource();
        const start = source.start;
        source.start = function () {
          if (session.type === "playback" && !window.unitStopped) start.call(this);
        };
        return source;
      }
    };
  }
  """

  defp fake_iphone(session),
    do: session |> fake_audio() |> evaluate(@fake_iphone, is_function: true)

  @tag browser_context_opts: @phone
  test "MAX-109: plays in Silent Mode", %{conn: conn} do
    %{game: game, p1: p1} = stage_match()

    conn
    |> open_match(p1, game)
    |> fake_iphone()
    |> open_menu()
    |> close_menu()
    |> assert_js("() => navigator.audioSession.type", "auto")
    |> turn_sounds_on()
    |> press_key("S")
    |> assert_has(~s|#match-keyboard button[data-letter="S"][disabled]|)
    |> assert_heard("hit")
    |> open_menu()
    |> click("#match-sound-switch")
    |> assert_has("#match-sound-switch[aria-checked='false']")
    |> assert_js("() => navigator.audioSession.type", "auto")
    |> assert_js("() => window.lastAudioContext.state", "suspended")
    |> close_menu()
    |> press_key("B")
    |> assert_has("#match-viewer-rope", text: "5 de 6")
    |> assert_js("() => window.soundFiles", ["hit"])
    |> assert_heard("hit")
  end

  @tag browser_context_opts: @phone
  test "MAX-109: plays after coming back", %{conn: conn} do
    %{game: game, p1: p1} = stage_match()

    conn
    |> open_match(p1, game)
    |> fake_iphone()
    |> evaluate("() => { navigator.audioSession.type = 'playback' }", is_function: true)
    |> turn_sounds_on()
    |> press_key("S")
    |> assert_heard("hit")
    |> evaluate(
      """
      () => {
        window.unitStopped = true;
        document.dispatchEvent(new Event("visibilitychange"));
      }
      """,
      is_function: true
    )
    |> press_key("B")
    |> assert_has("#match-viewer-rope", text: "5 de 6")
    |> assert_heard("hit miss")
  end

  @tag browser_context_opts: @phone
  test "MAX-109: leaving releases audio", %{conn: conn} do
    %{game: game, p1: p1} = stage_match()

    conn
    |> open_match(p1, game)
    |> fake_iphone()
    |> turn_sounds_on()
    |> press_key("S")
    |> assert_heard("hit")
    |> assert_js("() => navigator.audioSession.type", "playback")
    |> assert_js("() => window.lastAudioContext.state", "running")
    |> evaluate(
      """
      () => {
        window.liveSocket.destroyViewByEl(document.querySelector("[data-phx-main]"));
      }
      """,
      is_function: true
    )
    |> assert_js("() => navigator.audioSession.type", "auto")
    |> assert_js("() => window.lastAudioContext.state", "suspended")
    |> evaluate(
      """
      () => {
        window.resumeCalls = 0;
        window.suspendCalls = 0;
        window.soundFiles = [];
        delete document.documentElement.dataset.sounds;
        document.body.click();
        window.dispatchEvent(new KeyboardEvent("keydown", {key: "a"}));
        document.dispatchEvent(new Event("visibilitychange"));
        window.dispatchEvent(new CustomEvent("phx:match-sound", {detail: {url: "/sounds/hit.mp3"}}));
      }
      """,
      is_function: true
    )
    |> assert_js("() => [window.resumeCalls, window.suspendCalls, window.soundFiles]", [
      0,
      0,
      []
    ])
    |> refute_has("html[data-sounds]")
  end
end
