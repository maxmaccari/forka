defmodule ForkaWeb.E2E.MatchEliminationTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]

  alias Forka.Games
  alias Forka.Scope

  defp stage_elimination_match(opts) do
    word_1 = Keyword.get(opts, :word_1, "lição")
    room_name = Keyword.get(opts, :room_name, "Noite de palavras")
    misses = Keyword.get(opts, :misses, ~w(z x b d f g h j k m))
    guest_username = Keyword.get(opts, :guest_username, "bruno")
    guest_score_letters = Keyword.get(opts, :guest_score_letters, [])
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: guest_username)
    cat = insert(:category, name: "Escola", language: "pt")

    for text <- [word_1, "vento", "nuvem", "trovão"],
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

    # Player 2 = lia (starts so after 5 alternating misses each, lia is on turn with 1 life), Player 1 = bruno
    fix_match_draw(
      player_order: [owner.id, guest.id],
      word_order: [word_1, "vento", "nuvem", "trovão"]
    )

    :ok = Games.start_game(owner_scope, game.id)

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
  test "eliminated player keeps locked score and watches on", %{conn: conn} = context do
    # After 1 miss by p1 + 9 alternating misses (5 by p2, 4 by p1):
    # p2 has 1 life (20 pts) and is on turn; p1 has 1 life!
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
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> log_in(p2)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
      |> assert_has("#match-viewer-rope", text: "1 de 6")

    # Player 2 guesses wrong letter N -> eliminated screen opens, focus moves to primary CTA
    p2_session =
      p2_session
      |> click(~s|#match-keyboard button[data-letter="N"]|)
      |> assert_has("#match-eliminated-stage")
      |> assert_has("#eliminated-rope[data-tries='0']")
      |> assert_has("#eliminated-heading", text: "Sua corda rompeu")
      |> assert_has("#eliminated-locked-score", text: "20 pts travados")
      |> assert_has("#eliminated-standings", text: "Placar ao vivo")
      |> assert_has("#eliminated-standings", text: "você, fora")
      |> assert_has("#eliminated-watch-button:focus")

    # Player 1 sees Player 2 as eliminated with no reload and takes their turn
    p1_session =
      p1_session
      |> refute_has("#match-eliminated-stage")
      |> assert_has("#match-player-#{p2.id}", text: "Fora")
      |> assert_has("#match-player-score-#{p2.id}", text: "20 pts")
      |> refute_has("#match-player-rope-md-#{p2.id}")
      |> assert_has("h1#match-turn-heading", text: "Sua vez, bruno!")

    # While Player 2 has the sheet open, Player 1 guesses L (+10 pts) -> live standings update inside sheet
    p1_session =
      p1_session
      |> click(~s|#match-keyboard button[data-letter="L"]|)
      |> assert_has("#match-player-score-#{p1.id}", text: "10 pts")

    # Player 2 dismisses to watch -> focus returns to turn heading, keyboard disabled, typing does nothing
    p2_session =
      p2_session
      |> assert_has("#eliminated-standings", text: "10")
      |> click_button("#eliminated-watch-button", "Assistir até o fim")
      |> refute_has("#match-eliminated-stage")
      |> assert_has("#match-turn-heading:focus")
      |> assert_has("h1#match-turn-heading", text: "Você está assistindo · vez de bruno")
      |> assert_has("#match-viewer-rope", text: "rompida")
      |> assert_has("#match-player-score-#{p2.id} .hero-lock-closed-micro")
      |> assert_has(~s|section#match-keyboard[data-disabled="true"]|)
      |> assert_has("#match-keyboard [data-keyboard-phone-wait]", text: "Você está fora")
      |> press("body", "i")
      |> assert_has("#match-player-score-#{p2.id}", text: "20 pts")

    # Player 1 confirms I was not guessed by Player 2
    _ = assert_has(p1_session, ~s|#match-keyboard button[data-letter="I"]:not([disabled])|)

    # Player 2 returns to the room list through the header's back link (phone)
    p2_session
    |> click("#match-back-to-rooms")
    |> assert_path(~p"/")
    |> assert_has("#rooms-live-status", text: "Ao vivo")
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "all-out ends match", %{conn: conn} = context do
    %{game: game, p1: p1, p2: p2} =
      stage_elimination_match(misses: ~w(z x b d f g h j k m))

    p1_session =
      conn
      |> log_in(p1)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")

    p2_session =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> log_in(p2)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")

    # Player 2 eliminated -> Player 1 takes 6th miss -> both get the Todo mundo caiu! sheet
    p2_session =
      p2_session
      |> click(~s|#match-keyboard button[data-letter="N"]|)
      |> assert_has("#match-eliminated-stage")

    p1_session =
      p1_session
      |> assert_has("h1#match-turn-heading", text: "Sua vez, bruno!")
      |> click(~s|#match-keyboard button[data-letter="P"]|)

    for session <- [p1_session, p2_session] do
      session
      |> refute_has("#match-eliminated-stage")
      |> refute_has("#match-keyboard")
      |> assert_has("#match-all-out-stage h2#all-out-heading", text: "Todo mundo caiu!")
      |> assert_has("#all-out-subtitle", text: "lia termina na frente com 20 pontos.")
      |> assert_has("#all-out-continue-button", text: "Ver placar final")
    end

    # Player 1 had no sheet open: focus lands on the one action, closing returns it to the heading
    p1_session
    |> assert_has("#all-out-continue-button:focus")
    |> click_button("#all-out-continue-button", "Ver placar final")
    |> refute_has("#match-all-out-stage")
    |> assert_has("#match-results-heading:focus")
    |> assert_has("h1#match-results-heading", text: "Todo mundo caiu!")
    |> assert_has("#match-all-out-summary", text: "lia termina na frente com 20 pontos.")
    |> click("a#results-back-to-rooms")
    |> assert_path(~p"/")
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
  test "elimination sheet fits with tappable CTAs at 320px", %{conn: conn} do
    assert_phone_elimination_layout(conn, 320)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "elimination sheet fits with tappable CTAs at 375px", %{conn: conn} do
    assert_phone_elimination_layout(conn, 375)
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "all-out sheet and results fit unclipped at 320px", %{conn: conn} = context do
    assert_phone_all_out_layout(conn, context, 320,
      guest_username: "WWWWWWWWWWWWWWWWWWWW",
      guest_score_letters: ~w(v)
    )
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "all-out sheet and results fit unclipped at 375px", %{conn: conn} = context do
    assert_phone_all_out_layout(conn, context, 375)
  end

  defp assert_phone_all_out_layout(conn, context, width, opts \\ []) do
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

    _p1_session =
      context
      |> second_session(%{browser_context_opts: [viewport: %{width: 1280, height: 800}]})
      |> log_in(p1)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> click(~s|#match-keyboard button[data-letter="U"]|)

    p2_session =
      p2_session
      |> assert_has("#match-all-out-stage")
      |> assert_has("#all-out-subtitle", text: expected_sentence)
      |> refute_has("#match-eliminated-stage")
      |> evaluate(
        """
        async () => {
          const finite = document.getAnimations().filter((a) => a.effect.getComputedTiming().iterations !== Infinity);
          await Promise.all(finite.map((a) => a.finished.catch(() => {})));
          const panel = document.querySelector('#match-all-out-stage-container');
          const btn = document.querySelector('#all-out-continue-button');
          return {
            innerWidth: window.innerWidth,
            docScrollWidth: document.documentElement.scrollWidth,
            panelClientWidth: panel.clientWidth,
            panelScrollWidth: panel.scrollWidth,
            panelRight: Math.round(panel.getBoundingClientRect().right),
            btnHeight: Math.round(btn.getBoundingClientRect().height),
            btnRight: Math.round(btn.getBoundingClientRect().right)
          };
        }
        """,
        [is_function: true],
        fn m ->
          assert m["innerWidth"] == width

          assert m["docScrollWidth"] <= width,
                 "all-out sheet overflow at #{width}px: #{inspect(m)}"

          assert m["panelScrollWidth"] <= m["panelClientWidth"],
                 "all-out sheet container overflow at #{width}px: #{inspect(m)}"

          assert m["panelRight"] <= width + 1, "panel clipped at #{width}px: #{inspect(m)}"
          assert m["btnHeight"] >= 44, "CTA < 44px at #{width}px: #{inspect(m)}"
          assert m["btnRight"] <= width + 1, "CTA clipped at #{width}px: #{inspect(m)}"
        end
      )

    p2_session
    |> click_button("#all-out-continue-button", "Ver placar final")
    |> refute_has("#match-all-out-stage")
    |> assert_has("h1#match-results-heading", text: "Todo mundo caiu!")
    |> assert_has("#match-all-out-summary", text: expected_sentence)
    |> evaluate(
      """
      async () => {
        const finite = document.getAnimations().filter((a) => a.effect.getComputedTiming().iterations !== Infinity);
        await Promise.all(finite.map((a) => a.finished.catch(() => {})));
        const summary = document.querySelector('#match-all-out-summary');
        return {
          innerWidth: window.innerWidth,
          docScrollWidth: document.documentElement.scrollWidth,
          summaryClientWidth: summary.clientWidth,
          summaryScrollWidth: summary.scrollWidth
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == width
        assert m["docScrollWidth"] <= width, "ended board overflow at #{width}px: #{inspect(m)}"

        assert m["summaryScrollWidth"] <= m["summaryClientWidth"],
               "ended board summary overflow at #{width}px: #{inspect(m)}"
      end
    )
  end

  defp assert_phone_elimination_layout(conn, width) do
    # Letters not in "desenvolvimentista": b c f g h j k p q r u w x y z
    %{game: game, p2: p2} =
      stage_elimination_match(
        word_1: "desenvolvimentista",
        room_name: "Supercalifragilisticoespialidosoincrivelsala",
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
      |> evaluate(
        """
        async () => {
          const finite = document.getAnimations().filter((a) => a.effect.getComputedTiming().iterations !== Infinity);
            await Promise.all(finite.map((a) => a.finished.catch(() => {})));
          const panel = document.querySelector('#match-eliminated-stage-container');
          const rope = document.querySelector('#eliminated-rope');
          const btn = document.querySelector('#eliminated-watch-button');
          const link = document.querySelector('#eliminated-leave-link');
          return {
            innerWidth: window.innerWidth,
            docScrollWidth: document.documentElement.scrollWidth,
            panelRight: Math.round(panel.getBoundingClientRect().right),
            ropeRight: Math.round(rope.getBoundingClientRect().right),
            btnHeight: Math.round(btn.getBoundingClientRect().height),
            linkHeight: Math.round(link.getBoundingClientRect().height)
          };
        }
        """,
        [is_function: true],
        fn m ->
          assert m["innerWidth"] == width
          assert m["docScrollWidth"] <= width, "sheet overflow at #{width}px: #{inspect(m)}"
          assert m["panelRight"] <= width + 1, "panel clipped at #{width}px: #{inspect(m)}"
          assert m["ropeRight"] <= width + 1, "rope clipped at #{width}px: #{inspect(m)}"
          assert m["btnHeight"] >= 44, "CTA < 44px at #{width}px: #{inspect(m)}"
          assert m["linkHeight"] >= 44, "leave link < 44px at #{width}px: #{inspect(m)}"
        end
      )

    # After dismissing, the watching board (18-letter word, long room name, locked card)
    # has no horizontal overflow
    session
    |> click_button("#eliminated-watch-button", "Assistir até o fim")
    |> refute_has("#match-eliminated-stage")
    |> assert_has("#match-player-score-#{p2.id} .hero-lock-closed-micro")
    |> evaluate(
      """
      () => ({
        innerWidth: window.innerWidth,
        docScrollWidth: document.documentElement.scrollWidth
      })
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == width
        assert m["docScrollWidth"] <= width, "watching overflow at #{width}px: #{inspect(m)}"
      end
    )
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
