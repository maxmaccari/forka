defmodule ForkaWeb.E2E.MatchRopeRestoreTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox)
  # because rooms run under `Forka.GamesSupervisor` and fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Ecto.Query, only: [from: 2]
  import Forka.TestHelpers, only: [fix_match_draw: 1]
  import Forka.WorstCaseContent, only: [assert_pt_br: 1, stage_started_match: 1]
  import ForkaWeb.E2E.NoSideScroll

  alias Forka.Games
  alias Forka.Games.GameServer
  alias Forka.Games.Schemas.GameWord
  alias Forka.Repo
  alias Forka.Scope
  alias ForkaWeb.E2E.MatchBoard

  @words ~w(casa vento nuvem trovão)

  # Player 1 is lia, on the phone; player 2 is bruno, who opens word 1, so lia opens word 2.
  @tag browser_context_opts: [viewport: %{width: 1280, height: 800}]
  test "tries come back", %{conn: conn} = context do
    lia = insert(:player, username: "lia")
    bruno = insert(:player, username: "bruno")
    cat = insert(:category, name: "Lugares", language: "pt")
    for text <- @words, do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(lia.id, %{
        name: "Sala Volta",
        max_players: 2,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(bruno), game.id)
    fix_match_draw(player_order: [bruno.id, lia.id], word_order: @words)
    :ok = Games.start_game(Scope.for_player(lia), game.id)
    # Start satisfies the two-words-per-player draw rule; trim the saved match to the
    # two-word journey (MAX-80) before either browser opens it.
    trim_to_two_words!(game)

    phone_opts = %{
      browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
    }

    sessions = %{
      "bruno" => conn |> log_in(bruno) |> open_match(game, 2),
      "lia" => context |> second_session(phone_opts) |> log_in(lia) |> open_match(game, 2)
    }

    # lia misses X, K and Y and finds the two A's; bruno misses Z, W and V
    sessions =
      Enum.reduce(
        [{"bruno", "Z"}, {"lia", "X"}, {"bruno", "W"}, {"lia", "K"}, {"bruno", "V"}] ++
          [{"lia", "A"}, {"lia", "Y"}, {"bruno", "C"}],
        sessions,
        fn {name, letter}, sessions -> guess(sessions, name, letter) end
      )

    sessions =
      MatchBoard.assert_same(sessions, {~s|#match-keyboard [aria-label^="C,"]|, []}, %{
        "players" => [[bruno.id, 10, 3], [lia.id, 20, 3]]
      })

    # bruno closes the word: the new ropes show on both screens before the next word starts
    sessions = guess(sessions, "bruno", "S")

    sessions =
      MatchBoard.assert_same(sessions, {"#match-word-complete-stage", []}, %{
        "players" => [[bruno.id, 60, 6], [lia.id, 20, 4]]
      })

    assert_has(sessions["lia"], "#word-complete-tries-restored",
      text: "Você recuperou 1 tentativa.",
      exact: true
    )

    refute_has(sessions["bruno"], "#word-complete-tries-restored")

    sessions =
      Map.new(sessions, fn {name, session} ->
        {name, click_button(session, "#word-complete-continue-button", "Próxima palavra")}
      end)

    refute_has(sessions["lia"], "#match-word-complete-stage")

    sessions["lia"]
    |> assert_has("#match-word-progress", text: "Palavra 2 de 2")
    |> assert_has("h1#match-turn-heading", text: "Sua vez, lia!")
    |> assert_has("#match-viewer-rope", text: "4 de 6")
    # A fresh mount does not open the sheet or restore tries
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-viewer-rope", text: "4 de 6")
    |> refute_has("#match-word-complete-stage")

    assert_has(sessions["bruno"], "#match-viewer-rope", text: "6 de 6")
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "sheet fits 320px", %{conn: conn} do
    assert_sheet_fits(conn, 320)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "sheet fits 375px", %{conn: conn} do
    assert_sheet_fits(conn, 375)
  end

  defp trim_to_two_words!(game) do
    pid = GameServer.whereis(game.id)
    ref = Process.monitor(pid)
    :ok = DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}

    {2, nil} =
      Repo.delete_all(from w in GameWord, where: w.game_id == ^game.id and w.position >= 2)
  end

  defp open_match(session, game, total_words \\ 4) do
    session
    |> visit(~p"/rooms/#{game.id}/match")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-word-progress", text: "Palavra 1 de #{total_words}")
  end

  # Waits for the player's turn, then taps the letter on their own keyboard.
  defp guess(sessions, name, letter) do
    session =
      sessions[name]
      |> assert_has("h1#match-turn-heading", text: "Sua vez, #{name}!")
      |> click(~s|#match-keyboard button[data-letter="#{letter}"]:not([disabled])|)

    Map.put(sessions, name, session)
  end

  # Both names are 20 letters long. The viewer missed twice and found a letter; the other
  # player closes "sol" while the viewer's screen is open.
  defp assert_sheet_fits(conn, width) do
    %{game: game, owner: viewer, guests: [closer]} = stage_started_match("sol")
    viewer_scope = Scope.for_player(viewer)
    closer_scope = Scope.for_player(closer)

    for {scope, letter} <-
          [{viewer_scope, "z"}, {closer_scope, "x"}, {viewer_scope, "s"}, {viewer_scope, "w"}] ++
            [{closer_scope, "o"}],
        do: :ok = Games.guess(scope, game.id, letter)

    session = conn |> log_in(viewer) |> open_match(game)
    :ok = Games.guess(closer_scope, game.id, "l")

    session
    |> assert_has("#word-complete-tries-restored", text: "Você recuperou 1 tentativa.")
    |> assert_has("#word-complete-subtitle", text: closer.username)
    |> assert_pt_br()
    |> assert_no_side_scroll(screen: "word complete with tries back", widths: [width])
    |> evaluate(
      """
      async () => {
        const finite = document.getAnimations().filter((a) => a.effect && a.effect.getComputedTiming().iterations !== Infinity);
        await Promise.all(finite.map((a) => a.finished.catch(() => {})));
        const panel = document.querySelector('#match-word-complete-stage-container');
        const content = document.querySelector('#match-word-complete-stage-content');
        const button = document.querySelector('#word-complete-continue-button');
        const line = document.querySelector('#word-complete-tries-restored').getBoundingClientRect();
        const b = button.getBoundingClientRect();
        const hit = document.elementFromPoint(b.left + b.width / 2, b.top + b.height / 2);
        return {
          panel: [panel.scrollWidth, panel.clientWidth],
          content: [content.scrollWidth, content.clientWidth],
          line: [line.top, line.bottom],
          button: [b.top, b.bottom, b.height],
          hit: button.contains(hit),
          viewport: [window.innerWidth, window.innerHeight]
        };
      }
      """,
      [is_function: true],
      fn m ->
        [panel_scroll, panel_client] = m["panel"]
        [content_scroll, content_client] = m["content"]
        [line_top, line_bottom] = m["line"]
        [button_top, button_bottom, button_height] = m["button"]
        [viewport_width, viewport_height] = m["viewport"]

        assert viewport_width == width
        assert panel_scroll <= panel_client, "panel overflow: #{inspect(m)}"
        assert content_scroll <= content_client, "content overflow: #{inspect(m)}"
        assert line_top >= 0 and line_bottom <= button_top, "tries line hidden: #{inspect(m)}"
        assert button_height >= 44, "button under 44px: #{inspect(m)}"
        assert button_bottom <= viewport_height, "button below the screen: #{inspect(m)}"
        assert m["hit"], "button covered: #{inspect(m)}"
      end
    )
    |> click_button("#word-complete-continue-button", "Próxima palavra")
    |> refute_has("#match-word-complete-stage")
  end
end
