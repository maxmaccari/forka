defmodule ForkaWeb.E2E.MatchJourneyTest do
  # Runs in Chromium (`mix test.e2e`). Plays one whole Phase 1 Match three ways:
  # 2 players on desktop, 6 players on desktop, 2 players on a phone. Uses
  # `async: false` (shared sandbox) because the room runs under
  # `Forka.GamesSupervisor` and the test fixes `:match_draw`.
  #
  # Every move is compared in every browser before the next one: a `:check` against
  # a written board, a right or wrong guess against the guesser's browser.
  # Each script was replayed against `Forka.Games.Core` to produce its boards.
  # A board is {progress, spoken word, player on turn, [player: {score, rope}]},
  # in seat order; rope is tries left, :out (sits out this word) or :gave_up.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]

  @owner "lia"
  @six_rotation ["caio", "duda", "enzo", "fabi", "lia", "bruno"]

  # What every player sees: word progress, the spoken word, the used keys, whose
  # turn it is, and each card's score and rope (tries, "out" or "gave_up").
  @board_js """
  (() => {
    const text = (el) => (el ? el.textContent.replace(/\\s+/g, " ").trim() : null);
    const cards = [
      ...document.querySelectorAll("#match-players-order > li[id^='match-player-']")
    ];
    const current = cards.find((card) => card.getAttribute("aria-current") === "true");
    return {
      progress: text(document.querySelector("#match-word-progress")),
      word: text(document.querySelector("#match-word-tiles p.sr-only")),
      turn: current ? current.id.replace("match-player-", "") : null,
      keys: [...document.querySelectorAll("#match-keyboard button[aria-label*=',']")].map(
        (key) => key.getAttribute("aria-label")
      ),
      players: cards.map((card) => {
        const id = card.id.replace("match-player-", "");
        const scoreText = text(card.querySelector("[id^='match-player-score-']"));
        const score = Number(scoreText.match(/(\\d+) pts/)[1]);
        const rope = card.querySelector("[data-tries]");
        const away = text(card).includes("Fora desta palavra") ? "out" : "gave_up";
        return [id, score, rope ? Number(rope.dataset.tries) : away];
      })
    };
  })()
  """

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "two players play a match to the end on desktop", %{conn: conn} = context do
    play_journey(conn, context, %{
      room: "Noite de dois",
      create_button: "#create-room-desktop",
      names: ["lia", "bruno"],
      order: ["bruno", "lia"],
      words: ["bolo", "suco", "pão", "mel"],
      joins: [{"bruno", :invite}],
      script: two_player_script(:completed),
      ending: :completed,
      standings: [{"lia", 1, 250}, {"bruno", 2, 30}]
    })
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "six players play a match to the end on desktop", %{conn: conn} = context do
    play_journey(conn, context, %{
      room: "Noite de seis",
      create_button: "#create-room-desktop",
      names: ["lia", "bruno", "caio", "duda", "enzo", "fabi"],
      order: ["bruno", "caio", "duda", "enzo", "fabi", "lia"],
      words: ~w(ovo asa papa bebê oco vovô tutu xixi nenê ala arara babá),
      joins: [
        {"bruno", :directory},
        {"caio", :directory},
        {"duda", :invite},
        {"enzo", :invite},
        {"fabi", :invite}
      ],
      script: six_player_script(),
      ending: :completed,
      standings: [
        {"bruno", 1, 220},
        {"lia", 2, 180},
        {"enzo", 3, 160},
        {"duda", 4, 140},
        {"fabi", 5, 120},
        {"caio", 6, 80}
      ]
    })
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "two players play a match to an unsolved end on a phone", %{conn: conn} = context do
    play_journey(conn, context, %{
      room: "Noite no celular",
      create_button: "#create-room-mobile",
      names: ["lia", "bruno"],
      order: ["bruno", "lia"],
      words: ["bolo", "suco", "pão", "mel"],
      joins: [{"bruno", :invite}],
      script: two_player_script(:unsolved),
      ending: :unsolved,
      standings: [{"lia", 1, 190}, {"bruno", 2, 30}]
    })
  end

  # Scripts

  # Word 1 bolo: bruno runs out and reloads; lia closes it. Word 2 suco: bruno is
  # back, scores S, then gives up. Words 3 pão and 4 mel: lia alone.
  defp two_player_script(last_word) do
    [
      {:check, {:word, 1},
       {"Palavra 1 de 4", "oculta, oculta, oculta, oculta", "bruno", [bruno: {0, 6}, lia: {0, 6}]}},
      {:guess, "bruno", "O", :right},
      {:check, {:right, "O"},
       {"Palavra 1 de 4", "oculta, O, oculta, O", "bruno", [bruno: {20, 6}, lia: {0, 6}]}},
      {:guess, "bruno", "Z", :wrong},
      {:check, {:wrong, "Z"},
       {"Palavra 1 de 4", "oculta, O, oculta, O", "lia", [bruno: {20, 5}, lia: {0, 6}]}}
    ] ++
      misses(["lia", "bruno"], "HKFYVJQWT") ++
      [
        {:guess, "bruno", "X", :out},
        {:check, {:out, "bruno"},
         {"Palavra 1 de 4", "oculta, O, oculta, O", "lia", [bruno: {20, :out}, lia: {0, 1}]}},
        {:reload, "bruno", "lia"},
        {:guess, "lia", "B", :right},
        {:guess, "lia", "L", :complete},
        {:check, {:word, 2},
         {"Palavra 2 de 4", "oculta, oculta, oculta, oculta", "lia",
          [bruno: {20, 6}, lia: {60, 6}]}},
        {:next_word, "lia"},
        {:guess, "lia", "Z", :wrong},
        {:guess, "bruno", "S", :right},
        {:check, {:right, "S"},
         {"Palavra 2 de 4", "S, oculta, oculta, oculta", "bruno", [bruno: {30, 6}, lia: {60, 5}]}},
        {:give_up, "bruno"},
        {:check, {:gave_up, "bruno"},
         {"Palavra 2 de 4", "S, oculta, oculta, oculta", "lia",
          [bruno: {30, :gave_up}, lia: {60, 5}]}},
        {:guess, "lia", "U", :right},
        {:guess, "lia", "C", :right},
        {:guess, "lia", "O", :complete},
        {:check, {:word, 3},
         {"Palavra 3 de 4", "oculta, oculta, oculta", "lia",
          [bruno: {30, :gave_up}, lia: {130, 6}]}},
        {:next_word, "lia"},
        {:guess, "lia", "P", :right},
        {:guess, "lia", "A", :right},
        {:guess, "lia", "O", :complete},
        {:check, {:word, 4},
         {"Palavra 4 de 4", "oculta, oculta, oculta", "lia",
          [bruno: {30, :gave_up}, lia: {190, 6}]}},
        {:next_word, "lia"}
      ] ++ last_word(last_word)
  end

  defp last_word(:completed) do
    [
      {:guess, "lia", "M", :right},
      {:guess, "lia", "E", :right},
      {:guess, "lia", "L", :final_complete}
    ]
  end

  defp last_word(:unsolved),
    do: misses(["lia"], "ZKYJW") ++ [{:guess, "lia", "X", :final_unsolved}]

  # Word 1: two rounds of misses. Word 2: caio runs out and reloads, comes back in
  # word 3, and scores X in word 8 while duda gives up. Each opener closes a word.
  defp six_player_script do
    [
      {:check, {:word, 1},
       {"Palavra 1 de 12", "oculta, oculta, oculta", "bruno",
        [bruno: {0, 6}, caio: {0, 6}, duda: {0, 6}, enzo: {0, 6}, fabi: {0, 6}, lia: {0, 6}]}},
      {:guess, "bruno", "O", :right},
      {:check, {:right, "O"},
       {"Palavra 1 de 12", "O, oculta, O", "bruno",
        [bruno: {20, 6}, caio: {0, 6}, duda: {0, 6}, enzo: {0, 6}, fabi: {0, 6}, lia: {0, 6}]}},
      {:guess, "bruno", "Z", :wrong},
      {:check, {:wrong, "Z"},
       {"Palavra 1 de 12", "O, oculta, O", "caio",
        [bruno: {20, 5}, caio: {0, 6}, duda: {0, 6}, enzo: {0, 6}, fabi: {0, 6}, lia: {0, 6}]}}
    ] ++
      misses(@six_rotation, "XKWYJHFQTMN") ++
      [
        {:guess, "bruno", "V", :complete},
        {:check, {:word, 2},
         {"Palavra 2 de 12", "oculta, oculta, oculta", "caio",
          [bruno: {60, 6}, caio: {0, 4}, duda: {0, 4}, enzo: {0, 4}, fabi: {0, 4}, lia: {0, 4}]}},
        {:next_word, "caio"}
      ] ++
      misses(@six_rotation, "ZXKWYJHFQTMNBCDEGL") ++
      [
        {:guess, "caio", "P", :out},
        {:check, {:out, "caio"},
         {"Palavra 2 de 12", "oculta, oculta, oculta", "duda",
          [bruno: {60, 3}, caio: {0, :out}, duda: {0, 1}, enzo: {0, 1}, fabi: {0, 1}, lia: {0, 1}]}},
        {:reload, "caio", "duda"},
        {:guess, "duda", "A", :right},
        {:guess, "duda", "S", :complete},
        {:check, {:word, 3},
         {"Palavra 3 de 12", "oculta, oculta, oculta, oculta", "duda",
          [bruno: {60, 3}, caio: {0, 6}, duda: {60, 6}, enzo: {0, 1}, fabi: {0, 1}, lia: {0, 1}]}},
        {:next_word, "duda"},
        {:guess, "duda", "P", :right},
        {:guess, "duda", "A", :complete},
        {:check, {:word, 4},
         {"Palavra 4 de 12", "oculta, oculta, oculta, oculta", "enzo",
          [bruno: {60, 3}, caio: {0, 6}, duda: {140, 6}, enzo: {0, 1}, fabi: {0, 1}, lia: {0, 1}]}},
        {:next_word, "enzo"},
        {:guess, "enzo", "B", :right},
        {:guess, "enzo", "E", :complete},
        {:check, {:word, 5},
         {"Palavra 5 de 12", "oculta, oculta, oculta", "fabi",
          [bruno: {60, 3}, caio: {0, 6}, duda: {140, 6}, enzo: {80, 6}, fabi: {0, 1}, lia: {0, 1}]}},
        {:next_word, "fabi"},
        {:guess, "fabi", "O", :right},
        {:guess, "fabi", "C", :complete},
        {:check, {:word, 6},
         {"Palavra 6 de 12", "oculta, oculta, oculta, oculta", "lia",
          [
            bruno: {60, 3},
            caio: {0, 6},
            duda: {140, 6},
            enzo: {80, 6},
            fabi: {60, 6},
            lia: {0, 1}
          ]}},
        {:next_word, "lia"},
        {:guess, "lia", "V", :right},
        {:guess, "lia", "O", :complete},
        {:check, {:word, 7},
         {"Palavra 7 de 12", "oculta, oculta, oculta, oculta", "bruno",
          [
            bruno: {60, 3},
            caio: {0, 6},
            duda: {140, 6},
            enzo: {80, 6},
            fabi: {60, 6},
            lia: {80, 6}
          ]}},
        {:next_word, "bruno"},
        {:guess, "bruno", "T", :right},
        {:guess, "bruno", "U", :complete},
        {:check, {:word, 8},
         {"Palavra 8 de 12", "oculta, oculta, oculta, oculta", "caio",
          [
            bruno: {140, 6},
            caio: {0, 6},
            duda: {140, 6},
            enzo: {80, 6},
            fabi: {60, 6},
            lia: {80, 6}
          ]}},
        {:next_word, "caio"},
        {:guess, "caio", "X", :right},
        {:check, {:right, "X"},
         {"Palavra 8 de 12", "X, oculta, X, oculta", "caio",
          [
            bruno: {140, 6},
            caio: {20, 6},
            duda: {140, 6},
            enzo: {80, 6},
            fabi: {60, 6},
            lia: {80, 6}
          ]}},
        {:give_up, "duda"},
        {:check, {:gave_up, "duda"},
         {"Palavra 8 de 12", "X, oculta, X, oculta", "caio",
          [
            bruno: {140, 6},
            caio: {20, 6},
            duda: {140, :gave_up},
            enzo: {80, 6},
            fabi: {60, 6},
            lia: {80, 6}
          ]}},
        {:guess, "caio", "I", :complete},
        {:check, {:word, 9},
         {"Palavra 9 de 12", "oculta, oculta, oculta, oculta", "enzo",
          [
            bruno: {140, 6},
            caio: {80, 6},
            duda: {140, :gave_up},
            enzo: {80, 6},
            fabi: {60, 6},
            lia: {80, 6}
          ]}},
        {:next_word, "enzo"},
        {:guess, "enzo", "N", :right},
        {:guess, "enzo", "E", :complete},
        {:check, {:word, 10},
         {"Palavra 10 de 12", "oculta, oculta, oculta", "fabi",
          [
            bruno: {140, 6},
            caio: {80, 6},
            duda: {140, :gave_up},
            enzo: {160, 6},
            fabi: {60, 6},
            lia: {80, 6}
          ]}},
        {:next_word, "fabi"},
        {:guess, "fabi", "A", :right},
        {:guess, "fabi", "L", :complete},
        {:check, {:word, 11},
         {"Palavra 11 de 12", "oculta, oculta, oculta, oculta, oculta", "lia",
          [
            bruno: {140, 6},
            caio: {80, 6},
            duda: {140, :gave_up},
            enzo: {160, 6},
            fabi: {120, 6},
            lia: {80, 6}
          ]}},
        {:next_word, "lia"},
        {:guess, "lia", "A", :right},
        {:guess, "lia", "R", :complete},
        {:check, {:word, 12},
         {"Palavra 12 de 12", "oculta, oculta, oculta, oculta", "bruno",
          [
            bruno: {140, 6},
            caio: {80, 6},
            duda: {140, :gave_up},
            enzo: {160, 6},
            fabi: {120, 6},
            lia: {180, 6}
          ]}},
        {:next_word, "bruno"},
        {:guess, "bruno", "B", :right},
        {:guess, "bruno", "A", :final_complete}
      ]
  end

  # Misses in turn order: the i-th letter goes to the i-th player of `order`, cycling.
  defp misses(order, letters) do
    letters
    |> String.graphemes()
    |> Enum.with_index()
    |> Enum.map(fn {letter, i} ->
      {:guess, Enum.at(order, rem(i, length(order))), letter, :wrong}
    end)
  end

  # Journey

  defp play_journey(conn, context, run) do
    players = Map.new(run.names, &{&1, insert(:player, username: &1)})
    ids = Map.new(players, fn {name, player} -> {name, player.id} end)
    category = insert(:category, name: "Festa", language: "pt")
    for text <- run.words, do: insert(:word, text: text, category: category)
    fix_match_draw(player_order: Enum.map(run.order, &ids[&1]), word_order: run.words)

    sessions = sign_in_all(conn, context, players)
    {sessions, room_id} = create_room(sessions, run)
    sessions = join_all(sessions, run, room_id, ids)
    sessions = start_match(sessions, run, room_id)

    state = %{sessions: sessions, ids: ids, total: length(run.words), last_check: nil}
    state = Enum.reduce(run.script, state, &step/2)

    state.sessions
    |> show_results(run, ids)
    |> rematch(run, room_id)
  end

  defp sign_in_all(conn, context, players) do
    Map.new(players, fn {name, player} ->
      session = if name == @owner, do: conn, else: second_session(context)

      {name,
       session
       |> log_in(player)
       |> assert_has("#rooms-live-status", text: "Ao vivo · nenhuma sala")}
    end)
  end

  defp create_room(sessions, run) do
    max = Integer.to_string(length(run.names))

    owner =
      sessions[@owner]
      |> click(run.create_button)
      |> assert_path(~p"/rooms/new")
      |> assert_has("[data-phx-main].phx-connected")
      |> click(~s|#room-max-players [role="radio"]|, max, exact: true)
      |> assert_has(~s|#room-max-players [role="radio"][aria-checked="true"]|, text: max)
      |> fill_in("Nome da sala", with: run.room)
      |> click_button("Criar sala")
      |> assert_has("h1", text: run.room)
      |> assert_has("[data-phx-main].phx-connected")
      |> evaluate("window.location.pathname", &send(self(), {:lobby_path, &1}))

    assert_receive {:lobby_path, "/rooms/" <> room_id}

    owner =
      owner
      |> assert_has("#room-invite-url", value: url(~p"/rooms/#{room_id}/join"))
      |> assert_has("#room-lobby-occupancy", text: "1/#{max} jogadores")

    {Map.put(sessions, @owner, owner), room_id}
  end

  defp join_all(sessions, run, room_id, ids) do
    max = length(run.names)

    run.joins
    |> Enum.with_index(2)
    |> Enum.reduce(sessions, fn {{name, via}, seated}, acc ->
      guest =
        acc[name]
        |> assert_has("#rooms-live-status", text: "Ao vivo · 1 sala")
        |> assert_has("#rooms-list", text: run.room)
        |> join_room(via, run.room, room_id)
        |> assert_path(~p"/rooms/#{room_id}")
        |> assert_has("[data-phx-main].phx-connected")
        |> assert_has("#room-lobby-player-#{ids[name]}", text: name)
        |> assert_has("#room-waiting-status", text: "Esperando lia começar")

      owner = assert_has(acc[@owner], "#room-lobby-occupancy", text: "#{seated}/#{max} jogadores")
      acc |> Map.put(name, guest) |> Map.put(@owner, owner)
    end)
    |> assert_every("#room-lobby-occupancy", text: "#{max}/#{max} jogadores")
  end

  defp join_room(session, :directory, room, _room_id),
    do: click(session, ~s|#rooms-list button[aria-label="Entrar na sala #{room}"]|)

  defp join_room(session, :invite, _room, room_id) do
    session
    |> visit(~p"/rooms/#{room_id}/join")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#invite-join-button", text: "Entrar na sala")
    |> click_button("#invite-join-button", "Entrar na sala")
  end

  defp start_match(sessions, run, room_id) do
    first = hd(run.order)
    total = length(run.words)

    sessions
    |> Map.update!(@owner, &click_button(&1, "#start-match-button", "Começar partida"))
    |> Map.new(fn {name, session} ->
      {name,
       session
       |> assert_path(~p"/rooms/#{room_id}/match")
       |> assert_has("[data-phx-main].phx-connected")
       |> assert_has("#match-draw-stage")
       |> assert_has("#match-draw-slot-1", text: first)
       |> click_button("#draw-continue-button", "Bora jogar!")
       |> refute_has("#match-draw-stage")
       |> assert_has("#match-word-progress", text: "Palavra 1 de #{total}")}
    end)
  end

  # Script steps

  defp step({:guess, name, letter, outcome}, state) do
    state
    |> act(name, fn session ->
      session
      |> assert_has("h1#match-turn-heading", text: "Sua vez, #{name}!")
      |> refute_has("#match-word-complete-stage")
      |> assert_has(~s|section#match-keyboard[data-disabled="false"]|)
      |> click(~s|#match-keyboard button[data-letter="#{letter}"]|)
      |> assert_outcome(letter, outcome)
    end)
    |> share_guess(name, letter, outcome)
  end

  defp step({:next_word, name}, state) do
    act(state, name, fn session ->
      session
      |> assert_has("#match-word-complete-stage")
      |> click_button("#word-complete-continue-button", "Próxima palavra")
      |> refute_has("#match-word-complete-stage")
    end)
  end

  defp step({:check, signal, board}, state) do
    check = {signal_selector(signal, state), expected_board(board, state.ids)}
    %{assert_every_board(state, check) | last_check: check}
  end

  defp step({:reload, name, watching}, state) do
    act(state, name, fn session ->
      session
      |> evaluate("window.forkaReloadProbe = true")
      |> reload_page()
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-word-progress")
      |> evaluate(
        "window.forkaReloadProbe === undefined",
        &assert(&1 == true, "expected a real page reload")
      )
      |> refute_has("#match-draw-stage")
      |> refute_has("#match-eliminated-stage")
      |> assert_has("h1#match-turn-heading", text: "Você está assistindo · vez de #{watching}")
      |> assert_has("#match-viewer-rope", text: "rompida")
      |> assert_has(~s|section#match-keyboard[data-disabled="true"]|)
      |> assert_board(state.last_check)
    end)
  end

  defp step({:give_up, name}, state) do
    act(state, name, fn session ->
      session
      |> refute_has("#match-word-complete-stage")
      |> click("#match-menu-button")
      |> assert_has("#match-menu-sheet-container")
      |> click_button("#match-menu-give-up-button", "Desistir da partida")
      |> refute_has("#match-menu-sheet-container")
      |> assert_has("#match-give-up-sheet")
      |> click_button("#give-up-confirm-button", "Desistir")
      |> refute_has("#match-give-up-sheet")
      |> assert_has("#match-give-up-notice",
        text: "Você desistiu. Seus pontos ficaram travados."
      )
    end)
  end

  defp act(state, name, fun), do: %{state | sessions: Map.update!(state.sessions, name, fun)}

  defp assert_outcome(session, letter, :right), do: assert_has(session, key(letter, "certa"))
  defp assert_outcome(session, letter, :wrong), do: assert_has(session, key(letter, "errada"))
  defp assert_outcome(session, _letter, :out), do: assert_has(session, "#match-eliminated-stage")

  defp assert_outcome(session, _letter, :complete),
    do: assert_has(session, "#match-word-complete-stage")

  defp assert_outcome(session, _letter, :final_complete) do
    session
    |> assert_has("#match-word-complete-stage")
    |> assert_has("#word-complete-continue-button", text: "Ver placar final")
  end

  defp assert_outcome(session, _letter, :final_unsolved) do
    session
    |> assert_has("#match-word-unsolved-stage")
    |> assert_has("#word-unsolved-continue-button", text: "Ver placar final")
  end

  defp key(letter, verdict),
    do: ~s|#match-keyboard button[data-letter="#{letter}"][aria-label="#{letter}, #{verdict}"]|

  # Every browser shows the same board

  # A guess that leaves the word open: every browser shows its key and what the
  # guesser sees. The other outcomes are followed by a `:check` or the results.
  defp share_guess(state, name, letter, outcome) when outcome in [:right, :wrong] do
    evaluate(state.sessions[name], @board_js, &send(self(), {:board, &1}))
    assert_receive {:board, shown}
    assert_every_board(state, {signal_selector({outcome, letter}, state), shown})
  end

  defp share_guess(state, _name, _letter, _outcome), do: state

  defp assert_every_board(state, check) do
    sessions =
      Map.new(state.sessions, fn {name, session} -> {name, assert_board(session, check)} end)

    %{state | sessions: sessions}
  end

  defp signal_selector({:word, number}, state),
    do: {"#match-word-progress", text: "Palavra #{number} de #{state.total}"}

  defp signal_selector({:right, letter}, _state), do: {key(letter, "certa"), []}
  defp signal_selector({:wrong, letter}, _state), do: {key(letter, "errada"), []}

  defp signal_selector({:out, name}, state),
    do: {"#match-player-#{state.ids[name]}", text: "Fora desta palavra"}

  defp signal_selector({:gave_up, name}, state),
    do: {"#match-player-score-#{state.ids[name]} .hero-lock-closed-micro", []}

  defp expected_board({progress, word, turn, players}, ids) do
    %{
      "progress" => progress,
      "word" => "Palavra: " <> word,
      "turn" => ids[turn],
      "players" =>
        Enum.map(players, fn {name, {score, rope}} ->
          [ids[Atom.to_string(name)], score, rope_state(rope)]
        end)
    }
  end

  defp rope_state(:out), do: "out"
  defp rope_state(:gave_up), do: "gave_up"
  defp rope_state(tries) when is_integer(tries), do: tries

  defp assert_board(session, {{selector, opts}, expected}) do
    session
    |> assert_has(selector, opts)
    |> evaluate(@board_js, &assert(Map.take(&1, Map.keys(expected)) == expected))
  end

  defp assert_every(sessions, selector, opts),
    do: Map.new(sessions, fn {name, session} -> {name, assert_has(session, selector, opts)} end)

  # Results and rematch

  defp show_results(sessions, run, ids) do
    {stage, button} = final_sheet(run.ending)

    Map.new(sessions, fn {name, session} ->
      {name,
       session
       |> assert_has(stage)
       |> click_button(button, "Ver placar final")
       |> refute_has(stage)
       |> assert_has("#match-results")
       |> assert_standings(run.standings, ids)
       |> assert_results_action(name)}
    end)
  end

  defp final_sheet(:completed),
    do: {"#match-word-complete-stage", "#word-complete-continue-button"}

  defp final_sheet(:unsolved),
    do: {"#match-word-unsolved-stage", "#word-unsolved-continue-button"}

  defp assert_standings(session, standings, ids) do
    Enum.reduce(standings, session, fn {name, rank, score}, acc ->
      acc
      |> assert_has("#results-standing-#{ids[name]}[data-rank='#{rank}']", text: name)
      |> assert_has("#results-standing-#{ids[name]}", text: Integer.to_string(score))
    end)
  end

  defp assert_results_action(session, @owner),
    do: assert_has(session, "button#results-rematch-button", text: "Jogar de novo")

  defp assert_results_action(session, _guest),
    do: assert_has(session, "#results-waiting-status", text: "Esperando lia reiniciar a sala")

  defp rematch(sessions, run, room_id) do
    max = length(run.names)

    sessions
    |> Map.update!(@owner, &click_button(&1, "#results-rematch-button", "Jogar de novo"))
    |> Map.new(fn {name, session} ->
      {name,
       session
       |> assert_path(~p"/rooms/#{room_id}")
       |> assert_has("[data-phx-main].phx-connected")
       |> assert_has("#room-lobby-occupancy", text: "#{max}/#{max} jogadores")
       |> assert_lobby_role(name)}
    end)
  end

  defp assert_lobby_role(session, @owner),
    do: assert_has(session, "#start-match-button", text: "Começar partida")

  defp assert_lobby_role(session, _guest),
    do: assert_has(session, "#room-waiting-status", text: "Esperando lia começar")
end
