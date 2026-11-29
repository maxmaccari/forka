defmodule ForkaWeb.E2E.MatchStartDrawTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]

  alias Forka.Games
  alias Forka.Scope

  test "MAX-25: two browsers draw order then first word", %{conn: conn} = context do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- ~w(guarda-chuva vento nuvem trovão), do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)

    fix_match_draw(
      player_order: [guest.id, owner.id],
      word_order: ["guarda-chuva", "vento", "nuvem", "trovão"]
    )

    owner_session =
      conn
      |> log_in(owner)
      |> visit_lobby(game.id, "Noite de palavras")
      |> assert_has("#start-match-button", text: "Começar partida")
      |> assert_has("#start-match-caption", text: "A ordem é sorteada quando você começar.")

    guest_session =
      context
      |> second_session()
      |> log_in(guest)
      |> visit_lobby(game.id, "Noite de palavras")
      |> refute_has("#start-match-button")
      |> assert_has("#room-waiting-status", text: "Esperando lia começar")

    # Owner starts the Match -> both browsers show the same draw order
    owner_session =
      owner_session
      |> click_button("#start-match-button", "Começar partida")
      |> assert_path(~p"/rooms/#{game.id}/match")
      |> assert_has("#match-draw-stage")
      |> assert_has("#match-draw-heading", text: "Sorteando a ordem")
      |> assert_has("#match-draw-slot-1", text: "bruno")
      |> assert_has("#match-draw-slot-2", text: "lia")
      |> assert_has("#match-draw-slot-2", text: "você")

    guest_session =
      guest_session
      |> assert_path(~p"/rooms/#{game.id}/match")
      |> assert_has("#match-draw-stage")
      |> assert_has("#match-draw-heading", text: "Sorteando a ordem")
      |> assert_has("#match-draw-slot-1", text: "bruno")
      |> assert_has("#match-draw-slot-1", text: "você")
      |> assert_has("#match-draw-slot-2", text: "lia")

    # Owner advances on their own; guest stays on draw until clicking Bora jogar!
    owner_session =
      owner_session
      |> click_button("#draw-continue-button", "Bora jogar!")
      |> refute_has("#match-draw-stage")
      |> assert_has("#match-stage-card")
      |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
      |> assert_has("#match-turn-heading", text: "Vez de bruno")
      |> assert_has("#match-word-category", text: "Clima")
      |> assert_has("#match-word-length", text: "11 letras")
      |> assert_has("#match-word-tiles", text: "-")
      |> refute_has("#match-stage-card", text: "GUARDA")
      |> assert_has(~s|#match-player-#{guest.id}[data-turn-position="1"]|, text: "Na vez")
      |> assert_has(~s|#match-player-#{owner.id}[data-turn-position="2"]|, text: "lia")

    guest_session
    |> assert_has("#match-draw-stage")
    |> click_button("#draw-continue-button", "Bora jogar!")
    |> refute_has("#match-draw-stage")
    |> assert_has("#match-stage-card")
    |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
    |> assert_has("#match-turn-heading", text: "Sua vez, bruno!")
    |> assert_has("#match-word-category", text: "Clima")
    |> assert_has("#match-word-length", text: "11 letras")
    |> assert_has("#match-word-tiles", text: "-")
    |> refute_has("#match-stage-card", text: "GUARDA")
    |> assert_has(~s|#match-player-#{guest.id}[data-turn-position="1"]|, text: "Na vez")
    |> assert_has(~s|#match-player-#{owner.id}[data-turn-position="2"]|, text: "lia")

    # Reloading /rooms/:id/match or revisiting /rooms/:id never replays the draw
    owner_session
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> refute_has("#match-draw-stage")
    |> assert_has("#match-stage-card")
    |> assert_has("#match-turn-heading", text: "Vez de bruno")
    |> visit(~p"/rooms/#{game.id}")
    |> assert_path(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> refute_has("#match-draw-stage")
    |> assert_has("#match-stage-card")
  end

  test "F-01: six-player draw keeps all seats visible from first paint while Bora jogar! is enabled",
       %{conn: conn} do
    owner = insert(:player, username: "lia")
    guests = for i <- 1..5, do: insert(:player, username: "jog#{i}")
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- ~w(alfa bravo charlie delta eco foxtrot golfe hotel india juliet kilo lima) do
      insert(:word, text: text, category: cat)
    end

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Sala Seis",
        max_players: 6,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    for guest <- guests do
      {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    end

    fix_match_draw(player_order: [owner.id | Enum.map(guests, & &1.id)])

    conn
    |> log_in(owner)
    |> visit_lobby(game.id, "Sala Seis")
    |> click_button("#start-match-button", "Começar partida")
    |> assert_path(~p"/rooms/#{game.id}/match")
    |> assert_has("#match-draw-stage")
    |> assert_has("#draw-continue-button:not([disabled])")
    |> evaluate(
      """
      () => Array.from(document.querySelectorAll('#match-draw-order > li')).map((el) => {
        const s = getComputedStyle(el);
        return { id: el.id, opacity: s.opacity, visibility: s.visibility, anim: s.animationName };
      })
      """,
      [is_function: true],
      fn slots ->
        assert length(slots) == 6

        for slot <- slots do
          assert slot["opacity"] == "1",
                 "expected #{slot["id"]} visible from first paint, got #{inspect(slot)}"

          assert slot["visibility"] == "visible"
          assert slot["anim"] == "forka-draw-rise"
        end
      end
    )
  end

  @tag browser_context_opts: [reduced_motion: "reduce"]
  test "F-01 & F-03: reduced motion disables draw animation and keeps six slots visible",
       %{conn: conn} do
    owner = insert(:player, username: "lia")
    guests = for i <- 1..5, do: insert(:player, username: "jog#{i}")
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- ~w(alfa bravo charlie delta eco foxtrot golfe hotel india juliet kilo lima) do
      insert(:word, text: text, category: cat)
    end

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Sala Reduzida",
        max_players: 6,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    for guest <- guests do
      {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    end

    fix_match_draw(player_order: [owner.id | Enum.map(guests, & &1.id)])

    conn
    |> log_in(owner)
    |> visit_lobby(game.id, "Sala Reduzida")
    |> click_button("#start-match-button", "Começar partida")
    |> assert_path(~p"/rooms/#{game.id}/match")
    |> assert_has("#match-draw-stage")
    |> evaluate(
      """
      () => Array.from(document.querySelectorAll('#match-draw-order > li')).map((el) => {
        const s = getComputedStyle(el);
        return { id: el.id, opacity: s.opacity, anim: s.animationName, delay: s.animationDelay };
      })
      """,
      [is_function: true],
      fn slots ->
        assert length(slots) == 6

        for slot <- slots do
          assert slot["opacity"] == "1"
          assert slot["anim"] == "none"
          assert slot["delay"] == "0s"
        end
      end
    )
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "F-02: first word with 11 tiles and hyphen does not overflow at 375px", %{conn: conn} do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- ~w(super-herói vento nuvem trovão), do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)

    fix_match_draw(
      player_order: [guest.id, owner.id],
      word_order: ["super-herói", "vento", "nuvem", "trovão"]
    )

    :ok = Games.start_game(Scope.for_player(owner), game.id)

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-stage-card")
    |> assert_has("#match-word-tiles")
    |> evaluate(
      """
      () => {
        const doc = document.documentElement;
        const section = document.querySelector('#match-first-word');
        const tiles = document.querySelector('#match-word-tiles');
        const row = tiles.querySelector('div[aria-hidden="true"] > div');
        const tileRect = tiles.getBoundingClientRect();
        const sectionRect = section.getBoundingClientRect();
        const rowRect = row.getBoundingClientRect();
        return {
          innerWidth: window.innerWidth,
          docScrollWidth: doc.scrollWidth,
          tileLeft: Math.round(tileRect.left),
          tileRight: Math.round(tileRect.right),
          sectionLeft: Math.round(sectionRect.left),
          sectionRight: Math.round(sectionRect.right),
          rowScrollWidth: row.scrollWidth,
          rowClientWidth: row.clientWidth,
          rowRight: Math.round(rowRect.right)
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == 375

        assert m["docScrollWidth"] <= m["innerWidth"],
               "expected no horizontal page overflow at 375px, got #{inspect(m)}"

        assert m["tileLeft"] >= 0 and m["tileRight"] <= m["innerWidth"],
               "expected tiles inside 375px viewport, got #{inspect(m)}"

        assert m["rowRight"] <= m["sectionRight"],
               "expected tile row inside section, got #{inspect(m)}"

        assert m["rowScrollWidth"] <= m["rowClientWidth"],
               "expected all 11 tiles visible without horizontal clipping, got #{inspect(m)}"
      end
    )
  end

  defp visit_lobby(session, game_id, room_name) do
    session
    |> visit(~p"/rooms/#{game_id}")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("h1", text: room_name)
  end
end
