defmodule ForkaWeb.E2E.MatchResultsTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]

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

    for l <- word_1_letters ++ ~w(v e n t o n u v e m c e),
        do: :ok = Games.guess(guest_scope, game.id, l)

    %{game: game, p1: guest, p2: owner, p1_scope: guest_scope, p2_scope: owner_scope}
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "MAX-34: final standings journey", %{conn: conn} = context do
    %{game: game, p1: p1, p2: p2} = stage_final_word_match()

    p1_session =
      conn
      |> log_in(p1)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-word-progress", text: "Palavra 4 de 4")

    p2_session =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> log_in(p2)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-word-progress", text: "Palavra 4 de 4")

    # Player 1 guesses final letter ("U") -> both see final-word sheet, then identical standings
    p1_session = click(p1_session, ~s|#match-keyboard button[data-letter="U"]|)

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
  test "MAX-34: results 320px", %{conn: conn} do
    assert_results_layout(conn, 320)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "MAX-34: results 375px", %{conn: conn} do
    assert_results_layout(conn, 375)
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "MAX-34: results 1280px", %{conn: conn} do
    assert_results_layout(conn, 1280)
  end

  defp assert_results_layout(conn, width) do
    long_name = "WWWWWWWWWWWWWWWWWWWW"

    %{game: game, p1: p1, p1_scope: p1_scope} =
      stage_final_word_match(
        word_1: "desenvolvimentista",
        p1_name: long_name,
        room_name: "Supercalifragilisticoespialidosoincrivelsala"
      )

    :ok = Games.guess(p1_scope, game.id, "u")

    conn
    |> log_in(p1)
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-results")
    |> assert_has("#results-standing-#{p1.id}", text: long_name)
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
end
