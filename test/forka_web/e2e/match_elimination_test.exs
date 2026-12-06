defmodule ForkaWeb.E2E.MatchEliminationTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]
  import Forka.WorstCaseContent, only: [assert_pt_br: 1, long_username: 1]
  import ForkaWeb.E2E.NoSideScroll

  alias Forka.Games
  alias Forka.Scope

  defp stage_elimination_match(opts) do
    word_1 = Keyword.get(opts, :word_1, "lição")
    last_word? = Keyword.get(opts, :last_word?, false)
    room_name = Keyword.get(opts, :room_name, "Noite de palavras")
    misses = Keyword.get(opts, :misses, ~w(z x b d f g h j k m))
    owner_username = Keyword.get(opts, :owner_username, "lia")
    guest_username = Keyword.get(opts, :guest_username, "bruno")
    guest_score_letters = Keyword.get(opts, :guest_score_letters, [])
    owner = insert(:player, username: owner_username)
    guest = insert(:player, username: guest_username)
    cat = insert(:category, name: "Escola", language: "pt")

    word_order =
      if last_word?,
        do: ["sol", "abacate", "lua", word_1],
        else: [word_1, "vento", "nuvem", "trovão"]

    for text <- word_order,
        do: insert(:word, text: text, category: cat, hint: "Dica secreta")

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: room_name,
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    owner_scope = Scope.for_player(owner)
    guest_scope = Scope.for_player(guest)
    {:ok, :joined} = Games.join_room(guest_scope, game.id)

    player_order = if last_word?, do: [guest.id, owner.id], else: [owner.id, guest.id]

    fix_match_draw(
      player_order: player_order,
      word_order: word_order
    )

    :ok = Games.start_game(owner_scope, game.id)

    if last_word? do
      guess_letters(guest_scope, game.id, ~w(s o l))
      guess_letters(owner_scope, game.id, ~w(a b c t e))
      guess_letters(guest_scope, game.id, ~w(l u a))
    end

    if Keyword.get(opts, :lia_scores?, true) do
      :ok = Games.guess(owner_scope, game.id, "c")
      :ok = Games.guess(owner_scope, game.id, "a")
    end

    misses
    |> Enum.with_index()
    |> Enum.each(fn {letter, idx} ->
      scope = if rem(idx, 2) == 0, do: owner_scope, else: guest_scope
      :ok = Games.guess(scope, game.id, letter)
      if idx == 0, do: guess_letters(guest_scope, game.id, guest_score_letters)
    end)

    %{game: game, p1: guest, p2: owner}
  end

  defp guess_letters(scope, game_id, letters) do
    for letter <- letters, do: :ok = Games.guess(scope, game_id, letter)
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "player sits out word and returns next word with fresh rope",
       %{conn: conn} = context do
    # p2 = lia (first in drawn order, 1 life left, 20 pts, on turn); p1 = bruno (1 life left)
    %{game: game, p1: p2_bruno, p2: p1_lia} =
      stage_elimination_match(misses: ~w(z x b d f g h j k m))

    bruno_session =
      conn
      |> log_in(p2_bruno)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("h1#match-turn-heading", text: "Vez de lia")

    lia_session =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> log_in(p1_lia)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
      |> assert_has("#match-viewer-rope", text: "1 de 6")

    # Player 1 (Lia) takes 6th miss -> Fora desta palavra sheet opens, focus on CTA
    lia_session =
      lia_session
      |> click(~s|#match-keyboard button[data-letter="N"]|)
      |> assert_has("#match-eliminated-stage")
      |> assert_has("#eliminated-rope[data-tries='0']")
      |> assert_has("#eliminated-heading", text: "Fora desta palavra")
      |> assert_has("#eliminated-score", text: "Seus 20 pts continuam valendo")
      |> assert_has("#eliminated-next-rope[data-tries='6']")
      |> assert_has("#eliminated-standings", text: "Placar ao vivo")
      |> assert_has("#eliminated-standings", text: "você, volta na próxima")
      |> assert_has("#eliminated-watch-button:focus")
      |> refute_has("#eliminated-leave-link")

    # Player 2 (Bruno) sees Lia sitting out without lock and gets the turn
    bruno_session =
      bruno_session
      |> refute_has("#match-eliminated-stage")
      |> assert_has("#match-player-#{p1_lia.id}", text: "Fora desta palavra")
      |> assert_has("#match-player-score-#{p1_lia.id}", text: "20 pts")
      |> refute_has("#match-player-score-#{p1_lia.id} .hero-lock-closed-micro")
      |> refute_has("#match-player-rope-md-#{p1_lia.id}")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, bruno!")

    # Lia dismisses to watch the rest of the word
    lia_session =
      lia_session
      |> click_button("#eliminated-watch-button", "Assistir a palavra")
      |> refute_has("#match-eliminated-stage")
      |> assert_has("#match-turn-heading:focus")
      |> assert_has("h1#match-turn-heading", text: "Você está assistindo · vez de bruno")
      |> assert_has("#match-viewer-rope", text: "rompida")
      |> refute_has("#match-player-score-#{p1_lia.id} .hero-lock-closed-micro")
      |> assert_has(~s|section#match-keyboard[data-disabled="true"]|)
      |> assert_has("#match-keyboard [data-keyboard-phone-wait]", text: "Fora desta palavra")

    # Bruno completes word 1 ("lição": C and A already found)
    bruno_session =
      bruno_session
      |> click(~s|#match-keyboard button[data-letter="L"]|)
      |> click(~s|#match-keyboard button[data-letter="I"]|)
      |> click(~s|#match-keyboard button[data-letter="O"]|)
      |> assert_has("#match-word-complete-stage")
      |> click_button("#word-complete-continue-button", "Próxima palavra")
      |> refute_has("#match-word-complete-stage")

    # Both browsers show Lia back in word 2 with a fresh 6/6 rope and the same 20 pts score
    lia_session =
      lia_session
      |> assert_has("#match-word-complete-stage")
      |> click_button("#word-complete-continue-button", "Próxima palavra")
      |> refute_has("#match-word-complete-stage")
      |> assert_has("#match-word-progress", text: "Palavra 2 de 4")
      |> assert_has("#match-viewer-rope", text: "6 de 6")
      |> assert_has("#match-player-rope-sm-#{p1_lia.id}[data-tries='6']")
      |> assert_has("#match-player-score-#{p1_lia.id}", text: "20 pts")
      |> refute_has("#match-player-#{p1_lia.id}", text: "Fora desta palavra")

    bruno_session =
      bruno_session
      |> assert_has("#match-word-progress", text: "Palavra 2 de 4")
      |> assert_has("#match-player-rope-md-#{p1_lia.id}[data-tries='6']")
      |> assert_has("#match-player-score-#{p1_lia.id}", text: "20 pts")
      |> refute_has("#match-player-#{p1_lia.id}", text: "Fora desta palavra")

    # Bruno misses on word 2 ("vento") -> Lia plays and adds to her unlocked score
    _ = click(bruno_session, ~s|#match-keyboard button[data-letter="Z"]|)

    lia_session
    |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
    |> click(~s|#match-keyboard button[data-letter="V"]|)
    |> assert_has("#match-player-score-#{p1_lia.id}", text: "30 pts")
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "sit out on last word shows last-word copy and results",
       %{conn: conn} = context do
    %{game: game, p1: bruno, p2: lia} =
      stage_elimination_match(last_word?: true, misses: ~w(z x b d f g h j k m))

    bruno_session =
      conn
      |> log_in(bruno)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-word-progress", text: "Palavra 4 de 4")

    lia_session =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> log_in(lia)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-word-progress", text: "Palavra 4 de 4")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")

    lia_session =
      lia_session
      |> click(~s|#match-keyboard button[data-letter="N"]|)
      |> assert_has("#match-eliminated-stage")
      |> assert_has("#eliminated-heading", text: "Fora desta palavra")
      |> assert_has("#eliminated-subtitle",
        text: "Você gastou as 6 tentativas, lia. Era a última palavra: assista ao fim da partida."
      )
      |> assert_has("#eliminated-standings", text: "você, fora desta palavra")
      |> refute_has("#match-eliminated-stage", text: "volta na próxima")
      |> click_button("#eliminated-watch-button", "Assistir a palavra")
      |> refute_has("#match-eliminated-stage")
      |> assert_has("#match-keyboard-wait-note",
        text: "Fora desta palavra. Acompanhe bruno ao vivo até o fim da partida."
      )

    bruno_session =
      bruno_session
      |> assert_has("h1#match-turn-heading", text: "Sua vez, bruno!")
      |> click(~s|#match-keyboard button[data-letter="L"]|)
      |> click(~s|#match-keyboard button[data-letter="I"]|)
      |> click(~s|#match-keyboard button[data-letter="O"]|)
      |> assert_has("#match-word-complete-stage")
      |> click_button("#word-complete-continue-button", "Ver placar final")
      |> refute_has("#match-word-complete-stage")
      |> assert_has("#match-results")

    lia_session =
      lia_session
      |> assert_has("#match-word-complete-stage")
      |> click_button("#word-complete-continue-button", "Ver placar final")
      |> refute_has("#match-word-complete-stage")
      |> assert_has("#match-results")

    for session <- [bruno_session, lia_session] do
      session
      |> assert_has("#results-standing-#{lia.id}", text: "lia")
      |> refute_has("#results-standing-#{lia.id} .hero-lock-closed-micro")
      |> refute_has("#results-standing-#{lia.id}", text: "Desistiu")
      |> refute_has("#results-standing-#{lia.id}", text: "Corda rompida")
    end
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "all ropes out advances to next word unsolved in browsers",
       %{conn: conn} = context do
    %{game: game, p1: p2_bruno, p2: p1_lia} =
      stage_elimination_match(misses: ~w(z x b d f g h j k m))

    bruno_session =
      conn
      |> log_in(p2_bruno)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")

    lia_session =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> log_in(p1_lia)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")

    # Lia takes 6th miss -> Bruno takes 6th miss -> word 1 ends unsolved on both browsers
    lia_session =
      lia_session
      |> click(~s|#match-keyboard button[data-letter="N"]|)
      |> assert_has("#match-eliminated-stage")

    bruno_session =
      bruno_session
      |> assert_has("h1#match-turn-heading", text: "Sua vez, bruno!")
      |> click(~s|#match-keyboard button[data-letter="P"]|)

    for session <- [bruno_session, lia_session] do
      session
      |> refute_has("#match-eliminated-stage")
      |> refute_has("#match-all-out-stage")
      |> assert_has("#match-word-unsolved-stage")
      |> assert_has("#word-unsolved-heading", text: "Ninguém fechou a palavra")
      |> assert_has("#word-unsolved-subtitle",
        text: "A palavra ficou sem solução. Quem continua na partida volta com a corda nova."
      )
      |> refute_has("#word-unsolved-subtitle", text: "Ninguém pontuou")
      |> assert_has("#word-unsolved-word-tiles", text: "Palavra: L, I, Ç, Ã, O")
      |> assert_has("#word-unsolved-next-word", text: "bruno começa a próxima")
      |> assert_has("#word-unsolved-continue-button", text: "Próxima palavra")
    end

    # Dismissing lands on Word 2 with fresh ropes and preserved scores
    bruno_session
    |> assert_has("#word-unsolved-continue-button:focus")
    |> click_button("#word-unsolved-continue-button", "Próxima palavra")
    |> refute_has("#match-word-unsolved-stage")
    |> assert_has("#match-turn-heading:focus")
    |> assert_has("#match-word-progress", text: "Palavra 2 de 4")
    |> assert_has("#match-viewer-rope", text: "6 de 6")
    |> assert_has("#match-player-rope-md-#{p1_lia.id}[data-tries='6']")
    |> assert_has("#match-player-score-#{p1_lia.id}", text: "20 pts")
    |> assert_has("#match-player-score-#{p2_bruno.id}", text: "0 pts")
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "word unsolved sheet has no side scroll on phone at 320px", %{conn: conn} do
    assert_phone_unsolved_layout(conn, 320)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "word unsolved sheet has no side scroll on phone at 375px", %{conn: conn} do
    assert_phone_unsolved_layout(conn, 375)
  end

  defp assert_phone_unsolved_layout(conn, width) do
    %{game: game, p1: p1_guest, p2: p2_owner} =
      stage_elimination_match(
        word_1: "desenvolvimentista",
        room_name: "Supercalifragilisticoespialidosoincrivelsala",
        owner_username: long_username(0),
        guest_username: long_username(1),
        misses: ~w(b c f g h j k p q r),
        lia_scores?: false
      )

    session =
      conn
      |> log_in(p2_owner)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> click(~s|#match-keyboard button[data-letter="W"]|)
      |> assert_has("#match-eliminated-stage")

    :ok = Games.guess(Scope.for_player(p1_guest), game.id, "u")

    session
    |> assert_has("#match-word-unsolved-stage")
    |> assert_has("#word-unsolved-next-word", text: p1_guest.username)
    |> assert_pt_br()
    |> assert_no_side_scroll(screen: "word unsolved sheet", widths: [width])
    |> evaluate(
      """
      async () => {
        const finite = document.getAnimations().filter((a) => a.effect && a.effect.getComputedTiming().iterations !== Infinity);
        await Promise.all(finite.map((a) => a.finished.catch(() => {})));
        const panel = document.querySelector('#match-word-unsolved-stage-container');
        const content = document.querySelector('#match-word-unsolved-stage-content');
        return {
          innerWidth: window.innerWidth,
          panelClientWidth: panel.clientWidth,
          panelScrollWidth: panel.scrollWidth,
          contentClientWidth: content.clientWidth,
          contentScrollWidth: content.scrollWidth
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == width

        assert m["panelScrollWidth"] <= m["panelClientWidth"],
               "word unsolved sheet panel overflow at #{width}px: #{inspect(m)}"

        assert m["contentScrollWidth"] <= m["contentClientWidth"],
               "word unsolved sheet content overflow at #{width}px: #{inspect(m)}"
      end
    )
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "Cura replaces an open elimination sheet and keeps focus and scroll lock",
       %{conn: conn} = context do
    %{game: game, p1: p1, p2: p2} =
      stage_elimination_match(misses: ~w(z x b d f g h j k m))

    p1_session =
      conn
      |> log_in(p1)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("h1#match-turn-heading", text: "Vez de lia")

    p2_session =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 1280, height: 800}]
      })
      |> log_in(p2)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> click(~s|#match-keyboard button[data-letter="N"]|)
      |> assert_has("#match-eliminated-stage")

    # Bruno completes "lição" (C and A are already revealed) while Lia's sheet stays open
    _ =
      p1_session
      |> assert_has("h1#match-turn-heading", text: "Sua vez, bruno!")
      |> click(~s|#match-keyboard button[data-letter="L"]|)
      |> click(~s|#match-keyboard button[data-letter="I"]|)
      |> click(~s|#match-keyboard button[data-letter="O"]|)

    p2_session
    |> assert_has("#match-word-complete-stage")
    |> refute_has("#match-eliminated-stage")
    |> assert_has("#word-complete-continue-button:focus")
    |> evaluate(
      "() => getComputedStyle(document.body).overflow",
      [is_function: true],
      fn overflow -> assert overflow == "hidden" end
    )
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "Fora desta palavra sheet has no side scroll on phone at 320px", %{conn: conn} do
    assert_phone_sit_out_layout(conn, 320)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "Fora desta palavra sheet has no side scroll on phone at 375px", %{conn: conn} do
    assert_phone_sit_out_layout(conn, 375)
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "last-word sheet fits on phone at 320px", %{conn: conn} do
    assert_phone_sit_out_layout(conn, 320, last_word?: true)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "last-word sheet fits on phone at 375px", %{conn: conn} do
    assert_phone_sit_out_layout(conn, 375, last_word?: true)
  end

  defp assert_phone_sit_out_layout(conn, width, opts \\ []) do
    last_word? = Keyword.get(opts, :last_word?, false)

    %{game: game, p2: p2} =
      stage_elimination_match(
        word_1: "desenvolvimentista",
        last_word?: last_word?,
        room_name: "Supercalifragilisticoespialidosoincrivelsala",
        owner_username: long_username(0),
        guest_username: long_username(1),
        misses: ~w(b c f g h j k p q r),
        lia_scores?: false
      )

    session =
      conn
      |> log_in(p2)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> click(~s|#match-keyboard button[data-letter="W"]|)
      |> assert_has("#match-eliminated-stage")
      |> assert_has("#eliminated-heading", text: "Fora desta palavra")

    session =
      if last_word? do
        assert_has(session, "#eliminated-subtitle", text: "Era a última palavra")
      else
        session
      end

    session
    |> assert_pt_br()
    |> assert_no_side_scroll(screen: "Fora desta palavra sheet", widths: [width])
    |> evaluate(
      """
      async () => {
        const finite = document.getAnimations().filter((a) => a.effect && a.effect.getComputedTiming().iterations !== Infinity);
        await Promise.all(finite.map((a) => a.finished.catch(() => {})));
        const panel = document.querySelector('#match-eliminated-stage-container');
        const content = document.querySelector('#match-eliminated-stage-content');
        return {
          innerWidth: window.innerWidth,
          panelClientWidth: panel.clientWidth,
          panelScrollWidth: panel.scrollWidth,
          contentClientWidth: content.clientWidth,
          contentScrollWidth: content.scrollWidth
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == width

        assert m["panelScrollWidth"] <= m["panelClientWidth"],
               "Fora desta palavra sheet panel overflow at #{width}px: #{inspect(m)}"

        assert m["contentScrollWidth"] <= m["contentClientWidth"],
               "Fora desta palavra sheet content overflow at #{width}px: #{inspect(m)}"
      end
    )
    |> click_button("#eliminated-watch-button", "Assistir a palavra")
    |> refute_has("#match-eliminated-stage")
    |> refute_has("#match-player-score-#{p2.id} .hero-lock-closed-micro")
    |> assert_no_side_scroll(screen: "watching board while out for word", widths: [width])
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "all-out sheet and results fit unclipped at 320px", %{conn: conn} do
    assert_phone_all_out_layout(conn, 320,
      guest_username: "WWWWWWWWWWWWWWWWWWWW",
      guest_score_letters: ~w(v)
    )
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "all-out sheet and results fit unclipped at 375px", %{conn: conn} do
    assert_phone_all_out_layout(conn, 375)
  end

  defp assert_phone_all_out_layout(conn, width, opts \\ []) do
    guest_username = Keyword.get(opts, :guest_username, "bruno")
    guest_score_letters = Keyword.get(opts, :guest_score_letters, [])

    expected_sentence =
      if guest_score_letters == [] do
        "Ninguém sobrou para fechar a palavra."
      else
        "#{guest_username} termina na frente com 20 pontos."
      end

    %{game: game, p1: p1, p2: p2} =
      stage_elimination_match(
        word_1: "desenvolvimentista",
        room_name: "Supercalifragilisticoespialidosoincrivelsala",
        misses: ~w(b c f g h j k p q r),
        lia_scores?: false,
        guest_username: guest_username,
        guest_score_letters: guest_score_letters
      )

    p2_session =
      conn
      |> log_in(p2)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> click(~s|#match-keyboard button[data-letter="W"]|)
      |> assert_has("#match-eliminated-stage")

    # Both players give up -> :game_over ("Todo mundo caiu!") auto-clears the sit-out sheet
    :ok = Games.give_up_game(Scope.for_player(p2), game.id)
    :ok = Games.give_up_game(Scope.for_player(p1), game.id)

    p2_session
    |> assert_has("#match-all-out-stage")
    |> assert_has("#all-out-subtitle", text: expected_sentence)
    |> refute_has("#match-eliminated-stage")
    |> assert_no_side_scroll(screen: "all-out sheet", widths: [width])
    |> click_button("#all-out-continue-button", "Ver placar final")
    |> refute_has("#match-all-out-stage")
    |> assert_has("h1#match-results-heading", text: "Todo mundo caiu!")
    |> assert_has("#match-all-out-summary", text: expected_sentence)
    |> assert_no_side_scroll(screen: "ended board after all-out", widths: [width])
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}, reduced_motion: "reduce"]
  test "sheet Escape and reduced motion", %{conn: conn} do
    %{game: game, p2: p2} = stage_elimination_match(misses: ~w(z x b d f g h j k m))

    conn
    |> log_in(p2)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> click(~s|#match-keyboard button[data-letter="N"]|)
    |> assert_has("#match-eliminated-stage")
    |> assert_has("#eliminated-watch-button:focus")
    |> evaluate(
      """
      () => {
        const dialog = document.querySelector('#match-eliminated-stage [role="dialog"]');
        const panel = getComputedStyle(document.querySelector('#match-eliminated-stage-container'));
        const bg = getComputedStyle(document.querySelector('#match-eliminated-stage-bg'));
        const snapL = getComputedStyle(document.querySelector('#eliminated-rope .forka-rope-snap-l'));
        return {
          modal: dialog.getAttribute('aria-modal'),
          labelledBy: dialog.getAttribute('aria-labelledby'),
          describedBy: dialog.getAttribute('aria-describedby'),
          translate: panel.translate,
          scale: panel.scale,
          panelTransition: panel.transitionProperty,
          bgTransition: bg.transitionProperty,
          snapAnimation: snapL.animationName
        };
      }
      """,
      [is_function: true],
      fn result ->
        assert result == %{
                 "modal" => "true",
                 "labelledBy" => "eliminated-heading",
                 "describedBy" => "eliminated-subtitle",
                 "translate" => "none",
                 "scale" => "none",
                 "panelTransition" => "none",
                 "bgTransition" => "none",
                 "snapAnimation" => "none"
               }
      end
    )
    |> press("#eliminated-watch-button", "Escape")
    |> refute_has("#match-eliminated-stage")
    |> assert_has("#match-turn-heading:focus")
  end
end
