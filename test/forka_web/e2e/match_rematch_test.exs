defmodule ForkaWeb.E2E.MatchRematchTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]

  alias Forka.Games
  alias Forka.Games.GameServer
  alias Forka.Scope

  defp stage_ended_match(opts \\ []) do
    owner_name = Keyword.get(opts, :owner_name, "lia")
    guest_name = Keyword.get(opts, :guest_name, "bruno")
    room_name = Keyword.get(opts, :room_name, "Noite de palavras")

    owner = insert(:player, username: owner_name)
    guest = insert(:player, username: guest_name)
    cat = insert(:category, name: "Escola", language: "pt")

    words = ["lição", "vento", "nuvem", "céu"]
    for text <- words, do: insert(:word, text: text, category: cat, hint: "Dica secreta")

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: room_name,
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    owner_scope = Scope.for_player(owner)
    guest_scope = Scope.for_player(guest)
    {:ok, :joined} = Games.join_room(guest_scope, game.id)
    fix_match_draw(player_order: [guest.id, owner.id], word_order: words)
    :ok = Games.start_game(owner_scope, game.id)

    # Guest scores and completes all 4 words; owner misses once so ropes/scores are non-initial
    :ok = Games.guess(guest_scope, game.id, "z")
    :ok = Games.guess(owner_scope, game.id, "x")

    for {scope, l} <-
          Enum.map(~w(l i c a o), &{guest_scope, &1}) ++
            [{owner_scope, "z"} | Enum.map(~w(v e n t o), &{guest_scope, &1})] ++
            Enum.map(~w(n u v e m), &{guest_scope, &1}) ++
            [{owner_scope, "z"} | Enum.map(~w(c e u), &{guest_scope, &1})],
        do: :ok = Games.guess(scope, game.id, l)

    %{game: game, owner: owner, guest: guest, owner_scope: owner_scope, guest_scope: guest_scope}
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "owner and guest return to the lobby together on rematch", %{conn: conn} = context do
    %{game: game, owner: owner, guest: guest} = stage_ended_match()

    owner_session =
      conn
      |> log_in(owner)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-results")
      |> assert_has("button#results-rematch-button", text: "Jogar de novo")
      |> assert_has("a#results-back-to-rooms", text: "Ver outras salas")
      |> assert_has("#results-rematch-note", text: "pontos e cordas zerados")

    guest_session =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> log_in(guest)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-results")
      |> assert_has("#results-waiting-status", text: "Esperando lia reiniciar a sala")
      |> assert_has("a#results-back-to-rooms", text: "Ver outras salas")
      |> refute_has("#results-rematch-button")

    # Owner clicks Jogar de novo -> both browsers arrive in the lobby with no reload
    owner_session =
      owner_session
      |> click_button("#results-rematch-button", "Jogar de novo")
      |> assert_path(~p"/rooms/#{game.id}")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#start-match-button")

    guest_session =
      guest_session
      |> assert_path(~p"/rooms/#{game.id}")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#room-waiting-status", text: "Esperando lia começar")

    # Server state has scores and ropes reset
    summary = GameServer.get_game(game.id)
    assert summary.game_status == :lobby

    Enum.each(summary.players, fn {_pos, gp} ->
      assert gp.score == 0
      assert gp.lives == 6
      assert gp.status == :alive
    end)

    # Starting Match 2 displays 0 pts and 6 de 6 ropes on both browsers
    fix_match_draw(
      player_order: [owner.id, guest.id],
      word_order: ["céu", "vento", "nuvem", "lição"]
    )

    owner_session
    |> click_button("#start-match-button", "Começar partida")
    |> assert_path(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> click_button("#draw-continue-button", "Bora jogar!")
    |> assert_has("#match-player-score-#{owner.id}", text: "0 pts")
    |> assert_has("#match-player-score-#{guest.id}", text: "0 pts")
    |> assert_has("#match-viewer-rope", text: "6 de 6")

    guest_session
    |> assert_path(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> click_button("#draw-continue-button", "Bora jogar!")
    |> assert_has("#match-player-score-#{owner.id}", text: "0 pts")
    |> assert_has("#match-player-score-#{guest.id}", text: "0 pts")
    |> assert_has("#match-viewer-rope", text: "6 de 6")
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "a guest who left results returns from the room pin", %{conn: conn} = context do
    %{game: game, owner: owner, guest: guest} = stage_ended_match()

    owner_session =
      conn
      |> log_in(owner)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("button#results-rematch-button", text: "Jogar de novo")

    guest_session =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> log_in(guest)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> click("a#results-back-to-rooms")
      |> assert_path(~p"/")
      |> assert_has("[data-phx-main].phx-connected")
      # F-02: the Room stays pinned while the owner has not restarted, with no way in yet
      |> assert_has("#seat-card #seat-card-room", text: "Noite de palavras")
      |> assert_has("#seat-card-waiting", text: "Esperando lia reiniciar a sala")
      |> refute_has("#seat-card-return")

    owner_session
    |> click_button("#results-rematch-button", "Jogar de novo")
    |> assert_path(~p"/rooms/#{game.id}")

    # The same pin leads to the lobby live, and the guest returns from there
    guest_session
    |> assert_has("#seat-card #seat-card-room", text: "Noite de palavras")
    |> refute_has("#seat-card-waiting")
    |> click("a#seat-card-return")
    |> assert_path(~p"/rooms/#{game.id}")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#room-waiting-status", text: "Esperando lia começar")
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "rematch buttons and waiting status fit at 320px", %{conn: conn} = context do
    assert_rematch_layout(conn, context, 320)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "rematch buttons and waiting status fit at 375px", %{conn: conn} = context do
    assert_rematch_layout(conn, context, 375)
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "rematch buttons and waiting status fit at 1280px", %{conn: conn} = context do
    assert_rematch_layout(conn, context, 1280)
  end

  defp assert_rematch_layout(conn, context, width) do
    long_owner = "WWWWWWWWWWWWWWWWWWWW"
    long_room = "Supercalifragilisticexpialidocious"

    %{game: game, owner: owner, guest: guest} =
      stage_ended_match(
        owner_name: long_owner,
        guest_name: long_owner <> "X",
        room_name: long_room
      )

    # Owner view: Jogar de novo + Ver outras salas fit cleanly, stay single-line, and keep >= 44px touch targets
    conn
    |> log_in(owner)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("button#results-rematch-button", text: "Jogar de novo")
    |> evaluate(
      """
      async () => {
        await document.fonts.ready;
        const finite = document.getAnimations().filter((a) => a.effect.getComputedTiming().iterations !== Infinity);
        await Promise.all(finite.map((a) => a.finished.catch(() => {})));
        const lineCount = (el) => {
          const range = document.createRange();
          range.selectNodeContents(el);
          return new Set(
            Array.from(range.getClientRects())
              .filter((r) => r.width > 0)
              .map((r) => Math.round(r.top))
          ).size;
        };
        const rematchEl = document.querySelector('button#results-rematch-button');
        const backEl = document.querySelector('a#results-back-to-rooms');
        const rematch = rematchEl.getBoundingClientRect();
        const back = backEl.getBoundingClientRect();
        return {
          innerWidth: window.innerWidth,
          docScrollWidth: document.documentElement.scrollWidth,
          rematchHeight: Math.round(rematch.height),
          rematchRight: Math.round(rematch.right),
          rematchLines: lineCount(rematchEl),
          backHeight: Math.round(back.height),
          backRight: Math.round(back.right),
          backLines: lineCount(backEl),
          backFirst: Boolean(backEl.compareDocumentPosition(rematchEl) & Node.DOCUMENT_POSITION_FOLLOWING)
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == width
        assert m["docScrollWidth"] <= width, "owner overflow at #{width}px: #{inspect(m)}"

        assert m["rematchHeight"] >= 44 and m["rematchHeight"] < 60,
               "rematch btn height out of single-line range at #{width}px: #{inspect(m)}"

        assert m["rematchLines"] == 1, "rematch btn wrapped at #{width}px: #{inspect(m)}"
        assert m["rematchRight"] <= width + 1, "rematch btn clipped at #{width}px: #{inspect(m)}"

        assert m["backHeight"] >= 44 and m["backHeight"] < 60,
               "back btn height out of single-line range at #{width}px: #{inspect(m)}"

        assert m["backFirst"], "Tab order must match reading order at #{width}px: #{inspect(m)}"
        assert m["backLines"] == 1, "back btn wrapped at #{width}px: #{inspect(m)}"
        assert m["backRight"] <= width + 1, "back btn clipped at #{width}px: #{inspect(m)}"
      end
    )

    # Guest view: waiting state with 20-char owner name + link back fit cleanly
    viewport_opts =
      if width < 768,
        do: [viewport: %{width: width, height: 812}, is_mobile: true],
        else: [viewport: %{width: width, height: 800}]

    context
    |> second_session(%{browser_context_opts: viewport_opts})
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#results-waiting-status", text: "Esperando #{long_owner} reiniciar a sala")
    |> evaluate(
      """
      async () => {
        const finite = document.getAnimations().filter((a) => a.effect.getComputedTiming().iterations !== Infinity);
        await Promise.all(finite.map((a) => a.finished.catch(() => {})));
        const wait = document.querySelector('#results-waiting-status').getBoundingClientRect();
        const back = document.querySelector('a#results-back-to-rooms').getBoundingClientRect();
        return {
          innerWidth: window.innerWidth,
          docScrollWidth: document.documentElement.scrollWidth,
          waitRight: Math.round(wait.right),
          backHeight: Math.round(back.height),
          backRight: Math.round(back.right)
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == width
        assert m["docScrollWidth"] <= width, "guest overflow at #{width}px: #{inspect(m)}"
        assert m["waitRight"] <= width + 1, "waiting pill clipped at #{width}px: #{inspect(m)}"
        assert m["backHeight"] >= 44, "back link < 44px at #{width}px: #{inspect(m)}"
        assert m["backRight"] <= width + 1, "back link clipped at #{width}px: #{inspect(m)}"
      end
    )

    # Guest home: the waiting pin fits with a 21-letter name and a long one-word Room name
    |> visit(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#seat-card-waiting")
    |> evaluate(
      """
      () => {
        const pin = document.querySelector('#seat-card').getBoundingClientRect();
        return {
          innerWidth: window.innerWidth,
          docScrollWidth: document.documentElement.scrollWidth,
          pinRight: Math.round(pin.right)
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["docScrollWidth"] <= width, "home overflow at #{width}px: #{inspect(m)}"
        assert m["pinRight"] <= width + 1, "waiting pin clipped at #{width}px: #{inspect(m)}"
      end
    )
  end
end
