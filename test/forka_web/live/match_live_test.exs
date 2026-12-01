defmodule ForkaWeb.MatchLiveTest do
  use ForkaWeb.ConnCase

  import Phoenix.LiveViewTest
  import Forka.TestHelpers, only: [fix_match_draw: 1]

  alias Forka.Games
  alias Forka.Games.GameServer
  alias Forka.Scope

  defp started_room_fixture do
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

    :ok = Games.start_game(Scope.for_player(owner), game.id)

    %{game: game, owner: owner, guest: guest, category: cat}
  end

  describe "GET /rooms/:id/match" do
    test "REQ-08: redirects unauthenticated visitor to login", %{conn: conn} do
      %{game: game} = started_room_fixture()

      assert {:error, {:redirect, %{to: "/players/log_in"}}} =
               live(conn, ~p"/rooms/#{game.id}/match")
    end

    test "REQ-08: redirects signed-in non-participant to join page", %{conn: conn} do
      %{game: game} = started_room_fixture()
      outsider = insert(:player, username: "caio")

      assert {:error, {:live_redirect, %{to: redirect_to}}} =
               conn |> log_in_player(outsider) |> live(~p"/rooms/#{game.id}/match")

      assert redirect_to == ~p"/rooms/#{game.id}/join"
    end

    test "REQ-08: redirects seated participant back to lobby when match has not started", %{
      conn: conn
    } do
      owner = insert(:player, username: "lia")
      {:ok, game} = Games.create_game(owner.id, %{name: "Ainda no lobby", max_players: 4})

      assert {:error, {:live_redirect, %{to: redirect_to}}} =
               conn |> log_in_player(owner) |> live(~p"/rooms/#{game.id}/match")

      assert redirect_to == ~p"/rooms/#{game.id}"
    end

    test "AC-03 & EDGE-01: late load skips draw and renders drawn order, turn, and masked first word with no keyboard",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = started_room_fixture()

      # Direct visit to /rooms/:id/match (late load) skips draw for both players
      {:ok, guest_lv, guest_html} =
        conn |> log_in_player(guest) |> live(~p"/rooms/#{game.id}/match")

      guest_text = visible_text(guest_html)
      assert page_title(guest_lv) =~ "Noite de palavras"
      refute has_element?(guest_lv, "#match-draw-stage")
      assert has_element?(guest_lv, "#match-stage-card")
      assert has_element?(guest_lv, "#match-word-progress", "Palavra 1 de 4")
      assert has_element?(guest_lv, "#match-turn-heading", "Sua vez, bruno!")
      assert has_element?(guest_lv, "#match-word-category", "Clima")
      assert has_element?(guest_lv, "#match-word-length", "11 letras")
      assert has_element?(guest_lv, "#match-word-tiles")
      assert guest_text =~ "-"
      refute String.downcase(guest_html) =~ "guarda"
      refute String.downcase(guest_html) =~ "chuva"

      assert has_element?(
               guest_lv,
               ~s|#match-player-#{guest.id}[data-turn-position="1"][aria-current="true"]|,
               "Na vez"
             )

      assert has_element?(
               guest_lv,
               ~s|#match-player-#{owner.id}[data-turn-position="2"][aria-current="false"]|
             )

      assert has_element?(guest_lv, ~s|#match-back-to-rooms[href="/"]|)
      refute has_element?(guest_lv, ~s|[data-keyboard]|)
      refute has_element?(guest_lv, ~s|[phx-hook="GameKeyboard"]|)

      {:ok, owner_lv, owner_html} =
        build_conn() |> log_in_player(owner) |> live(~p"/rooms/#{game.id}/match")

      refute has_element?(owner_lv, "#match-draw-stage")
      assert has_element?(owner_lv, "#match-turn-heading", "Vez de bruno")
      assert has_element?(owner_lv, "#match-word-category", "Clima")
      assert has_element?(owner_lv, "#match-word-length", "11 letras")
      refute String.downcase(owner_html) =~ "guarda"
    end

    test "AC-01, AC-02 & AC-03: live start shows draw once per player, Bora jogar reveals match, reload skips draw",
         %{conn: conn} do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      cat = insert(:category, name: "Clima", language: "pt")

      for text <- ~w(guarda-chuva vento nuvem trovão),
          do: insert(:word, text: text, category: cat)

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

      owner_conn = log_in_player(conn, owner)
      guest_conn = log_in_player(build_conn(), guest)
      {:ok, owner_lobby, _} = live(owner_conn, ~p"/rooms/#{game.id}")
      {:ok, guest_lobby, _} = live(guest_conn, ~p"/rooms/#{game.id}")

      # Owner clicks Começar partida -> both land on draw with identical order
      {:ok, owner_match, _} =
        owner_lobby
        |> element("#start-match-button")
        |> render_click()
        |> follow_redirect(owner_conn, ~p"/rooms/#{game.id}/match")

      {:ok, guest_match, _} =
        follow_redirect(
          {:error,
           {:live_redirect,
            %{
              to: ~p"/rooms/#{game.id}/match",
              flash: assert_redirect(guest_lobby, ~p"/rooms/#{game.id}/match")
            }}},
          guest_conn
        )

      for lv <- [owner_match, guest_match] do
        assert has_element?(lv, "#match-draw-stage")
        assert has_element?(lv, "#match-draw-slot-1", "bruno")
        assert has_element?(lv, "#match-draw-slot-2", "lia")
        refute has_element?(lv, "#match-stage-card")
      end

      # Owner taps Bora jogar! independently -> owner sees match, guest stays on draw
      owner_match |> element("#draw-continue-button") |> render_click()
      refute has_element?(owner_match, "#match-draw-stage")
      assert has_element?(owner_match, "#match-stage-card")
      assert has_element?(owner_match, "#match-turn-heading", "Vez de bruno")
      assert has_element?(guest_match, "#match-draw-stage")

      # Guest taps Bora jogar! -> guest sees same word and own turn
      guest_match |> element("#draw-continue-button") |> render_click()
      refute has_element?(guest_match, "#match-draw-stage")
      assert has_element?(guest_match, "#match-turn-heading", "Sua vez, bruno!")
      assert has_element?(guest_match, "#match-word-category", "Clima")

      # Reload skips draw
      {:ok, reloaded_lv, _} =
        build_conn() |> log_in_player(owner) |> live(~p"/rooms/#{game.id}/match")

      refute has_element?(reloaded_lv, "#match-draw-stage")
      assert has_element?(reloaded_lv, "#match-stage-card")
    end

    test "REQ-08: redirects to directory with flash for missing or archived rooms", %{conn: conn} do
      owner = insert(:player)
      missing_id = Ecto.UUID.generate()

      assert {:error, {:live_redirect, %{to: "/", flash: %{"error" => "Sala não encontrada."}}}} =
               conn |> log_in_player(owner) |> live(~p"/rooms/#{missing_id}/match")

      {:ok, game} = Games.create_game(owner.id, %{name: "Arquivada", max_players: 4})
      pid = GameServer.whereis(game.id)
      ref = Process.monitor(pid)
      :ok = Games.archive_game(Scope.for_player(owner), game.id)
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}

      assert {:error,
              {:live_redirect, %{to: "/", flash: %{"error" => "Esta sala foi arquivada."}}}} =
               conn |> log_in_player(owner) |> live(~p"/rooms/#{game.id}/match")
    end

    test "EDGE-03: redirects mounted participant to lobby on restart and to directory on archive",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = started_room_fixture()

      {:ok, lv, _html} =
        conn |> log_in_player(guest) |> live(~p"/rooms/#{game.id}/match")

      # Give up so game ends, then owner restarts -> guest returns to lobby
      :ok = Games.give_up_game(Scope.for_player(owner), game.id)
      :ok = Games.give_up_game(Scope.for_player(guest), game.id)
      :ok = Games.restart_game(Scope.for_player(owner), game.id)
      assert_redirect(lv, ~p"/rooms/#{game.id}")

      # Start again, end again, then archive -> mounted participant redirects to directory
      :ok = Games.start_game(Scope.for_player(owner), game.id)

      {:ok, lv2, _html} =
        conn |> log_in_player(guest) |> live(~p"/rooms/#{game.id}/match")

      :ok = Games.give_up_game(Scope.for_player(owner), game.id)
      :ok = Games.give_up_game(Scope.for_player(guest), game.id)
      :ok = Games.archive_game(Scope.for_player(owner), game.id)
      flash = assert_redirect(lv2, ~p"/")
      assert flash["error"] == "Esta sala foi arquivada."
    end

    test "AC-01, AC-02, AC-03 & AC-04: dedicated match shell syncs masked word, accents/Ç, scores, ropes, and turn without reload and never leaks answer",
         %{conn: conn} do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      cat = insert(:category, name: "Tecnologia", language: "pt")

      for text <- ["computação quântica", "vento", "nuvem", "trovão"],
          do: insert(:word, text: text, category: cat, hint: "Física avançada")

      {:ok, game} =
        Games.create_game(owner.id, %{
          name: "Noite de palavras",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)

      fix_match_draw(
        player_order: [guest.id, owner.id],
        word_order: ["computação quântica", "vento", "nuvem", "trovão"]
      )

      :ok = Games.start_game(Scope.for_player(owner), game.id)

      # Dead-render check proves root.html.heex hides the global player_header on /rooms/:id/match
      dead_html =
        conn
        |> log_in_player(guest)
        |> get(~p"/rooms/#{game.id}/match")
        |> html_response(200)

      refute dead_html =~ "data-player-header"
      assert dead_html =~ "data-match-header"

      {:ok, guest_lv, guest_html} =
        build_conn() |> log_in_player(guest) |> live(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, owner_html} =
        build_conn() |> log_in_player(owner) |> live(~p"/rooms/#{game.id}/match")

      # Dedicated full-bleed match layout, initial board state, and zero answer leakage
      for {lv, html} <- [{guest_lv, guest_html}, {owner_lv, owner_html}] do
        assert has_element?(lv, "#match-shell")
        assert has_element?(lv, "header[data-match-header]")
        assert has_element?(lv, "#match-room-name", "Noite de palavras")
        assert has_element?(lv, "#match-word-progress", "Palavra 1 de 4")
        assert has_element?(lv, "#match-word-category", "Tecnologia")
        assert has_element?(lv, "#match-word-tiles[data-word-count='2']")
        assert has_element?(lv, "#match-player-score-#{guest.id}", "0 pts")
        assert has_element?(lv, "#match-player-score-#{owner.id}", "0 pts")
        assert has_element?(lv, "#match-viewer-rope", "6 de 6")
        refute String.downcase(html) =~ "computação"
        refute String.downcase(html) =~ "quântica"
        refute html =~ "Física avançada"

        assigns_dump = inspect(:sys.get_state(lv.pid).socket.assigns)
        refute String.downcase(assigns_dump) =~ "computação"
        refute String.downcase(assigns_dump) =~ "quântica"
        refute assigns_dump =~ "Física avançada"
      end

      assert has_element?(guest_lv, "h1#match-turn-heading", "Sua vez, bruno!")
      assert has_element?(owner_lv, "h1#match-turn-heading", "Vez de bruno")
      assert has_element?(owner_lv, "#match-turn-banner .forka-dots")

      # Hit "c" -> reveals C and Ç as written, +30 pts for bruno, live on both LiveViews with no reload
      :ok = Games.guess(Scope.for_player(guest), game.id, "c")
      guest_after_c = render(guest_lv)
      owner_after_c = render(owner_lv)

      for {lv, html} <- [{guest_lv, guest_after_c}, {owner_lv, owner_after_c}] do
        assert has_element?(lv, "#match-player-score-#{guest.id}", "30 pts")
        assert html =~ "Ç"
        refute String.downcase(html) =~ "computação"
        refute String.downcase(html) =~ "quântica"
      end

      # Hit "a" -> reveals A, Ã, Â as written (+40 pts -> 70 pts)
      :ok = Games.guess(Scope.for_player(guest), game.id, "a")

      for lv <- [guest_lv, owner_lv] do
        html = render(lv)
        assert has_element?(lv, "#match-player-score-#{guest.id}", "70 pts")
        assert html =~ "Ã"
        assert html =~ "Â"
      end

      # Miss "z" -> bruno's rope drops to 5, turn passes to lia live on both views
      :ok = Games.guess(Scope.for_player(guest), game.id, "z")
      _ = render(guest_lv)
      _ = render(owner_lv)

      assert has_element?(guest_lv, "#match-viewer-rope", "5 de 6")
      assert has_element?(owner_lv, "#match-viewer-rope", "6 de 6")
      assert has_element?(guest_lv, "h1#match-turn-heading", "Vez de lia")
      assert has_element?(owner_lv, "h1#match-turn-heading", "Sua vez, lia!")
      assert has_element?(guest_lv, ~s|#match-player-#{owner.id}[aria-current="true"]|)
      assert has_element?(owner_lv, ~s|#match-player-#{owner.id}[aria-current="true"]|)
    end
  end
end
