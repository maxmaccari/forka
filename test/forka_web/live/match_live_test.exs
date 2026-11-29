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
  end
end
