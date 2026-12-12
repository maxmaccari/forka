defmodule ForkaWeb.E2E.MatchResultsTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]
  import Forka.WorstCaseContent, only: [assert_pt_br: 1, long_username: 1]
  import ForkaWeb.E2E.NoSideScroll

  alias Forka.Games
  alias Forka.Scope

  defp stage_final_word_match(opts \\ []) do
    word_1 = Keyword.get(opts, :word_1, "lição")
    p1_name = Keyword.get(opts, :p1_name, "bruno")
    p2_name = Keyword.get(opts, :p2_name, "lia")
    room_name = Keyword.get(opts, :room_name, "Noite de palavras")

    owner = insert(:player, username: p2_name)
    guest = insert(:player, username: p1_name)
    cat = insert(:category, name: "Escola", language: "pt")

    words = [word_1, "vento", "nuvem", "céu"]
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

    # Complete word 1 (all distinct letters), word 2 ("vento"), word 3 ("nuvem"),
    # leaving word 4 ("céu") one letter ("u") from complete
    word_1_letters =
      word_1
      |> :unicode.characters_to_nfd_binary()
      |> String.replace(~r/\p{Mn}/u, "")
      |> String.downcase()
      |> String.graphemes()
      |> Enum.filter(&(&1 =~ ~r/^[a-z]$/))
      |> Enum.uniq()

    for {scope, l} <-
          Enum.map(word_1_letters, &{guest_scope, &1}) ++
            [{owner_scope, "z"} | Enum.map(~w(v e n t o), &{guest_scope, &1})] ++
            Enum.map(~w(n u v e m), &{guest_scope, &1}) ++
            [{owner_scope, "z"} | Enum.map(~w(c e), &{guest_scope, &1})],
        do: :ok = Games.guess(scope, game.id, l)

    %{game: game, p1: guest, p2: owner, p1_scope: guest_scope, p2_scope: owner_scope}
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "final standings match in both browsers and survive reload", %{conn: conn} = context do
    %{game: game, p1: p1, p2: p2} = stage_final_word_match()

    p1_session =
      conn
      |> log_in(p1)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-word-progress", text: "Palavra 4 de 4")

    p2_session =
      context
      |> second_session(%{browser_context_opts: [viewport: %{width: 1280, height: 800}]})
      |> log_in(p2)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-word-progress", text: "Palavra 4 de 4")
      |> click("button[data-theme-toggle]")
      |> click("button[data-theme-toggle]")
      |> assert_has("html[data-theme='dark']")
      |> assert_has(~s|button[data-theme-toggle][aria-label="Tema: escuro. Trocar tema"]|)
      |> assert_has("button[data-theme-toggle] [data-theme-icon='dark']")
      |> refute_has("button[data-theme-toggle] [data-theme-icon='system']")
      |> refute_has("button[data-theme-toggle] [data-theme-icon='light']")

    # Player 1 guesses final letter ("U") -> both see final-word sheet, then identical standings
    p1_session = click(p1_session, ~s|#match-keyboard button[data-letter="U"]|)

    [p1_session, p2_session] =
      for session <- [p1_session, p2_session] do
        session
        |> assert_has("#match-word-complete-stage")
        |> click_button("#word-complete-continue-button", "Ver placar final")
        |> refute_has("#match-word-complete-stage")
        |> assert_has("#match-results")
        |> assert_has("#match-results-heading:focus")
        |> assert_has("#results-podium")
        |> assert_has("#results-standing-#{p1.id}[data-rank='1']", text: "bruno")
        |> assert_has("#results-standing-#{p2.id}[data-rank='2']", text: "lia")
        |> assert_has("#results-words-list", text: "LIÇÃO")
        |> assert_has("#results-words-list", text: "CÉU")
        |> assert_has("a#results-back-to-rooms", text: "Ver outras salas")
      end

    p2_session
    |> assert_has("html[data-theme='dark']")
    |> assert_has(
      ~s|header[data-player-header] button[data-theme-toggle][aria-label="Tema: escuro. Trocar tema"]|
    )
    |> assert_has("header[data-player-header] button[data-theme-toggle] [data-theme-icon='dark']")
    |> refute_has(
      "header[data-player-header] button[data-theme-toggle] [data-theme-icon='system']"
    )
    |> refute_has(
      "header[data-player-header] button[data-theme-toggle] [data-theme-icon='light']"
    )

    # Reloading preserves identical standings from server state without replaying Cura
    p2_session
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> refute_has("#match-word-complete-stage")
    |> assert_has("#match-results")
    |> assert_has("#results-standing-#{p1.id}[data-rank='1']", text: "bruno")
    |> assert_has("#results-standing-#{p2.id}[data-rank='2']", text: "lia")
    |> click("a#results-back-to-rooms")
    |> assert_path(~p"/")
    |> assert_has("#rooms-live-status", text: "Ao vivo")

    _ = p1_session
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "results fit and back link usable at 320px", %{conn: conn} do
    assert_results_layout(conn, 320)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "results fit and back link usable at 375px", %{conn: conn} do
    assert_results_layout(conn, 375)
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "results fit and back link usable at 1280px", %{conn: conn} do
    assert_results_layout(conn, 1280)
  end

  defp assert_results_layout(conn, width) do
    long_name = "WWWWWWWWWWWWWWWWWWWW"
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: long_name)
    cat = insert(:category, name: "Escola", language: "pt")

    words = ["desenvolvimentista", "vento", "nuvem", "céu"]
    for text <- words, do: insert(:word, text: text, category: cat, hint: "Dica secreta")

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Supercalifragilisticoespialidosoincrivelsala",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    owner_scope = Scope.for_player(owner)
    guest_scope = Scope.for_player(guest)
    {:ok, :joined} = Games.join_room(guest_scope, game.id)
    fix_match_draw(player_order: [owner.id, guest.id], word_order: words)
    :ok = Games.start_game(owner_scope, game.id)

    for l <- ~w(d e s n v o l i m t a), do: :ok = Games.guess(owner_scope, game.id, l)
    :ok = Games.give_up_game(owner_scope, game.id)
    for l <- ~w(v e n t o n u v e m c e u), do: :ok = Games.guess(guest_scope, game.id, l)

    conn
    |> log_in(guest)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-results")
    |> assert_has("#results-standing-#{guest.id}", text: long_name)
    |> assert_has("#results-standing-#{owner.id}", text: "1 palavra fechada")
    |> assert_has("#results-standing-#{owner.id}",
      text: "Desistiu na palavra 2 · pontos travados"
    )
    |> assert_has("#results-words-list", text: "DESENVOLVIMENTISTA")
    |> assert_has("a#results-back-to-rooms", text: "Ver outras salas")
    |> evaluate(
      """
      async () => {
        const finite = document.getAnimations().filter((a) => a.effect.getComputedTiming().iterations !== Infinity);
        await Promise.all(finite.map((a) => a.finished.catch(() => {})));
        const back = document.querySelector('a#results-back-to-rooms');
        const backRect = back.getBoundingClientRect();
        return {
          innerWidth: window.innerWidth,
          docScrollWidth: document.documentElement.scrollWidth,
          backHeight: Math.round(backRect.height),
          backRight: Math.round(backRect.right)
        };
      }
      """,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == width
        assert m["docScrollWidth"] <= width, "results overflow at #{width}px: #{inspect(m)}"
        assert m["backHeight"] >= 44, "back button < 44px at #{width}px: #{inspect(m)}"
        assert m["backRight"] <= width + 1, "back button clipped at #{width}px: #{inspect(m)}"
      end
    )
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "phase 2 results fit without side scroll on phone", %{conn: conn} do
    long_name = long_username(0)
    owner = insert(:player, username: long_name)
    guest = insert(:player, username: long_username(1))
    cat = insert(:category, name: "Escola", language: "pt")

    words = ["sol", "mar", "lua", "céu"]
    for text <- words, do: insert(:word, text: text, category: cat, hint: "Dica secreta")

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Supercalifragilisticoespialidosoincrivelsala",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    owner_scope = Scope.for_player(owner)
    guest_scope = Scope.for_player(guest)
    {:ok, :joined} = Games.join_room(guest_scope, game.id)
    fix_match_draw(player_order: [owner.id, guest.id], word_order: words)
    :ok = Games.start_game(owner_scope, game.id)

    # Owner sits out word 1 ("sol") -> guest closes word 1, 2, 3, 4 -> :finished
    for {scope, l} <- [
          {owner_scope, "b"},
          {guest_scope, "c"},
          {owner_scope, "d"},
          {guest_scope, "f"},
          {owner_scope, "g"},
          {guest_scope, "h"},
          {owner_scope, "j"},
          {guest_scope, "k"},
          {owner_scope, "m"},
          {guest_scope, "n"},
          {owner_scope, "p"}
        ],
        do: :ok = Games.guess(scope, game.id, l)

    for {scope, l} <-
          Enum.map(~w(s o l m a r), &{guest_scope, &1}) ++
            [{owner_scope, "z"} | Enum.map(~w(l u a c e u), &{guest_scope, &1})],
        do: :ok = Games.guess(scope, game.id, l)

    conn
    |> log_in(owner)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-results")
    |> assert_has("#results-standing-#{owner.id}",
      text: "Nenhuma palavra fechada · ficou fora de 1 palavra"
    )
    |> refute_has("#results-standing-#{owner.id} .hero-lock-closed-micro")
    |> assert_has("#results-standing-#{guest.id}",
      text: "4 palavras fechadas · 12 letras certas"
    )
    |> assert_pt_br()
    |> assert_no_side_scroll(screen: "phase 2 results", widths: [320, 375])
  end
end
