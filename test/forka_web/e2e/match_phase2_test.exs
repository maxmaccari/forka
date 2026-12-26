defmodule ForkaWeb.E2E.MatchPhase2Test do
  # Runs in Chromium (`mix test.e2e`). Plays the Phase 2 rules together (MAX-41): a guest who
  # joins by link, an account that joins by code, a 30 s turn limit, a rope that runs out, an
  # offline skip and a reload. `async: false` (shared sandbox): rooms run under
  # `Forka.GamesSupervisor`, and the tests fix :match_draw and the Games clock. No fixed waits.
  #
  # After each rule every open browser shows the same board (`MatchBoard.assert_same/3`).
  # A board is {progress, spoken word, player on turn, [{player, {score, rope}}]} in seat
  # order; rope is tries left or :out (sits out this word).
  use ForkaWeb.E2ECase, async: false

  # Each test waits out one real 30 s server timer alongside full match play.
  @moduletag timeout: 120_000

  import Forka.TestHelpers,
    only: [
      fix_match_draw: 1,
      set_games_clock: 1,
      advance_games_clock: 1,
      expire_turn!: 1,
      await_presence_diff: 2
    ]

  import ForkaWeb.E2E.NoSideScroll

  alias Forka.{Games, Scope}
  alias Forka.Games.Presence
  alias ForkaWeb.E2E.MatchBoard

  @desktop [viewport: %{width: 1280, height: 800}]
  @phone [viewport: %{width: 375, height: 812}, is_mobile: true]
  @connected "[data-phx-main].phx-connected"
  @offline "[id^='match-player-offline-']"
  @guest "bernardinoalberto"
  @away "maximilianoaugusto"
  @room_name "Supercalifragilisticexpialidocious"
  @words ~w(ovo asa papa oco tutu bebê)
  @hidden3 "oculta, oculta, oculta"
  @hidden4 "oculta, oculta, oculta, oculta"
  @standings_js """
  (() => {
    return [...document.querySelectorAll("#results-standings-list > li")].map((li) => {
      const scoreEl = li.lastElementChild;
      const scoreText = scoreEl
        ? [...scoreEl.childNodes]
            .filter((node) => node.nodeType === Node.TEXT_NODE)
            .map((node) => node.textContent)
            .join("")
            .trim()
        : "";
      const rankText = li.dataset.rank ?? "";
      return [
        li.id.replace("results-standing-", ""),
        /^\\d+$/.test(rankText) ? Number(rankText) : rankText,
        /^\\d+$/.test(scoreText) ? Number(scoreText) : scoreText
      ];
    });
  })()
  """

  setup do
    set_games_clock(~U[2030-01-01 12:00:00Z])
    :ok
  end

  @tag browser_context_opts: @desktop
  test "mixed room plays a match and a rematch", %{conn: conn} = context do
    lia = insert(:player, username: "lia")
    bruno = insert(:player, username: "bruno")
    game = create_room(lia)
    room = ~p"/rooms/#{game.id}"

    owner =
      conn
      |> log_in(lia)
      |> visit(room)
      |> assert_has(@connected)
      |> assert_has("#room-code", text: game.code, exact: true)

    by_code =
      context
      |> second_session(%{browser_context_opts: @desktop})
      |> log_in(bruno)
      |> click_button("#join-by-code-button", "Entrar com código")
      |> assert_has("#join-code-input:focus")
      |> fill_in("Código da sala", with: game.code)
      |> click_button("#join-code-submit", "Entrar na sala")
      |> assert_path(room)
      |> assert_has(@connected)

    guest = join_as_guest(context, game.id)
    ids = %{"lia" => lia.id, "bruno" => bruno.id, @guest => guest_id(lia, game.id)}
    :ok = Phoenix.PubSub.subscribe(Forka.PubSub, Presence.topic(game.id))
    fix_match_draw(player_order: [ids[@guest], bruno.id, lia.id], word_order: @words)

    state =
      %{"lia" => owner, "bruno" => by_code, @guest => guest}
      |> start(game.id, ids, [@guest, "bruno", "lia"])
      |> check_board(
        word_signal(1),
        {"Palavra 1 de 6", @hidden3, @guest, mixed({0, 6}, {0, 6}, {0, 6})},
        %{"timer" => "0:30", "offline" => [], "timed_out" => false}
      )

    # Word 1, ovo: the guest opens and lets the real 30 s server timer expire the turn.
    advance_games_clock(30)

    state =
      state
      |> check_board(
        {"#match-turn-timeout-notice", timeout: 40_000},
        {"Palavra 1 de 6", @hidden3, "bruno", mixed({0, 6}, {0, 6}, {0, 6})},
        %{"timer" => "0:30", "timed_out" => true}
      )
      |> act("lia", fn session ->
        assert_has(session, "#match-turn-timeout-notice",
          text: "#{@guest} ficou sem tempo e perdeu a vez."
        )
      end)
      |> act(@guest, fn session ->
        session
        |> assert_has("h1#match-turn-heading", text: "Vez de bruno")
        |> assert_has("#match-turn-timeout-notice", text: "Você ficou sem tempo e perdeu a vez.")
        |> assert_has("#match-viewer-rope", text: "6 de 6")
        |> assert_no_side_scroll(screen: "turn timed out", widths: [320, 375])
      end)

    # bruno (registered, joined by code) reloads on his turn, keeps seat 2, and guesses next.
    state =
      state
      |> reload_player("bruno",
        seat: 2,
        on_turn?: true,
        rope: 6,
        heading: "Sua vez, bruno!",
        peer: "lia"
      )
      |> check_board(
        {"#match-turn-timeout-notice", []},
        {"Palavra 1 de 6", @hidden3, "bruno", mixed({0, 6}, {0, 6}, {0, 6})},
        %{"timer" => "0:30", "timed_out" => true}
      )

    # The guest misses six times and sits out the word; "." is a timed-out turn (free).
    state =
      state
      |> turns(["bruno", "lia", @guest], "ZKWYJHFQXTMNR.D.P")
      |> guess(@guest, "C", :out)
      |> act(@guest, &assert_no_side_scroll(&1, screen: "sit-out sheet", widths: [320, 375]))
      |> check_board(
        {"#match-player-#{ids[@guest]}", text: "Fora desta palavra"},
        {"Palavra 1 de 6", @hidden3, "bruno", mixed({0, :out}, {0, 1}, {0, 1})}
      )

    # bruno closes word 1; each next opener closes the next word. The guest is back with 6.
    state =
      state
      |> guess("bruno", "O", :right)
      |> guess("bruno", "V", :complete)
      |> check_board(
        word_signal(2),
        {"Palavra 2 de 6", @hidden3, "bruno", mixed({0, 6}, {60, 6}, {0, 1})}
      )
      |> close_word("bruno", "A", "S")
      |> check_board(
        word_signal(3),
        {"Palavra 3 de 6", @hidden4, "lia", mixed({0, 6}, {120, 6}, {0, 1})}
      )
      |> next_word("lia")
      |> reload_player("lia",
        seat: 3,
        on_turn?: true,
        rope: 1,
        heading: "Sua vez, lia!",
        peer: "bruno"
      )
      |> check_board(
        word_signal(3),
        {"Palavra 3 de 6", @hidden4, "lia", mixed({0, 6}, {120, 6}, {0, 1})},
        %{"offline" => []}
      )
      |> guess("lia", "P", :right)
      |> guess("lia", "A", :complete)
      |> check_board(
        word_signal(4),
        {"Palavra 4 de 6", @hidden3, @guest, mixed({0, 6}, {120, 6}, {80, 6})}
      )
      |> close_word(@guest, "O", "C")
      |> check_board(
        word_signal(5),
        {"Palavra 5 de 6", @hidden4, "bruno", mixed({60, 6}, {120, 6}, {80, 6})}
      )
      |> close_word("bruno", "T", "U")
      |> check_board(
        word_signal(6),
        {"Palavra 6 de 6", @hidden4, "lia", mixed({60, 6}, {200, 6}, {80, 6})}
      )
      |> next_word("lia")
      |> guess("lia", "B", :right)
      |> guess("lia", "E", :final)
      |> results([{"bruno", 1, 200}, {"lia", 2, 160}, {@guest, 3, 60}])
      |> act(@guest, &assert_no_side_scroll(&1, screen: "results", widths: [320, 375]))
      |> rematch(game.id)

    # Match 2: a new order, the same in every browser, scores and ropes reset, played to its end (Q-1).
    fix_match_draw(player_order: [lia.id, ids[@guest], bruno.id], word_order: @words)

    state.sessions
    |> start(game.id, ids, ["lia", @guest, "bruno"])
    |> check_board(
      word_signal(1),
      {"Palavra 1 de 6", @hidden3, "lia", [{"lia", {0, 6}}, {@guest, {0, 6}}, {"bruno", {0, 6}}]}
    )
    |> guess("lia", "O", :right)
    |> check_board(
      {key("O", "certa"), []},
      {"Palavra 1 de 6", "O, oculta, O", "lia",
       [{"lia", {20, 6}}, {@guest, {0, 6}}, {"bruno", {0, 6}}]}
    )
    |> guess("lia", "V", :complete)
    |> check_board(
      word_signal(2),
      {"Palavra 2 de 6", @hidden3, @guest,
       [{"lia", {60, 6}}, {@guest, {0, 6}}, {"bruno", {0, 6}}]}
    )
    |> close_word(@guest, "A", "S")
    |> check_board(
      word_signal(3),
      {"Palavra 3 de 6", @hidden4, "bruno",
       [{"lia", {60, 6}}, {@guest, {60, 6}}, {"bruno", {0, 6}}]}
    )
    |> close_word("bruno", "P", "A")
    |> check_board(
      word_signal(4),
      {"Palavra 4 de 6", @hidden3, "lia",
       [{"lia", {60, 6}}, {@guest, {60, 6}}, {"bruno", {80, 6}}]}
    )
    |> close_word("lia", "O", "C")
    |> check_board(
      word_signal(5),
      {"Palavra 5 de 6", @hidden4, @guest,
       [{"lia", {120, 6}}, {@guest, {60, 6}}, {"bruno", {80, 6}}]}
    )
    |> close_word(@guest, "T", "U")
    |> check_board(
      word_signal(6),
      {"Palavra 6 de 6", @hidden4, "bruno",
       [{"lia", {120, 6}}, {@guest, {140, 6}}, {"bruno", {80, 6}}]}
    )
    |> next_word("bruno")
    |> guess("bruno", "B", :right)
    |> guess("bruno", "E", :final)
    |> results([{"bruno", 1, 160}, {@guest, 2, 140}, {"lia", 3, 120}])
  end

  @tag browser_context_opts: @desktop
  test "offline player is skipped and comes back", %{conn: conn} = context do
    lia = insert(:player, username: "lia")
    away = insert(:player, username: @away)
    game = create_room(lia)
    room = ~p"/rooms/#{game.id}"
    match = ~p"/rooms/#{game.id}/match"
    {:ok, :joined} = Games.join_room(Scope.for_player(away), game.id)
    owner = conn |> log_in(lia) |> visit(room) |> assert_has(@connected)

    away_session =
      context
      |> second_session(%{browser_context_opts: @desktop})
      |> log_in(away)
      |> visit(room)
      |> assert_has(@connected)

    guest = join_as_guest(context, game.id)
    ids = %{"lia" => lia.id, @away => away.id, @guest => guest_id(lia, game.id)}
    away_mark = "#match-player-offline-#{away.id}"
    :ok = Phoenix.PubSub.subscribe(Forka.PubSub, Presence.topic(game.id))
    fix_match_draw(player_order: [lia.id, away.id, ids[@guest]], word_order: @words)

    state =
      %{"lia" => owner, @away => away_session, @guest => guest}
      |> start(game.id, ids, ["lia", @away, @guest])
      |> guess("lia", "O", :right)
      |> check_board(
        {key("O", "certa"), []},
        {"Palavra 1 de 6", "O, oculta, O", "lia", seated({20, 6}, {0, 6}, {0, 6})},
        %{"offline" => []}
      )

    # maximilianoaugusto closes the browser; lia misses, so his offline countdown starts.
    :ok = MatchBoard.close_browser(state.sessions[@away])
    state = %{state | sessions: Map.delete(state.sessions, @away)}
    notice = "#{@away} caiu da conexão. Se não voltar em 0:30, a vez passa para #{@guest}."

    state =
      state
      |> every(&assert_has(&1, away_mark, text: "sem conexão"))
      |> guess("lia", "Z", :wrong)
      |> check_board(
        {"#match-offline-turn-notice", text: notice},
        {"Palavra 1 de 6", "O, oculta, O", @away, seated({20, 5}, {0, 6}, {0, 6})},
        %{"offline" => [away.id], "timer" => "0:30"}
      )
      |> act(@guest, fn session ->
        assert_no_side_scroll(session, screen: "offline countdown", widths: [320, 375])
      end)

    # The guest and lia (registered owner) reload during the countdown and keep their seats.
    state =
      state
      |> reload_player(@guest,
        seat: 3,
        on_turn?: false,
        rope: 6,
        heading: "Vez de #{@away}",
        peer: "lia",
        viewer_tag?: false
      )
      |> reload_player("lia",
        seat: 1,
        on_turn?: false,
        rope: 5,
        heading: "Vez de #{@away}",
        peer: @guest
      )
      |> check_board(
        {"#match-offline-turn-notice", text: notice},
        {"Palavra 1 de 6", "O, oculta, O", @away, seated({20, 5}, {0, 6}, {0, 6})},
        %{"offline" => [away.id], "timer" => "0:30"}
      )

    # The real 30 s server timer ends the countdown: the turn passes to the guest.
    advance_games_clock(30)

    state =
      state
      |> check_board(
        {"#match-turn-timeout-notice",
         text: "#{@away} estava sem conexão e perdeu a vez.", timeout: 40_000},
        {"Palavra 1 de 6", "O, oculta, O", @guest, seated({20, 5}, {0, 6}, {0, 6})},
        %{"offline" => [away.id], "timed_out" => true}
      )
      |> act(@guest, fn session ->
        assert_no_side_scroll(session, screen: "offline skip", widths: [320, 375])
      end)
      |> guess(@guest, "K", :wrong)

    # maximilianoaugusto comes back in a new browser and plays his next turn.
    back =
      context
      |> second_session(%{browser_context_opts: @desktop})
      |> log_in(away)
      |> visit(match)
      |> assert_has(@connected)
      |> refute_has("#match-draw-stage")
      |> assert_has("#match-word-progress", text: "Palavra 1 de 6")
      |> assert_has("#match-player-score-#{away.id}", text: "0 pts")

    :ok = await_presence_diff(:joins, away.id)

    state
    |> every(&refute_has(&1, away_mark))
    |> then(&%{&1 | sessions: Map.put(&1.sessions, @away, back)})
    |> guess("lia", "W", :wrong)
    |> check_board(
      {key("W", "errada"), []},
      {"Palavra 1 de 6", "O, oculta, O", @away, seated({20, 4}, {0, 6}, {0, 5})},
      %{"offline" => [], "timed_out" => false}
    )
    |> reload_player(@away,
      seat: 2,
      on_turn?: true,
      rope: 6,
      heading: "Sua vez, #{@away}!",
      peer: "lia"
    )
    |> check_board(
      {key("W", "errada"), []},
      {"Palavra 1 de 6", "O, oculta, O", @away, seated({20, 4}, {0, 6}, {0, 5})},
      %{"offline" => [], "timed_out" => false}
    )
    |> guess(@away, "V", :complete)
    # lia found the "O" of this word, so 1 try comes back (4 to 5); the guest found nothing
    |> check_board(
      word_signal(2),
      {"Palavra 2 de 6", @hidden3, @away, seated({20, 5}, {40, 6}, {0, 5})}
    )
  end

  # Seats of test 1's first match, in its order: guest, bruno, lia.
  defp mixed(guest, bruno, lia), do: [{@guest, guest}, {"bruno", bruno}, {"lia", lia}]

  # Seats of test 2, in its order: lia, maximilianoaugusto, the guest.
  defp seated(lia, away, guest), do: [{"lia", lia}, {@away, away}, {@guest, guest}]

  defp create_room(owner) do
    category = insert(:category, name: "Festa", language: "pt")
    for text <- @words, do: insert(:word, text: text, category: category)

    {:ok, game} =
      Games.create_room(Scope.for_player(owner), %{
        name: @room_name,
        max_players: 3,
        turn_seconds: 30,
        word_options: %{language: "pt", category_ids: [category.id]}
      })

    game
  end

  defp join_as_guest(context, game_id) do
    context
    |> second_session(%{browser_context_opts: @phone})
    |> visit(~p"/rooms/#{game_id}/join")
    |> assert_has(@connected)
    |> click("#invite-guest-link")
    |> assert_has("#guest-name:focus")
    |> fill_in("Como a turma vai te chamar?", with: @guest)
    |> click_button("#guest-join-submit", "Entrar na sala")
    |> assert_path(~p"/rooms/#{game_id}")
    |> assert_has(@connected)
  end

  defp guest_id(owner, game_id) do
    {:ok, %{players: players}} = Games.get_room_lobby(Scope.for_player(owner), game_id)
    Enum.find_value(players, &(&1.username == @guest && &1.id))
  end

  # The owner starts; every browser passes the draw; the room server sees every screen online.
  # The test process must already be subscribed to the room's presence topic.
  defp start(sessions, game_id, ids, order) do
    sessions =
      Map.update!(sessions, "lia", fn session ->
        session
        |> assert_has("#room-lobby-occupancy", text: "3/3 jogadores")
        |> click_button("#start-match-button", "Começar partida")
      end)

    sessions = Map.new(sessions, fn {name, s} -> {name, enter_match(s, game_id, hd(order))} end)
    for name <- order, do: :ok = await_presence_diff(:joins, ids[name])
    sessions = Map.new(sessions, fn {name, s} -> {name, refute_has(s, @offline)} end)
    %{sessions: sessions, ids: ids, game_id: game_id}
  end

  defp enter_match(session, game_id, first) do
    session
    |> assert_path(~p"/rooms/#{game_id}/match")
    |> assert_has(@connected)
    |> assert_has("#match-draw-slot-1", text: first)
    |> click_button("#draw-continue-button", "Bora jogar!")
    |> refute_has("#match-draw-stage")
    |> assert_has("#match-word-progress", text: "Palavra 1 de 6")
  end

  defp check_board(state, signal, board, extra \\ %{}) do
    expected = Map.merge(MatchBoard.expected(board, state.ids), extra)
    %{state | sessions: MatchBoard.assert_same(state.sessions, signal, expected)}
  end

  defp word_signal(number), do: {"#match-word-progress", text: "Palavra #{number} de 6"}

  defp guess(state, name, letter, outcome) do
    act(state, name, fn session ->
      session
      |> assert_has("h1#match-turn-heading", text: "Sua vez, #{name}!")
      |> refute_has("#match-word-complete-stage")
      |> assert_has(~s|section#match-keyboard[data-disabled="false"]|)
      |> click(~s|#match-keyboard button[data-letter="#{letter}"]|)
      |> assert_outcome(letter, outcome)
    end)
  end

  defp assert_outcome(session, letter, :right), do: assert_has(session, key(letter, "certa"))
  defp assert_outcome(session, letter, :wrong), do: assert_has(session, key(letter, "errada"))
  defp assert_outcome(session, _letter, :out), do: assert_has(session, "#match-eliminated-stage")

  defp assert_outcome(session, _letter, :complete),
    do: assert_has(session, "#match-word-complete-stage")

  defp assert_outcome(session, _letter, :final),
    do: assert_has(session, "#word-complete-continue-button", text: "Ver placar final")

  defp key(letter, verdict),
    do: ~s|#match-keyboard button[data-letter="#{letter}"][aria-label="#{letter}, #{verdict}"]|

  # One wrong letter per turn, in seat order from `order`'s first player; "." times the turn out.
  defp turns(state, order, script) do
    script
    |> String.graphemes()
    |> Enum.with_index()
    |> Enum.reduce(state, fn
      {".", _i}, acc ->
        expire_turn!(acc.game_id)
        acc

      {letter, i}, acc ->
        guess(acc, Enum.at(order, rem(i, length(order))), letter, :wrong)
    end)
  end

  defp next_word(state, name) do
    act(state, name, fn session ->
      session
      |> assert_has("#match-word-complete-stage")
      |> click_button("#word-complete-continue-button", "Próxima palavra")
      |> refute_has("#match-word-complete-stage")
    end)
  end

  defp close_word(state, name, first, last) do
    state
    |> next_word(name)
    |> guess(name, first, :right)
    |> guess(name, last, :complete)
  end

  defp results(state, standings) do
    expected = Enum.map(standings, fn {name, rank, score} -> [state.ids[name], rank, score] end)

    every(state, fn session ->
      session =
        session
        |> assert_has("#word-complete-continue-button", text: "Ver placar final")
        |> click_button("#word-complete-continue-button", "Ver placar final")
        |> assert_has("#match-results")
        |> assert_has("#results-standings-list > li", count: length(standings))

      session =
        Enum.reduce(standings, session, fn {name, _rank, _score}, acc ->
          assert_has(acc, "#results-standing-#{state.ids[name]}", text: name)
        end)

      evaluate(session, @standings_js, &assert(&1 == expected))
    end)
  end

  defp rematch(state, game_id) do
    state
    |> act("lia", &click_button(&1, "#results-rematch-button", "Jogar de novo"))
    |> every(fn session ->
      session
      |> assert_path(~p"/rooms/#{game_id}")
      |> assert_has(@connected)
      |> assert_has("#room-lobby-occupancy", text: "3/3 jogadores")
    end)
  end

  defp act(state, name, fun), do: %{state | sessions: Map.update!(state.sessions, name, fun)}

  defp reload_player(state, name, opts) do
    player_id = state.ids[name]
    seat = Keyword.fetch!(opts, :seat)
    on_turn? = Keyword.fetch!(opts, :on_turn?)
    rope = Keyword.fetch!(opts, :rope)
    heading = Keyword.fetch!(opts, :heading)
    peer = Keyword.fetch!(opts, :peer)
    card_text = if Keyword.get(opts, :viewer_tag?, true), do: "#{name} · você", else: name
    card = "#match-player-#{player_id}[data-turn-position='#{seat}'][aria-current='#{on_turn?}']"

    state =
      act(state, name, fn session ->
        session
        |> evaluate("window.forkaReloadProbe = true")
        |> reload_page()
        |> assert_has(@connected)
        |> evaluate(
          "window.forkaReloadProbe === undefined",
          &assert(&1 == true, "expected a real page reload")
        )
        |> refute_has("#match-draw-stage")
        |> refute_has("#match-word-complete-stage")
        |> assert_has(card, text: card_text)
        |> assert_has("h1#match-turn-heading", text: heading)
        |> assert_has("#match-viewer-rope", text: "#{rope} de 6")
        |> assert_has(~s|section#match-keyboard[data-disabled="#{not on_turn?}"]|)
      end)

    :ok = await_presence_diff(:joins, player_id)
    act(state, peer, &refute_has(&1, "#match-player-offline-#{player_id}"))
  end

  defp every(state, fun),
    do: %{state | sessions: Map.new(state.sessions, fn {name, s} -> {name, fun.(s)} end)}
end
