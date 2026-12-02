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

    test "AC-03 & EDGE-01: late load skips draw and renders drawn order, turn, masked first word, and keyboard",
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

      assert has_element?(
               guest_lv,
               ~s|section#match-keyboard[phx-hook="GameKeyboard"][data-disabled="false"]|
             )

      {:ok, owner_lv, owner_html} =
        build_conn() |> log_in_player(owner) |> live(~p"/rooms/#{game.id}/match")

      refute has_element?(owner_lv, "#match-draw-stage")
      assert has_element?(owner_lv, "#match-turn-heading", "Vez de bruno")
      assert has_element?(owner_lv, "#match-word-category", "Clima")
      assert has_element?(owner_lv, "#match-word-length", "11 letras")
      refute String.downcase(owner_html) =~ "guarda"

      assert has_element?(
               owner_lv,
               ~s|section#match-keyboard[phx-hook="GameKeyboard"][data-disabled="true"]|
             )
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

  describe "MAX-54 letter guessing" do
    defp accent_match_fixture do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      cat = insert(:category, name: "Escola", language: "pt")

      for text <- ["lição", "vento", "nuvem", "trovão"],
          do: insert(:word, text: text, category: cat, hint: "Tarefa secreta")

      {:ok, game} =
        Games.create_game(owner.id, %{
          name: "Sala Acentos",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)

      fix_match_draw(
        player_order: [guest.id, owner.id],
        word_order: ["lição", "vento", "nuvem", "trovão"]
      )

      :ok = Games.start_game(Scope.for_player(owner), game.id)

      %{game: game, owner: owner, guest: guest}
    end

    test "F-03: the typing shortcut can be turned off and on again", %{conn: conn} do
      %{game: game, guest: guest} = accent_match_fixture()

      {:ok, lv, _} = conn |> log_in_player(guest) |> live(~p"/rooms/#{game.id}/match")

      assert has_element?(lv, ~s|#match-keyboard[data-shortcuts="on"]|)
      assert has_element?(lv, ~s|#match-keyboard-shortcuts-toggle[aria-pressed="true"]|)

      lv |> element("#match-keyboard-shortcuts-toggle") |> render_click()
      assert has_element?(lv, ~s|#match-keyboard[data-shortcuts="off"]|)
      assert has_element?(lv, ~s|#match-keyboard-shortcuts-toggle[aria-pressed="false"]|)

      lv |> element("#match-keyboard-shortcuts-toggle") |> render_click()
      assert has_element?(lv, ~s|#match-keyboard[data-shortcuts="on"]|)
    end

    test "DW-01, DW-03 & DW-04: clicking right and wrong keys updates word, accents/Ç, scores, ropes, turn, and keyboard states on both LiveViews",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = accent_match_fixture()

      {:ok, guest_lv, _} = conn |> log_in_player(guest) |> live(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live(~p"/rooms/#{game.id}/match")

      # On turn: keyboard active with desktop helper note; waiting player disabled with wait note
      assert has_element?(guest_lv, ~s|#match-keyboard[data-disabled="false"]|)

      assert has_element?(
               guest_lv,
               "#match-keyboard [data-keyboard-desktop-note]",
               "Clique numa letra ou digite no teclado. Acentos e Ç contam como a letra base."
             )

      assert has_element?(owner_lv, ~s|#match-keyboard[data-disabled="true"]|)

      assert has_element?(
               owner_lv,
               "#match-keyboard-wait-note",
               "Aguarde sua vez. As letras de bruno aparecem aqui ao vivo."
             )

      assert has_element?(
               owner_lv,
               ~s|#match-keyboard button[data-letter="C"][disabled][aria-describedby="match-keyboard-wait-note"]|
             )

      # Click C -> reveals Ç (+10 pts), keeps turn, marks C as "C, certa" on both views, highlights newly revealed tile
      guest_lv |> element(~s|#match-keyboard button[data-letter="C"]|) |> render_click()

      for lv <- [guest_lv, owner_lv] do
        html = render(lv)
        assert html =~ "Ç"
        assert has_element?(lv, "#match-word-tiles span.bg-accent.forka-pop", "Ç")
        assert has_element?(lv, "#match-player-score-#{guest.id}", "10 pts")

        assert has_element?(
                 lv,
                 ~s|#match-keyboard button[data-letter="C"][disabled][aria-label="C, certa"]|
               )

        refute String.downcase(html) =~ "lição"
      end

      # Click A -> reveals Ã (+10 pts -> 20 pts), keeps turn, marks A as "A, certa"
      guest_lv |> element(~s|#match-keyboard button[data-letter="A"]|) |> render_click()

      for lv <- [guest_lv, owner_lv] do
        html = render(lv)
        assert html =~ "Ã"
        assert has_element?(lv, "#match-word-tiles span.bg-accent.forka-pop", "Ã")
        assert has_element?(lv, "#match-player-score-#{guest.id}", "20 pts")

        assert has_element?(
                 lv,
                 ~s|#match-keyboard button[data-letter="A"][disabled][aria-label="A, certa"]|
               )
      end

      # Click wrong letter Z -> bruno loses 1 try (5 de 6), Z becomes "Z, errada", turn passes to lia
      guest_lv |> element(~s|#match-keyboard button[data-letter="Z"]|) |> render_click()
      _ = render(guest_lv)
      _ = render(owner_lv)

      assert has_element?(guest_lv, "#match-viewer-rope", "5 de 6")
      assert has_element?(guest_lv, "h1#match-turn-heading", "Vez de lia")
      assert has_element?(guest_lv, ~s|#match-keyboard[data-disabled="true"]|)

      assert has_element?(
               guest_lv,
               ~s|#match-keyboard button[data-letter="Z"][disabled][aria-label="Z, errada"]|
             )

      assert has_element?(
               guest_lv,
               "#match-keyboard-wait-note",
               "Aguarde sua vez. As letras de lia aparecem aqui ao vivo."
             )

      assert has_element?(owner_lv, "h1#match-turn-heading", "Sua vez, lia!")
      assert has_element?(owner_lv, ~s|#match-keyboard[data-disabled="false"]|)

      assert has_element?(
               owner_lv,
               ~s|#match-keyboard button[data-letter="C"][disabled][aria-label="C, certa"]|
             )

      assert has_element?(
               owner_lv,
               ~s|#match-keyboard button[data-letter="A"][disabled][aria-label="A, certa"]|
             )

      assert has_element?(
               owner_lv,
               ~s|#match-keyboard button[data-letter="Z"][disabled][aria-label="Z, errada"]|
             )

      assert has_element?(owner_lv, ~s|#match-keyboard button[data-letter="X"]:not([disabled])|)
    end

    test "DW-03 & SEC-S2/S3: server refuses out-of-turn, turn-change race, duplicate, and forged invalid guesses quietly",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = accent_match_fixture()

      {:ok, guest_lv, _} = conn |> log_in_player(guest) |> live(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live(~p"/rooms/#{game.id}/match")

      # Forged out-of-turn guess from owner is refused quietly
      render_hook(owner_lv, "guess_letter", %{"letter" => "L", "word" => "1"})
      _ = render(owner_lv)
      _ = render(guest_lv)

      assert has_element?(guest_lv, "h1#match-turn-heading", "Sua vez, bruno!")
      assert has_element?(owner_lv, ~s|#match-keyboard button[data-letter="L"][aria-label="L"]|)
      refute has_element?(owner_lv, "#flash-error")

      # Forged invalid payloads from on-turn player are refused quietly without losing a try or turn
      for payload <- [
            %{"letter" => "-"},
            %{"letter" => "ab"},
            %{"letter" => "1"},
            %{"letter" => ""},
            %{}
          ] do
        render_hook(guest_lv, "guess_letter", payload)
      end

      _ = render(guest_lv)
      assert has_element?(guest_lv, "#match-viewer-rope", "6 de 6")
      assert has_element?(guest_lv, "h1#match-turn-heading", "Sua vez, bruno!")

      # Duplicate guess forged after valid hit is refused quietly
      guest_lv |> element(~s|#match-keyboard button[data-letter="C"]|) |> render_click()
      _ = render(guest_lv)
      render_hook(guest_lv, "guess_letter", %{"letter" => "C", "word" => "1"})
      _ = render(guest_lv)
      assert has_element?(guest_lv, "#match-player-score-#{guest.id}", "10 pts")

      # Guess at turn-change instant: guest misses -> turn changes -> guest's late forged guess is refused
      guest_lv |> element(~s|#match-keyboard button[data-letter="Z"]|) |> render_click()
      _ = render(guest_lv)
      render_hook(guest_lv, "guess_letter", %{"letter" => "L", "word" => "1"})
      _ = render(guest_lv)
      _ = render(owner_lv)

      assert has_element?(owner_lv, "h1#match-turn-heading", "Sua vez, lia!")
      assert has_element?(owner_lv, ~s|#match-keyboard button[data-letter="L"]:not([disabled])|)
      refute has_element?(guest_lv, "#flash-error")
    end

    test "EDGE-01 & JS-off: hides keyboard on ended match, disables keyboard for eliminated player with design wait note, and dead-render uses button type=button",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = accent_match_fixture()

      # Dead render (JS-off) uses <button type="button"> keys with no form submission
      dead_html =
        conn
        |> log_in_player(guest)
        |> get(~p"/rooms/#{game.id}/match")
        |> html_response(200)

      dead_doc = LazyHTML.from_fragment(dead_html)
      keys = LazyHTML.query(dead_doc, "#match-keyboard button[data-letter]")
      assert Enum.count(keys) == 26
      assert LazyHTML.attribute(keys, "type") |> Enum.uniq() == ["button"]
      assert Enum.empty?(LazyHTML.query(dead_doc, "#match-keyboard form"))

      # Eliminated player sees disabled keyboard with the design's wait copy (Partida.dc.html:288)
      {:ok, guest_lv, _} =
        build_conn() |> log_in_player(guest) |> live(~p"/rooms/#{game.id}/match")

      :ok = Games.give_up_game(Scope.for_player(guest), game.id)
      _ = render(guest_lv)

      assert has_element?(guest_lv, ~s|#match-keyboard[data-disabled="true"]|)

      assert has_element?(
               guest_lv,
               "#match-keyboard-wait-note",
               "Aguarde sua vez. As letras de lia aparecem aqui ao vivo."
             )

      # When match ends (:game_over), keyboard is hidden
      :ok = Games.give_up_game(Scope.for_player(owner), game.id)
      _ = render(guest_lv)
      refute has_element?(guest_lv, "#match-keyboard")
    end
  end

  describe "MAX-31 word completion" do
    defp completion_match_fixture do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      cat = insert(:category, name: "Escola", language: "pt")

      for text <- ["lição", "vento", "nuvem", "céu"],
          do: insert(:word, text: text, category: cat, hint: "Dica secreta")

      {:ok, game} =
        Games.create_game(owner.id, %{
          name: "Sala Cura",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)

      fix_match_draw(
        player_order: [guest.id, owner.id],
        word_order: ["lição", "vento", "nuvem", "céu"]
      )

      :ok = Games.start_game(Scope.for_player(owner), game.id)

      %{game: game, owner: owner, guest: guest}
    end

    test "DW-01, DW-02, DW-03 & DW-04: closing a word shows bonus and renewed rope on both views, blocks guesses while open, reloads directly to word 2, and auto-syncs on next guess",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = completion_match_fixture()
      guest_scope = Scope.for_player(guest)
      owner_scope = Scope.for_player(owner)

      # Wear bruno's rope to 5 and leave "lição" one letter ("o") from complete on bruno's turn
      :ok = Games.guess(guest_scope, game.id, "z")
      :ok = Games.guess(owner_scope, game.id, "x")
      for l <- ~w(l i c a), do: :ok = Games.guess(guest_scope, game.id, l)

      {:ok, guest_lv, _} = conn |> log_in_player(guest) |> live(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live(~p"/rooms/#{game.id}/match")

      assert has_element?(guest_lv, "#match-viewer-rope", "5 de 6")
      refute has_element?(guest_lv, "#match-word-complete-stage")
      refute has_element?(owner_lv, "#match-word-complete-stage")

      # The completion live region exists, empty, before anything changes; keys name word 1;
      # the turn heading can take focus back from the dialog
      assert has_element?(guest_lv, ~s|#match-word-complete-status[role="status"]|)
      refute has_element?(guest_lv, "#match-word-complete-status", "Palavra completa!")

      assert has_element?(
               guest_lv,
               ~s|#match-keyboard button[data-letter="O"][phx-value-word="1"]|
             )

      assert has_element?(guest_lv, ~s|h1#match-turn-heading[tabindex="-1"]|)

      # Bruno guesses final letter "O" -> both views show the exact same confirmed Cura overlay
      guest_lv |> element(~s|#match-keyboard button[data-letter="O"]|) |> render_click()

      for lv <- [guest_lv, owner_lv] do
        html = render(lv)
        assert has_element?(lv, "#match-word-complete-stage")
        assert has_element?(lv, "#word-complete-gain", "+60 pts")
        assert has_element?(lv, "#word-complete-heading", "Palavra completa!")

        assert has_element?(
                 lv,
                 "#word-complete-subtitle",
                 "bruno acertou o O e fechou a palavra."
               )

        assert has_element?(lv, "#word-complete-word-tiles", "Palavra: L, I, Ç, Ã, O")
        assert has_element?(lv, "#word-complete-heal-card", "Cura!")
        assert has_element?(lv, "#word-complete-heal-card", "bruno ganhou uma corda nova")
        assert has_element?(lv, ~s|#word-complete-rope-md[data-tries="6"]|)
        assert has_element?(lv, "#word-complete-letter-points", "+10")
        assert has_element?(lv, "#word-complete-letter-points", "letra O")
        assert has_element?(lv, "#word-complete-bonus-points", "+50")
        assert has_element?(lv, "#word-complete-bonus-points", "bônus, 5 letras")
        assert has_element?(lv, "#word-complete-closer-total", "100")
        assert has_element?(lv, "#word-complete-next-word", "bruno começa a próxima")
        assert has_element?(lv, "#word-complete-next-word", "Palavra 2 de 4.")
        assert has_element?(lv, "#word-complete-continue-button", "Próxima palavra")

        assert has_element?(
                 lv,
                 "#match-word-complete-status",
                 "Palavra completa! bruno acertou o O e fez 60 pontos."
               )

        refute String.downcase(html) =~ "vento"
        refute html =~ "Dica secreta"
      end

      # A guess for the current word (2) while the completion overlay is open is quietly ignored
      render_hook(guest_lv, "guess_letter", %{"letter" => "V", "word" => "2"})
      assert has_element?(guest_lv, "#match-word-complete-stage")
      assert has_element?(guest_lv, "#match-player-score-#{guest.id}", "100 pts")

      # Reloading /rooms/:id/match skips the transition and lands on Word 2 with closer on turn and renewed rope
      {:ok, reloaded_lv, reloaded_html} =
        build_conn() |> log_in_player(owner) |> live(~p"/rooms/#{game.id}/match")

      refute has_element?(reloaded_lv, "#match-word-complete-stage")
      assert has_element?(reloaded_lv, "#match-word-progress", "Palavra 2 de 4")
      assert has_element?(reloaded_lv, "h1#match-turn-heading", "Vez de bruno")
      assert has_element?(reloaded_lv, ~s|#match-player-#{guest.id}[aria-current="true"]|)
      assert has_element?(reloaded_lv, ~s|#match-player-rope-md-#{guest.id}[data-tries="6"]|)
      refute String.downcase(reloaded_html) =~ "vento"

      # Dead render (JS-off) also lands cleanly on Word 2 without crashing or replaying
      dead_html =
        build_conn()
        |> log_in_player(guest)
        |> get(~p"/rooms/#{game.id}/match")
        |> html_response(200)

      refute dead_html =~ "match-word-complete-stage"
      assert dead_html =~ "Palavra 2 de 4"

      # Bruno dismisses Cura -> sees Word 2 with renewed 6 de 6 rope while Lia still sees Cura
      guest_lv |> element("#word-complete-continue-button") |> render_click()
      refute has_element?(guest_lv, "#match-word-complete-stage")
      assert has_element?(guest_lv, "#match-word-progress", "Palavra 2 de 4")
      assert has_element?(guest_lv, "h1#match-turn-heading", "Sua vez, bruno!")
      assert has_element?(guest_lv, "#match-viewer-rope", "6 de 6")
      assert has_element?(owner_lv, "#match-word-complete-stage")
      refute has_element?(guest_lv, "#match-word-complete-status", "Palavra completa!")

      assert has_element?(
               guest_lv,
               ~s|#match-keyboard button[data-letter="V"][phx-value-word="2"]|
             )

      # DR-01: a letter typed on word 1 that reaches the server after the word closed
      # (it was queued ahead of the broadcast) is refused and changes nothing
      render_hook(guest_lv, "guess_letter", %{"letter" => "V", "word" => "1"})
      assert has_element?(guest_lv, "#match-player-score-#{guest.id}", "100 pts")
      assert has_element?(guest_lv, ~s|#match-keyboard button[data-letter="V"]:not([disabled])|)
      assert has_element?(guest_lv, "#match-viewer-rope", "6 de 6")
      assert has_element?(guest_lv, "h1#match-turn-heading", "Sua vez, bruno!")
      refute has_element?(guest_lv, "#flash-error")

      # When Bruno guesses "V" on Word 2, Lia's lingering overlay auto-clears to live Word 2
      guest_lv |> element(~s|#match-keyboard button[data-letter="V"]|) |> render_click()
      _ = render(owner_lv)
      refute has_element?(owner_lv, "#match-word-complete-stage")
      assert has_element?(owner_lv, "#match-word-tiles", "V")
      assert has_element?(owner_lv, "#match-player-score-#{guest.id}", "110 pts")
    end

    test "DW-05: completing the final word shows Ver placar final and dismissing or reloading lands on finished match state",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = completion_match_fixture()
      guest_scope = Scope.for_player(guest)

      # Finish words 1..3 and leave word 4 ("céu") one letter ("u") from complete
      for l <- ~w(l i c a o v e n t o n u v e m c e),
          do: :ok = Games.guess(guest_scope, game.id, l)

      {:ok, guest_lv, _} = conn |> log_in_player(guest) |> live(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live(~p"/rooms/#{game.id}/match")

      guest_lv |> element(~s|#match-keyboard button[data-letter="U"]|) |> render_click()

      for lv <- [guest_lv, owner_lv] do
        _ = render(lv)
        assert has_element?(lv, "#match-word-complete-stage")
        assert has_element?(lv, "#word-complete-gain", "+40 pts")

        assert has_element?(
                 lv,
                 "#word-complete-subtitle",
                 "bruno acertou o U e fechou a palavra."
               )

        assert has_element?(lv, "#word-complete-word-tiles", "Palavra: C, É, U")
        assert has_element?(lv, "#word-complete-final-note", "Última palavra da partida!")
        refute has_element?(lv, "#word-complete-next-word")
        assert has_element?(lv, "#word-complete-continue-button", "Ver placar final")

        assert has_element?(
                 lv,
                 "#match-word-complete-status",
                 "Palavra completa! bruno acertou o U e fez 40 pontos."
               )
      end

      # Clicking Ver placar final reveals today's finished results state on /rooms/:id/match
      for lv <- [guest_lv, owner_lv] do
        lv |> element("#word-complete-continue-button") |> render_click()
        refute has_element?(lv, "#match-word-complete-stage")
        assert has_element?(lv, "h1#match-turn-heading", "Partida finalizada")
        refute has_element?(lv, "#match-keyboard")
        refute has_element?(lv, "#match-first-word")
      end

      # Reloading a finished match lands directly on Partida finalizada without replaying Cura
      {:ok, reloaded_lv, _} =
        build_conn() |> log_in_player(owner) |> live(~p"/rooms/#{game.id}/match")

      refute has_element?(reloaded_lv, "#match-word-complete-stage")
      assert has_element?(reloaded_lv, "h1#match-turn-heading", "Partida finalizada")
      refute has_element?(reloaded_lv, "#match-keyboard")
    end
  end
end
