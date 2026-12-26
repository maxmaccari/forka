defmodule ForkaWeb.MatchLiveTest do
  use ForkaWeb.ConnCase

  import Phoenix.LiveViewTest

  import Forka.TestHelpers,
    only: [
      archive_idle_room!: 1,
      fix_match_draw: 1,
      override_game_server_timeouts: 1,
      sync_room_presence!: 1
    ]

  alias Forka.Games
  alias Forka.Games.GameServer
  alias Forka.Race
  alias Forka.Scope

  defp started_room_fixture(opts \\ []) do
    owner = insert(:player, username: Keyword.get(opts, :owner_name, "lia"))
    guest = insert(:player, username: Keyword.get(opts, :guest_name, "bruno"))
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

    if Keyword.get(opts, :start, true),
      do: :ok = Games.start_game(Scope.for_player(owner), game.id)

    %{game: game, owner: owner, guest: guest, category: cat}
  end

  defp elimination_status_text(lv) do
    lv
    |> element("#match-elimination-status")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.trim()
  end

  describe "GET /rooms/:id/match" do
    test "redirects unauthenticated visitor to login", %{conn: conn} do
      %{game: game} = started_room_fixture()

      assert {:error, {:redirect, %{to: "/players/log_in"}}} =
               live(conn, ~p"/rooms/#{game.id}/match")
    end

    test "redirects signed-in non-participant to join page", %{conn: conn} do
      %{game: game} = started_room_fixture()
      outsider = insert(:player, username: "caio")

      assert {:error, {:live_redirect, %{to: redirect_to}}} =
               conn |> log_in_player(outsider) |> live_loaded(~p"/rooms/#{game.id}/match")

      assert redirect_to == ~p"/rooms/#{game.id}/join"
    end

    test "redirects seated participant back to lobby when match has not started", %{
      conn: conn
    } do
      owner = insert(:player, username: "lia")
      {:ok, game} = Games.create_game(owner.id, %{name: "Ainda no lobby", max_players: 4})

      assert {:error, {:live_redirect, %{to: redirect_to}}} =
               conn |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      assert redirect_to == ~p"/rooms/#{game.id}"
    end

    test "late load skips draw and renders drawn order, turn, masked first word, and keyboard",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = started_room_fixture()

      # Direct visit to /rooms/:id/match (late load) skips draw for both players
      {:ok, guest_lv, guest_html} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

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
               "#match-players-order-rule",
               "A ordem gira a cada palavra: quem vem depois na ordem começa a próxima."
             )

      assert has_element?(
               guest_lv,
               ~s|section#match-keyboard[phx-hook="GameKeyboard"][data-disabled="false"]|
             )

      {:ok, owner_lv, owner_html} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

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

    test "live start shows draw once per player, Bora jogar reveals match, reload skips draw",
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
        |> follow_redirect(owner_conn, ~p"/rooms/#{game.id}/match?draw=1")

      {:ok, guest_match, _} =
        follow_redirect(
          {:error,
           {:live_redirect,
            %{
              to: ~p"/rooms/#{game.id}/match?draw=1",
              flash: assert_redirect(guest_lobby, ~p"/rooms/#{game.id}/match?draw=1")
            }}},
          guest_conn
        )

      for lv <- [owner_match, guest_match] do
        # The match loads after the connected mount: wait for it, as `live_loaded/2` does.
        _ = render_async(lv, 1_000)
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
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      refute has_element?(reloaded_lv, "#match-draw-stage")
      assert has_element?(reloaded_lv, "#match-stage-card")
    end

    test "redirects to directory with flash for missing or archived rooms", %{conn: conn} do
      owner = insert(:player)
      missing_id = Ecto.UUID.generate()

      assert {:error, {:live_redirect, %{to: "/", flash: %{"error" => "Sala não encontrada."}}}} =
               conn |> log_in_player(owner) |> live_loaded(~p"/rooms/#{missing_id}/match")

      {:ok, game} = Games.create_game(owner.id, %{name: "Arquivada", max_players: 4})
      :ok = archive_idle_room!(game.id)

      assert {:error,
              {:live_redirect, %{to: "/", flash: %{"error" => "Esta sala foi arquivada."}}}} =
               conn |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")
    end

    test "redirects mounted participant to lobby on restart and to directory on archive",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = started_room_fixture()

      {:ok, lv, _html} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      # Give up so game ends, then owner restarts -> guest returns to lobby
      :ok = Games.give_up_game(Scope.for_player(owner), game.id)
      :ok = Games.give_up_game(Scope.for_player(guest), game.id)
      :ok = Games.restart_game(Scope.for_player(owner), game.id)
      assert_redirect(lv, ~p"/rooms/#{game.id}")

      # Start again, end again, then archive -> mounted participant redirects to directory
      :ok = Games.start_game(Scope.for_player(owner), game.id)

      {:ok, lv2, _html} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      :ok = Games.give_up_game(Scope.for_player(owner), game.id)
      :ok = Games.give_up_game(Scope.for_player(guest), game.id)
      :ok = archive_idle_room!(game.id)
      flash = assert_redirect(lv2, ~p"/")
      assert flash["error"] == "Esta sala foi arquivada."
    end

    test "dedicated match shell syncs masked word, accents/Ç, scores, ropes, and turn without reload and never leaks answer",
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
        build_conn() |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, owner_html} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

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
        assert has_element?(lv, "#match-word-hint", "Física avançada")

        assigns_dump = inspect(:sys.get_state(lv.pid).socket.assigns)
        refute String.downcase(assigns_dump) =~ "computação"
        refute String.downcase(assigns_dump) =~ "quântica"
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

  describe "word clue on the board" do
    defp clue_room_fixture do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      clima = insert(:category, name: "Clima", language: "pt")
      espaco = insert(:category, name: "Espaço", language: "pt")

      insert(:word, text: "sol", category: clima, hint: "Brilha de dia")
      insert(:word, text: "lua", category: espaco)
      insert(:word, text: "mar", category: clima)
      insert(:word, text: "céu", category: espaco)

      {:ok, game} =
        Games.create_game(owner.id, %{
          name: "Sala do clima",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [clima.id, espaco.id]}
        })

      {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)

      fix_match_draw(
        player_order: [guest.id, owner.id],
        word_order: ["sol", "lua", "mar", "céu"]
      )

      :ok = Games.start_game(Scope.for_player(owner), game.id)

      %{game: game, owner: owner, guest: guest}
    end

    test "names the word's frame with its category, not the header", %{conn: conn} do
      %{game: game, guest: guest} = clue_room_fixture()

      {:ok, lv, _html} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      assert has_element?(
               lv,
               "#match-first-word fieldset#match-word > legend#match-word-category",
               "Clima"
             )

      assert has_element?(
               lv,
               ~s|#match-word #match-word-category-pill[aria-hidden="true"]|,
               "Clima"
             )

      assert has_element?(lv, "#match-word #match-word-length", "3 letras")
      assert has_element?(lv, "#match-word #match-word-tiles")
      assert has_element?(lv, ~s|#match-word[class~="lg:max-w-md"]|)
      refute has_element?(lv, "header[data-match-header] #match-word-category")
    end

    test "shows the hint under the tiles", %{conn: conn} do
      %{game: game, guest: guest} = clue_room_fixture()

      {:ok, lv, _html} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      assert has_element?(
               lv,
               "#match-word div:has(> #match-word-tiles) ~ #match-word-hint-live p#match-word-hint",
               "Brilha de dia"
             )

      assert has_element?(lv, "#match-word-hint .sr-only", "Dica:")
    end

    test "the next word brings its own clue to both players", %{conn: conn} do
      %{game: game, guest: guest, owner: owner} = clue_room_fixture()

      {:ok, guest_lv, _} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      assert has_element?(owner_lv, "#match-word-hint", "Brilha de dia")

      for letter <- ~w(S O L) do
        guest_lv |> element(~s|#match-keyboard button[data-letter="#{letter}"]|) |> render_click()
      end

      _ = render(owner_lv)

      for lv <- [guest_lv, owner_lv] do
        lv |> element("#word-complete-continue-button") |> render_click()
        refute has_element?(lv, "#match-word-complete-stage")
        assert has_element?(lv, "#match-word-progress", "Palavra 2 de 4")
        assert has_element?(lv, "#match-word > legend#match-word-category", "Espaço")
        refute has_element?(lv, "#match-word-hint")
        refute render(lv) =~ "Brilha de dia"
      end
    end

    test "announces each word's hint politely, left alone by guesses", %{conn: conn} do
      %{game: game, guest: guest} = clue_room_fixture()

      {:ok, lv, _html} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      live = ~s|#match-word-hint-live[aria-live="polite"][aria-atomic="true"]|
      announced = lv |> element(live) |> render()
      assert announced =~ "Brilha de dia"

      lv |> element(~s|#match-keyboard button[data-letter="S"]|) |> render_click()
      assert lv |> element(live) |> render() == announced

      for letter <- ~w(O L) do
        lv |> element(~s|#match-keyboard button[data-letter="#{letter}"]|) |> render_click()
      end

      assert has_element?(lv, live)
      refute has_element?(lv, "#{live} p")
    end
  end

  describe "letter guessing" do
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

    test "the typing shortcut can be turned off and on again", %{conn: conn} do
      %{game: game, guest: guest} = accent_match_fixture()

      {:ok, lv, _} = conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      assert has_element?(lv, ~s|#match-keyboard[data-shortcuts="on"]|)
      assert has_element?(lv, ~s|#match-keyboard-shortcuts-toggle[aria-pressed="true"]|)

      lv |> element("#match-keyboard-shortcuts-toggle") |> render_click()
      assert has_element?(lv, ~s|#match-keyboard[data-shortcuts="off"]|)
      assert has_element?(lv, ~s|#match-keyboard-shortcuts-toggle[aria-pressed="false"]|)

      lv |> element("#match-keyboard-shortcuts-toggle") |> render_click()
      assert has_element?(lv, ~s|#match-keyboard[data-shortcuts="on"]|)
    end

    test "clicking right and wrong keys updates word, accents/Ç, scores, ropes, turn, and keyboard states on both LiveViews",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = accent_match_fixture()

      {:ok, guest_lv, _} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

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

    test "server refuses out-of-turn, turn-change race, duplicate, and forged invalid guesses quietly",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = accent_match_fixture()

      {:ok, guest_lv, _} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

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

    test "hides keyboard on ended match, disables keyboard for eliminated player with design wait note, and dead-render uses button type=button",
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
        build_conn() |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      :ok = Games.give_up_game(Scope.for_player(guest), game.id)
      _ = render(guest_lv)

      assert has_element?(guest_lv, ~s|#match-keyboard[data-disabled="true"]|)

      assert has_element?(
               guest_lv,
               "#match-keyboard-wait-note",
               "Você está fora. Você acompanha as letras de lia ao vivo."
             )

      # When match ends (:game_over), keyboard is hidden
      :ok = Games.give_up_game(Scope.for_player(owner), game.id)
      _ = render(guest_lv)
      refute has_element?(guest_lv, "#match-keyboard")
    end

    test "shows error flash and keeps match page usable when a guess times out", %{
      conn: conn
    } do
      override_game_server_timeouts(call_timeout_ms: 50)
      %{game: game, guest: guest} = accent_match_fixture()

      {:ok, guest_lv, _} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      game_pid = GameServer.whereis(game.id)
      :ok = :sys.suspend(game_pid)

      try do
        guest_lv |> element(~s|#match-keyboard button[data-letter="C"]|) |> render_click()

        assert Process.alive?(guest_lv.pid)

        assert has_element?(
                 guest_lv,
                 "#flash-error",
                 "A sala demorou demais para responder. Tente novamente."
               )

        assert has_element?(guest_lv, "#match-stage-card")
        assert has_element?(guest_lv, "#match-keyboard")
      after
        :sys.resume(game_pid)
      end

      # Drain queued timed-out message, then verify page still accepts guesses
      _ = :sys.get_state(game_pid)
      guest_lv |> element(~s|#match-keyboard button[data-letter="A"]|) |> render_click()
      assert render(guest_lv) =~ "Ã"
    end

    test "redirects with timeout error flash instead of crashing when match mount times out",
         %{conn: conn} do
      override_game_server_timeouts(call_timeout_ms: 50)
      %{game: game, guest: guest} = accent_match_fixture()

      game_pid = GameServer.whereis(game.id)
      :ok = :sys.suspend(game_pid)

      result =
        try do
          conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")
        after
          :sys.resume(game_pid)
        end

      assert {:error,
              {:live_redirect,
               %{
                 to: "/",
                 flash: %{"error" => "A sala demorou demais para responder. Tente novamente."}
               }}} = result

      # The room still answers the timed-out read and queries the database: let it finish
      # while this test still owns the sandbox connection.
      _ = :sys.get_state(game_pid)
    end
  end

  describe "match loads after mount" do
    test "shows a skeleton while the room answers, then the match", %{conn: conn} do
      %{game: game, guest: guest} = accent_match_fixture()
      conn = conn |> log_in_player(guest) |> get(~p"/rooms/#{game.id}/match")
      pid = GameServer.whereis(game.id)
      :ok = :sys.suspend(pid)

      {:ok, lv, _html} = live(conn)

      try do
        assert has_element?(lv, "#match-loading")
        refute has_element?(lv, "#match-stage-card")
      after
        :sys.resume(pid)
      end

      render_async(lv)
      assert has_element?(lv, "#match-stage-card")
      refute has_element?(lv, "#match-loading")
    end

    test "the draw shows on a full page load with no flash, until it is closed", %{conn: conn} do
      %{game: game, owner: owner} = started_room_fixture(start: false)
      {:ok, lobby, _} = conn |> log_in_player(owner) |> live(~p"/rooms/#{game.id}")

      {:error, {:live_redirect, %{to: to}}} =
        lobby |> element("#start-match-button") |> render_click()

      # A new conn has no flash cookie, like the browser request that left before it was stored
      for _load <- 1..2 do
        {:ok, lv, _} = build_conn() |> log_in_player(owner) |> live_loaded(to)
        assert has_element?(lv, "#match-draw-stage")
      end

      {:ok, lv, _} = build_conn() |> log_in_player(owner) |> live_loaded(to)
      lv |> element("#draw-continue-button") |> render_click()
      assert_patch(lv, ~p"/rooms/#{game.id}/match")
      refute has_element?(lv, "#match-draw-stage")

      {:ok, reloaded, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      refute has_element?(reloaded, "#match-draw-stage")
      assert has_element?(reloaded, "#match-stage-card")
    end

    test "a live update replacing the draw removes draw=1 from the URL", %{conn: conn} do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      cat = insert(:category, name: "Clima", language: "pt")
      words = ~w(oi vento nuvem sol)
      for text <- words, do: insert(:word, text: text, category: cat)

      {:ok, game} =
        Games.create_game(owner.id, %{
          name: "Sala Live Update",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
      fix_match_draw(player_order: [guest.id, owner.id], word_order: words)
      :ok = Games.start_game(Scope.for_player(owner), game.id)

      {:ok, owner_lv, _} =
        conn |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match?draw=1")

      assert has_element?(owner_lv, "#match-draw-stage")

      :ok = Games.guess(Scope.for_player(guest), game.id, "o", 1)
      :ok = Games.guess(Scope.for_player(guest), game.id, "i", 1)

      assert_patch(owner_lv, ~p"/rooms/#{game.id}/match")
      refute has_element?(owner_lv, "#match-draw-stage")
    end

    test "a live start shows the draw once a slow load lands", %{conn: conn} do
      %{game: game, owner: owner} = started_room_fixture(start: false)
      owner_conn = log_in_player(conn, owner)
      {:ok, owner_lobby, _} = live(owner_conn, ~p"/rooms/#{game.id}")

      redirect = owner_lobby |> element("#start-match-button") |> render_click()
      pid = GameServer.whereis(game.id)
      # The static render reads the room, then its categories. Hold the room right after,
      # so only the connected mount's load is still waiting for it.
      Race.after_query(self(), &(&1.source == "categories"), fn -> :sys.suspend(pid) end)

      owner_match =
        try do
          {:ok, owner_match, _} =
            follow_redirect(redirect, owner_conn, ~p"/rooms/#{game.id}/match?draw=1")

          assert has_element?(owner_match, "#match-loading")
          refute has_element?(owner_match, "#match-draw-stage")
          owner_match
        after
          :sys.resume(pid)
        end

      _ = render_async(owner_match, 1_000)
      assert has_element?(owner_match, "#match-draw-stage")
      assert has_element?(owner_match, "#match-draw-slot-1", "bruno")
      assert has_element?(owner_match, "#match-draw-slot-2", "lia")
      refute has_element?(owner_match, "#match-stage-card")
    end

    test "a timeout shows the message in place and retry loads the match", %{conn: conn} do
      override_game_server_timeouts(call_timeout_ms: 50, ready_timeout_ms: 50)
      %{game: game, guest: guest} = accent_match_fixture()
      conn = conn |> log_in_player(guest) |> get(~p"/rooms/#{game.id}/match")
      pid = GameServer.whereis(game.id)
      :ok = :sys.suspend(pid)

      {:ok, lv, _html} = live(conn)

      try do
        render_async(lv, 1_000)
        assert has_element?(lv, "#flash-error", "A sala demorou demais")
        assert has_element?(lv, "#match-load-failed")
        assert has_element?(lv, "#match-load-back")
        refute has_element?(lv, "#match-stage-card")
        # Another event while there is no match does nothing.
        render_hook(lv, "guess_letter", %{"letter" => "A", "word" => "1"})
        assert Process.alive?(lv.pid)
      after
        :sys.resume(pid)
      end

      _ = :sys.get_state(pid)
      # The click's own render comes before the retried load can land, so it shows the skeleton.
      retry_html = lv |> element("#match-retry") |> render_click() |> LazyHTML.from_fragment()
      assert Enum.count(LazyHTML.query(retry_html, "#match-loading")) == 1
      render_async(lv)
      assert has_element?(lv, "#match-stage-card")
      refute has_element?(lv, "#match-load-failed")
    end
  end

  describe "word completion" do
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

    test "closing a word shows bonus and renewed rope on both views, blocks guesses while open, reloads directly to word 2, and auto-syncs on next guess",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = completion_match_fixture()
      guest_scope = Scope.for_player(guest)
      owner_scope = Scope.for_player(owner)

      # Wear bruno's rope to 5 and leave "lição" one letter ("o") from complete on bruno's turn
      :ok = Games.guess(guest_scope, game.id, "z")
      :ok = Games.guess(owner_scope, game.id, "x")
      for l <- ~w(l i c a), do: :ok = Games.guess(guest_scope, game.id, l)

      {:ok, guest_lv, _} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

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
        assert has_element?(lv, "#word-complete-next-heading", "Próxima palavra, nova ordem")
        assert has_element?(lv, "#word-complete-next-opener", "lia começa a próxima")
        assert has_element?(lv, "#word-complete-next-word", "Palavra 2 de 4.")
        refute html =~ "Quem fecha a palavra abre a seguinte."
        refute html =~ "Fase 2"

        assert has_element?(
                 lv,
                 ~s|#word-complete-order-#{owner.id}[data-order-position="1"][data-next-opener="true"]|,
                 "lia"
               )

        assert has_element?(
                 lv,
                 ~s|#word-complete-order-#{guest.id}[data-order-position="2"][data-next-opener="false"]|,
                 "bruno"
               )

        assert has_element?(lv, "#word-complete-continue-button", "Próxima palavra")

        assert has_element?(
                 lv,
                 "#match-word-complete-status",
                 "Palavra completa! bruno acertou o O e fez 60 pontos."
               )

        refute String.downcase(html) =~ "vento"
        assert has_element?(lv, "#match-word-hint", "Dica secreta")
      end

      # A guess for the current word (2) while the completion overlay is open is quietly ignored
      render_hook(owner_lv, "guess_letter", %{"letter" => "V", "word" => "2"})
      assert has_element?(owner_lv, "#match-word-complete-stage")
      assert has_element?(owner_lv, "#match-player-score-#{owner.id}", "0 pts")

      # Reloading /rooms/:id/match skips the transition and lands on Word 2 with Lia on turn and Bruno's rope healed
      {:ok, reloaded_lv, reloaded_html} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      refute has_element?(reloaded_lv, "#match-word-complete-stage")
      assert has_element?(reloaded_lv, "#match-word-progress", "Palavra 2 de 4")
      assert has_element?(reloaded_lv, "h1#match-turn-heading", "Sua vez, lia!")
      assert has_element?(reloaded_lv, ~s|#match-player-#{owner.id}[aria-current="true"]|)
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

      # Lia dismisses Cura -> sees Word 2 on her turn while Bruno still sees Cura
      owner_lv |> element("#word-complete-continue-button") |> render_click()
      refute has_element?(owner_lv, "#match-word-complete-stage")
      assert has_element?(owner_lv, "#match-word-progress", "Palavra 2 de 4")
      assert has_element?(owner_lv, "h1#match-turn-heading", "Sua vez, lia!")
      assert has_element?(guest_lv, "#match-word-complete-stage")
      refute has_element?(owner_lv, "#match-word-complete-status", "Palavra completa!")

      assert has_element?(
               owner_lv,
               ~s|#match-keyboard button[data-letter="V"][phx-value-word="2"]|
             )

      # DR-01: a letter typed on word 1 that reaches the server after the word closed is refused
      render_hook(owner_lv, "guess_letter", %{"letter" => "V", "word" => "1"})
      assert has_element?(owner_lv, "#match-player-score-#{owner.id}", "0 pts")
      assert has_element?(owner_lv, ~s|#match-keyboard button[data-letter="V"]:not([disabled])|)
      assert has_element?(owner_lv, "h1#match-turn-heading", "Sua vez, lia!")
      refute has_element?(owner_lv, "#flash-error")

      # When Lia guesses "V" on Word 2, Bruno's lingering overlay auto-clears to live Word 2 with renewed 6 de 6 rope
      owner_lv |> element(~s|#match-keyboard button[data-letter="V"]|) |> render_click()
      _ = render(guest_lv)
      refute has_element?(guest_lv, "#match-word-complete-stage")
      assert has_element?(guest_lv, "#match-word-tiles", "V")
      assert has_element?(guest_lv, "#match-viewer-rope", "6 de 6")
      assert has_element?(guest_lv, "#match-player-score-#{owner.id}", "10 pts")
    end

    test "reloading on a completion tick ignores same-tick presence updates, while a later completion still opens",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = completion_match_fixture()
      guest_scope = Scope.for_player(guest)
      owner_scope = Scope.for_player(owner)

      for l <- ~w(l i c a o), do: :ok = Games.guess(guest_scope, game.id, l)

      {:ok, owner_lv, _} =
        conn |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      :ok = GenServer.stop(owner_lv.pid, :normal)
      :ok = sync_room_presence!(game.id)

      {:ok, reloaded_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      :ok = sync_room_presence!(game.id)
      _ = render(reloaded_lv)
      refute has_element?(reloaded_lv, "#match-word-complete-stage")

      for l <- ~w(v e n t o), do: :ok = Games.guess(owner_scope, game.id, l)
      assert has_element?(reloaded_lv, "#match-word-complete-stage")
    end

    test "completing the final word shows Ver placar final and dismissing or reloading lands on finished match state",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = completion_match_fixture()
      guest_scope = Scope.for_player(guest)
      owner_scope = Scope.for_player(owner)

      # Finish words 1..3 and leave word 4 ("céu") one letter ("u") from complete
      for {scope, l} <-
            Enum.map(~w(l i c a o), &{guest_scope, &1}) ++
              [{owner_scope, "z"} | Enum.map(~w(v e n t o), &{guest_scope, &1})] ++
              Enum.map(~w(n u v e m), &{guest_scope, &1}) ++
              [{owner_scope, "z"} | Enum.map(~w(c e), &{guest_scope, &1})],
          do: :ok = Games.guess(scope, game.id, l)

      {:ok, guest_lv, _} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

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
        assert has_element?(lv, "#match-results")
        assert has_element?(lv, "h1#match-results-heading", "venceu")
        refute has_element?(lv, "#match-keyboard")
        refute has_element?(lv, "#match-first-word")
      end

      # Reloading a finished match lands directly on Partida finalizada without replaying Cura
      {:ok, reloaded_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      refute has_element?(reloaded_lv, "#match-word-complete-stage")
      assert has_element?(reloaded_lv, "#match-results")
      assert has_element?(reloaded_lv, "h1#match-results-heading", "bruno venceu!")
      refute has_element?(reloaded_lv, "#match-keyboard")
    end
  end

  describe "elimination and watching" do
    defp one_miss_from_elimination_fixture(opts \\ []) do
      last_word? = Keyword.get(opts, :last_word?, false)
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      cat = insert(:category, name: "Escola", language: "pt")

      word_order =
        if last_word?,
          do: ["sol", "abacate", "lua", "lição"],
          else: ["lição", "vento", "nuvem", "trovão"]

      for text <- word_order,
          do: insert(:word, text: text, category: cat, hint: "Tarefa secreta")

      {:ok, game} =
        Games.create_game(owner.id, %{
          name: "Sala Eliminação",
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
        for {scope, l} <-
              Enum.map(~w(s o l), &{guest_scope, &1}) ++
                Enum.map(~w(a b c t e), &{owner_scope, &1}) ++
                Enum.map(~w(l u a), &{guest_scope, &1}),
            do: :ok = Games.guess(scope, game.id, l)
      end

      # Lia scores 20 pts ('c', 'a'), then both take 5 misses -> both at 1 life, Lia's turn
      :ok = Games.guess(owner_scope, game.id, "c")
      :ok = Games.guess(owner_scope, game.id, "a")

      for {scope, letter} <- [
            {owner_scope, "z"},
            {guest_scope, "x"},
            {owner_scope, "b"},
            {guest_scope, "d"},
            {owner_scope, "f"},
            {guest_scope, "g"},
            {owner_scope, "h"},
            {guest_scope, "j"},
            {owner_scope, "k"},
            {guest_scope, "m"}
          ] do
        :ok = Games.guess(scope, game.id, letter)
      end

      %{
        game: game,
        owner: owner,
        guest: guest,
        owner_scope: owner_scope,
        guest_scope: guest_scope
      }
    end

    test "sixth miss shows Fora desta palavra and lets player give up",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = one_miss_from_elimination_fixture()

      {:ok, guest_lv, _} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      assert has_element?(owner_lv, "#match-viewer-rope", "1 de 6")
      assert has_element?(owner_lv, "h1#match-turn-heading", "Sua vez, lia!")

      # Lia misses N -> Fora desta palavra sheet opens for Lia only; score unlocked
      owner_lv |> element(~s|#match-keyboard button[data-letter="N"]|) |> render_click()
      owner_html = render(owner_lv)
      guest_html = render(guest_lv)

      assert has_element?(owner_lv, "#match-eliminated-stage")
      assert has_element?(owner_lv, "#eliminated-rope[data-tries='0']")
      assert has_element?(owner_lv, "#eliminated-heading", "Fora desta palavra")
      assert has_element?(owner_lv, "#eliminated-score", "Seus 20 pts continuam valendo")
      assert has_element?(owner_lv, "#eliminated-next-rope[data-tries='6']")
      assert has_element?(owner_lv, "#eliminated-standings", "Placar ao vivo")
      assert has_element?(owner_lv, "#eliminated-standings", "você, volta na próxima")
      assert has_element?(owner_lv, "#eliminated-watch-button", "Assistir a palavra")
      refute has_element?(owner_lv, "#eliminated-leave-link")
      assert has_element?(owner_lv, "#match-elimination-status", "Fora desta palavra")
      refute String.downcase(owner_html) =~ "lição"
      assert has_element?(owner_lv, "#match-word-hint", "Tarefa secreta")

      # Guest sees no sheet, sees Lia as "Fora desta palavra" WITHOUT lock, and gets turn
      refute has_element?(guest_lv, "#match-eliminated-stage")
      assert has_element?(guest_lv, "h1#match-turn-heading", "Sua vez, bruno!")
      assert has_element?(guest_lv, "#match-player-#{owner.id}", "Fora desta palavra")
      assert has_element?(guest_lv, "#match-player-score-#{owner.id}", "20 pts")
      refute has_element?(guest_lv, "#match-player-score-#{owner.id}", "pontos travados")
      refute has_element?(guest_lv, "#match-player-rope-sm-#{owner.id}")
      assert has_element?(guest_lv, "#match-elimination-status", "lia")
      refute String.downcase(guest_html) =~ "lição"

      # While Lia's sheet is open, Bruno hits L (+10 pts) -> live standings update
      guest_lv |> element(~s|#match-keyboard button[data-letter="L"]|) |> render_click()
      _ = render(owner_lv)
      assert has_element?(owner_lv, "#match-eliminated-stage")
      assert has_element?(owner_lv, "#eliminated-standings", "10")

      # Dismissing sheet lands on watching board with unlocked score and menu still offering give up (D-06)
      owner_lv |> element("#eliminated-watch-button") |> render_click()
      refute has_element?(owner_lv, "#match-eliminated-stage")

      assert has_element?(
               owner_lv,
               "h1#match-turn-heading",
               "Você está assistindo · vez de bruno"
             )

      assert has_element?(owner_lv, "#match-viewer-rope", "rompida")
      assert has_element?(owner_lv, "#match-player-score-#{owner.id}", "20 pts")
      refute has_element?(owner_lv, "#match-player-score-#{owner.id}", "pontos travados")
      assert has_element?(owner_lv, ~s|#match-keyboard[data-disabled="true"]|)

      assert has_element?(
               owner_lv,
               "#match-keyboard [data-keyboard-phone-wait]",
               "Fora desta palavra"
             )

      assert has_element?(
               owner_lv,
               "#match-keyboard-wait-note",
               "Fora desta palavra. Você volta na próxima enquanto acompanha bruno ao vivo."
             )

      refute has_element?(owner_lv, "#match-keyboard-shortcuts-toggle")

      # Menu still allows giving up while sitting out the word
      owner_lv |> element("#match-menu-button") |> render_click()
      assert has_element?(owner_lv, "#match-menu-give-up-button", "Desistir da partida")
      render_hook(owner_lv, "close_match_menu", %{})

      # Reload skips replaying the Fora desta palavra sheet
      {:ok, reloaded_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      refute has_element?(reloaded_lv, "#match-eliminated-stage")

      assert has_element?(
               reloaded_lv,
               "h1#match-turn-heading",
               "Você está assistindo · vez de bruno"
             )

      refute has_element?(reloaded_lv, "#match-player-score-#{owner.id}", "pontos travados")
      assert has_element?(reloaded_lv, ~s|#match-keyboard[data-disabled="true"]|)
    end

    test "sixth miss on last word uses last-word sit-out copy", %{conn: conn} do
      %{game: game, owner: owner, guest: guest} =
        one_miss_from_elimination_fixture(last_word?: true)

      {:ok, guest_lv, _} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      assert has_element?(owner_lv, "#match-word-progress", "Palavra 4 de 4")

      owner_lv |> element(~s|#match-keyboard button[data-letter="N"]|) |> render_click()
      owner_html = render(owner_lv)
      guest_html = render(guest_lv)

      assert has_element?(
               owner_lv,
               "#eliminated-subtitle",
               "Você gastou as 6 tentativas, lia. Era a última palavra: assista ao fim da partida."
             )

      assert has_element?(owner_lv, "#eliminated-standings", "você, fora desta palavra")

      assert has_element?(
               owner_lv,
               "#match-elimination-status",
               "Fora desta palavra. Seus 160 pts continuam valendo. Era a última palavra."
             )

      assert has_element?(
               guest_lv,
               "#match-elimination-status",
               "lia ficou fora da última palavra."
             )

      refute owner_html =~ "volta na próxima"
      refute owner_html =~ "na próxima"
      refute guest_html =~ "volta na próxima"
      refute guest_html =~ "na próxima"

      owner_lv |> element("#eliminated-watch-button") |> render_click()
      watching_html = render(owner_lv)

      assert has_element?(
               owner_lv,
               "#match-keyboard-wait-note",
               "Fora desta palavra. Acompanhe bruno ao vivo até o fim da partida."
             )

      assert has_element?(
               owner_lv,
               "#match-keyboard [data-keyboard-desktop-note]",
               "Fora desta palavra. Acompanhe bruno ao vivo até o fim da partida."
             )

      refute watching_html =~ "volta na próxima"
      refute watching_html =~ "na próxima"
    end

    defp sit_out_and_give_up(owner_lv, guest_lv, owner, expected_points) do
      owner_lv |> element(~s|#match-keyboard button[data-letter="N"]|) |> render_click()
      owner_lv |> element("#eliminated-watch-button") |> render_click()
      owner_lv |> element("#match-menu-button") |> render_click()
      owner_lv |> element("#match-menu-give-up-button") |> render_click()
      owner_lv |> element("#give-up-confirm-button") |> render_click()
      _ = render(owner_lv)
      _ = render(guest_lv)

      for lv <- [owner_lv, guest_lv] do
        assert has_element?(lv, "#match-player-#{owner.id}", "Fora")
        refute has_element?(lv, "#match-player-#{owner.id}", "Fora desta palavra")
        assert has_element?(lv, "#match-player-score-#{owner.id}", "#{expected_points} pts")
        assert has_element?(lv, "#match-player-score-#{owner.id}", "pontos travados")
        assert has_element?(lv, "#match-player-score-#{owner.id} .hero-lock-closed-micro")
      end
    end

    defp assert_gave_up_results_standing(lv, owner, word_number, closed_label) do
      assert has_element?(lv, "#match-results")
      assert has_element?(lv, "#results-standing-#{owner.id}", closed_label)

      assert has_element?(
               lv,
               "#results-standing-#{owner.id}",
               "Desistiu na palavra #{word_number} · pontos travados"
             )

      assert has_element?(lv, "#results-standing-#{owner.id} .hero-lock-closed-micro")
      refute has_element?(lv, "#results-standing-#{owner.id}", "ficou fora de")
    end

    test "sitting out then giving up locks score through results", %{conn: conn} do
      %{game: game, owner: owner, guest: guest, guest_scope: guest_scope} =
        one_miss_from_elimination_fixture()

      {:ok, guest_lv, _} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      sit_out_and_give_up(owner_lv, guest_lv, owner, 20)

      for l <- ~w(l i o v e n t o n u v e m t r o v a) do
        :ok = Games.guess(guest_scope, game.id, l)
      end

      for lv <- [owner_lv, guest_lv] do
        _ = render(lv)
        assert has_element?(lv, "#match-word-complete-stage")
        lv |> element("#word-complete-continue-button") |> render_click()
        assert_gave_up_results_standing(lv, owner, 1, "Nenhuma palavra fechada")
      end
    end

    test "sitting out then giving up on last word shows gave-up line", %{conn: conn} do
      %{game: game, owner: owner, guest: guest, guest_scope: guest_scope} =
        one_miss_from_elimination_fixture(last_word?: true)

      {:ok, guest_lv, _} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      assert has_element?(owner_lv, "#match-word-progress", "Palavra 4 de 4")

      sit_out_and_give_up(owner_lv, guest_lv, owner, 160)

      for l <- ~w(l i o), do: :ok = Games.guess(guest_scope, game.id, l)

      for lv <- [owner_lv, guest_lv] do
        _ = render(lv)
        assert has_element?(lv, "#match-word-complete-stage")
        lv |> element("#word-complete-continue-button") |> render_click()
        assert_gave_up_results_standing(lv, owner, 4, "1 palavra fechada")
      end
    end

    test "forged guesses fail while sitting out then work next word",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest, guest_scope: guest_scope} =
        one_miss_from_elimination_fixture()

      {:ok, owner_lv, _} =
        conn |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, guest_lv, _} =
        build_conn() |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      owner_lv |> element(~s|#match-keyboard button[data-letter="N"]|) |> render_click()
      _ = render(owner_lv)

      # Forged guess while sheet is open is refused quietly
      render_hook(owner_lv, "guess_letter", %{"letter" => "L", "word" => "1"})
      _ = render(owner_lv)
      _ = render(guest_lv)
      assert has_element?(owner_lv, "#match-player-score-#{owner.id}", "20 pts")
      refute has_element?(owner_lv, "#flash-error")
      assert has_element?(guest_lv, ~s|#match-keyboard button[data-letter="L"]:not([disabled])|)

      # Dismiss sheet -> forged guesses on word 1 refused quietly
      owner_lv |> element("#eliminated-watch-button") |> render_click()
      render_hook(owner_lv, "guess_letter", %{"letter" => "L", "word" => "1"})
      render_hook(owner_lv, "guess_letter", %{"letter" => "I"})
      _ = render(owner_lv)
      assert has_element?(owner_lv, "#match-player-score-#{owner.id}", "20 pts")
      refute has_element?(owner_lv, "#flash-error")

      # Dead-render (JS-off) while sitting out word 1 has disabled keys and plain back link
      dead_html =
        build_conn()
        |> log_in_player(owner)
        |> get(~p"/rooms/#{game.id}/match")
        |> html_response(200)

      dead_doc = LazyHTML.from_fragment(dead_html)
      keys = LazyHTML.query(dead_doc, "#match-keyboard button[data-letter]")
      assert Enum.count(keys) == 26
      assert LazyHTML.attribute(keys, "disabled") == List.duplicate("", 26)
      assert Enum.empty?(LazyHTML.query(dead_doc, "#match-keyboard form"))
      assert LazyHTML.attribute(LazyHTML.query(dead_doc, "#match-back-to-rooms"), "href") == ["/"]

      # Bruno completes word 1 ("lição") -> Lia returns on word 2 ("vento") with fresh 6/6 rope
      for l <- ~w(l i o), do: :ok = Games.guess(guest_scope, game.id, l)
      _ = render(owner_lv)
      owner_lv |> element("#word-complete-continue-button") |> render_click()
      assert has_element?(owner_lv, "#match-viewer-rope", "6 de 6")
      assert has_element?(owner_lv, "#match-player-score-#{owner.id}", "20 pts")

      # Bruno misses on word 2 -> Lia takes her turn and adds to her unlocked score
      :ok = Games.guess(guest_scope, game.id, "z")
      _ = render(owner_lv)
      assert has_element?(owner_lv, "h1#match-turn-heading", "Sua vez, lia!")
      owner_lv |> element(~s|#match-keyboard button[data-letter="V"]|) |> render_click()
      assert has_element?(owner_lv, "#match-player-score-#{owner.id}", "30 pts")
    end

    test "all ropes out shows unsolved sheet then fresh next word",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = one_miss_from_elimination_fixture()

      {:ok, guest_lv, _} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      # Lia takes 6th miss -> leave her sheet open to prove word_unsolved auto-clears it
      owner_lv |> element(~s|#match-keyboard button[data-letter="N"]|) |> render_click()
      _ = render(owner_lv)
      _ = render(guest_lv)
      assert has_element?(owner_lv, "#match-eliminated-stage")
      assert has_element?(owner_lv, "#match-elimination-status", "Fora desta palavra")
      assert has_element?(guest_lv, "#match-elimination-status", "lia")

      # Bruno takes 6th miss ("P") -> word 1 ends unsolved -> both get word_unsolved_stage
      guest_lv |> element(~s|#match-keyboard button[data-letter="P"]|) |> render_click()
      _ = render(owner_lv)
      _ = render(guest_lv)

      for lv <- [owner_lv, guest_lv] do
        refute has_element?(lv, "#match-eliminated-stage")
        refute has_element?(lv, "#match-all-out-stage")
        assert has_element?(lv, "#match-word-unsolved-stage")
        assert has_element?(lv, "#word-unsolved-heading", "Ninguém fechou a palavra")
        assert has_element?(lv, "#word-unsolved-word-tiles", "Palavra: L, I, Ç, Ã, O")
        assert has_element?(lv, "#word-unsolved-next-word", "bruno começa a próxima")
        assert has_element?(lv, "#word-unsolved-continue-button", "Próxima palavra")
        assert has_element?(lv, "#match-elimination-status", "LIÇÃO")
      end

      # Dismissing lands on Word 2 ("vento") with fresh 6/6 ropes and Bruno on turn
      owner_lv |> element("#word-unsolved-continue-button") |> render_click()
      refute has_element?(owner_lv, "#match-word-unsolved-stage")
      assert has_element?(owner_lv, "#match-word-progress", "Palavra 2 de 4")
      assert has_element?(owner_lv, "h1#match-turn-heading", "Vez de bruno")
      assert has_element?(owner_lv, "#match-viewer-rope", "6 de 6")
      assert has_element?(owner_lv, "#match-player-score-#{owner.id}", "20 pts")
      assert has_element?(guest_lv, "#match-word-unsolved-stage")

      # Reloading skips replaying the unsolved-word sheet
      {:ok, reloaded_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      refute has_element?(reloaded_lv, "#match-word-unsolved-stage")
      assert has_element?(reloaded_lv, "#match-word-progress", "Palavra 2 de 4")
    end

    test "all ropes out on last word shows final-word unsolved sheet and goes to results",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} =
        one_miss_from_elimination_fixture(last_word?: true)

      {:ok, guest_lv, _} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      owner_lv |> element(~s|#match-keyboard button[data-letter="N"]|) |> render_click()
      _ = render(owner_lv)
      assert has_element?(owner_lv, "#match-eliminated-stage")

      guest_lv |> element(~s|#match-keyboard button[data-letter="P"]|) |> render_click()
      owner_html = render(owner_lv)
      guest_html = render(guest_lv)

      for {lv, html} <- [{owner_lv, owner_html}, {guest_lv, guest_html}] do
        refute has_element?(lv, "#match-eliminated-stage")
        refute has_element?(lv, "#match-all-out-stage")
        assert has_element?(lv, "#match-word-unsolved-stage")

        assert has_element?(
                 lv,
                 "#word-unsolved-subtitle",
                 "A última palavra ficou sem solução."
               )

        refute html =~ "Todo mundo gastou"
        refute html =~ "Ninguém pontuou"

        assert has_element?(lv, "#word-unsolved-final-note", "Última palavra da partida!")
        assert has_element?(lv, "#word-unsolved-continue-button", "Ver placar final")
        assert has_element?(lv, "#match-elimination-status", "Última palavra da partida!")
        refute html =~ "volta na próxima"
        refute html =~ "começa a próxima"
      end

      owner_lv |> element("#word-unsolved-continue-button") |> render_click()
      refute has_element?(owner_lv, "#match-word-unsolved-stage")
      assert has_element?(owner_lv, "h1#match-results-heading", "Você venceu, lia!")
      assert has_element?(guest_lv, "#match-word-unsolved-stage")

      guest_lv |> element("#word-unsolved-continue-button") |> render_click()
      refute has_element?(guest_lv, "#match-word-unsolved-stage")
      assert has_element?(guest_lv, "h1#match-results-heading", "lia venceu!")
    end

    test "sat-out player reaches final results without locked score",
         %{conn: conn} do
      %{game: game, owner: owner, guest_scope: guest_scope} =
        one_miss_from_elimination_fixture()

      {:ok, owner_lv, _} =
        conn |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      # Lia sits out word 1; leave sheet open when Bruno completes word 1
      owner_lv |> element(~s|#match-keyboard button[data-letter="N"]|) |> render_click()
      _ = render(owner_lv)
      assert has_element?(owner_lv, "#match-eliminated-stage")

      for l <- ~w(l i o), do: :ok = Games.guess(guest_scope, game.id, l)
      _ = render(owner_lv)
      # The sit-out announcement belongs to word 1, so the live region clears at word 2
      assert elimination_status_text(owner_lv) == ""
      refute has_element?(owner_lv, "#match-eliminated-stage")
      assert has_element?(owner_lv, "#match-word-complete-stage")
      owner_lv |> element("#word-complete-continue-button") |> render_click()

      # Bruno completes remaining 3 words ("vento", "nuvem", "trovão")
      owner_scope = Scope.for_player(owner)

      for {scope, l} <-
            Enum.map(~w(v e n t o), &{guest_scope, &1}) ++
              [{owner_scope, "z"} | Enum.map(~w(n u v e m), &{guest_scope, &1})] ++
              Enum.map(~w(t r o v a), &{guest_scope, &1}),
          do: :ok = Games.guess(scope, game.id, l)

      _ = render(owner_lv)
      assert has_element?(owner_lv, "#match-word-complete-stage")

      owner_lv |> element("#word-complete-continue-button") |> render_click()
      refute has_element?(owner_lv, "#match-word-complete-stage")
      assert has_element?(owner_lv, "h1#match-results-heading", "bruno venceu!")
      assert has_element?(owner_lv, "#results-standing-#{owner.id}", "20")

      assert has_element?(
               owner_lv,
               "#results-standing-#{owner.id}",
               "Nenhuma palavra fechada · ficou fora de 1 palavra"
             )

      refute has_element?(owner_lv, "#results-standing-#{owner.id}", "pontos travados")
      refute has_element?(owner_lv, "#results-standing-#{owner.id} .hero-lock-closed-micro")
      refute has_element?(owner_lv, "#match-all-out-stage")
      refute has_element?(owner_lv, "#match-keyboard")
    end

    test "partial score stays unchanged when all ropes run out",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = one_miss_from_elimination_fixture()

      {:ok, guest_lv, _} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      owner_lv |> element(~s|#match-keyboard button[data-letter="N"]|) |> render_click()
      _ = render(owner_lv)
      guest_lv |> element(~s|#match-keyboard button[data-letter="L"]|) |> render_click()
      guest_lv |> element(~s|#match-keyboard button[data-letter="P"]|) |> render_click()

      owner_html = render(owner_lv)
      guest_html = render(guest_lv)

      for {lv, html} <- [{owner_lv, owner_html}, {guest_lv, guest_html}] do
        assert has_element?(
                 lv,
                 "#word-unsolved-subtitle",
                 "A palavra ficou sem solução. Quem continua na partida volta com a corda nova."
               )

        refute html =~ "Ninguém pontuou"
        assert has_element?(lv, "#match-player-score-#{owner.id}", "20 pts")
        assert has_element?(lv, "#match-player-score-#{guest.id}", "10 pts")
      end
    end

    test "last active give-up announces both and shows unsolved",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = one_miss_from_elimination_fixture()

      {:ok, guest_lv, _} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      # Lia sits out word 1; Bruno still has tries left and gives up
      owner_lv |> element(~s|#match-keyboard button[data-letter="N"]|) |> render_click()
      _ = render(owner_lv)
      assert has_element?(owner_lv, "#match-eliminated-stage")

      guest_lv |> element("#match-menu-button") |> render_click()
      guest_lv |> element("#match-menu-give-up-button") |> render_click()
      guest_lv |> element("#give-up-confirm-button") |> render_click()

      owner_html = render(owner_lv)
      guest_html = render(guest_lv)

      for {lv, html} <- [{owner_lv, owner_html}, {guest_lv, guest_html}] do
        assert has_element?(lv, "#match-word-unsolved-stage")

        assert has_element?(
                 lv,
                 "#word-unsolved-subtitle",
                 "A palavra ficou sem solução. Quem continua na partida volta com a corda nova."
               )

        refute html =~ "Todo mundo gastou"
        refute html =~ "Ninguém pontuou"
      end

      assert elimination_status_text(owner_lv) ==
               "bruno desistiu da partida com 0 pts travados. Ninguém fechou a palavra LIÇÃO. lia começa a próxima."
    end

    test "last-word give-up announces both and shows final copy",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} =
        one_miss_from_elimination_fixture(last_word?: true)

      {:ok, guest_lv, _} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      owner_lv |> element(~s|#match-keyboard button[data-letter="N"]|) |> render_click()
      _ = render(owner_lv)

      guest_lv |> element("#match-menu-button") |> render_click()
      guest_lv |> element("#match-menu-give-up-button") |> render_click()
      guest_lv |> element("#give-up-confirm-button") |> render_click()

      owner_html = render(owner_lv)
      guest_html = render(guest_lv)

      for {lv, html} <- [{owner_lv, owner_html}, {guest_lv, guest_html}] do
        assert has_element?(lv, "#match-word-unsolved-stage")

        assert has_element?(
                 lv,
                 "#word-unsolved-subtitle",
                 "A última palavra ficou sem solução."
               )

        refute html =~ "Todo mundo gastou"
        refute html =~ "Ninguém pontuou"
      end

      assert elimination_status_text(owner_lv) ==
               "bruno desistiu da partida com 120 pts travados. Ninguém fechou a palavra LIÇÃO. Última palavra da partida!"
    end
  end

  describe "in-game menu and give up" do
    defp menu_match_fixture do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      cat = insert(:category, name: "Escola", language: "pt")

      for text <- ["lição", "vento", "nuvem", "trovão"],
          do: insert(:word, text: text, category: cat, hint: "Tarefa secreta")

      {:ok, game} =
        Games.create_game(owner.id, %{
          name: "Sala Menu",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      owner_scope = Scope.for_player(owner)
      guest_scope = Scope.for_player(guest)
      {:ok, :joined} = Games.join_room(guest_scope, game.id)

      fix_match_draw(
        player_order: [owner.id, guest.id],
        word_order: ["lição", "vento", "nuvem", "trovão"]
      )

      :ok = Games.start_game(owner_scope, game.id)
      :ok = Games.guess(owner_scope, game.id, "c")
      :ok = Games.guess(owner_scope, game.id, "a")

      %{
        game: game,
        owner: owner,
        guest: guest,
        owner_scope: owner_scope,
        guest_scope: guest_scope
      }
    end

    test "menu shows rules, cancel changes nothing, confirm locks points, moves turn, lands on watching board with neutral copy and notice, reload skips replay, and syncs live",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = menu_match_fixture()

      {:ok, owner_lv, _} =
        conn |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, guest_lv, _} =
        build_conn() |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      # Menu button exists in match header with aria-label and aria-expanded="false"
      assert has_element?(
               owner_lv,
               ~s|#match-menu-button[aria-label="Menu da partida"][aria-haspopup="dialog"][aria-expanded="false"]|,
               "Menu da partida"
             )

      refute has_element?(owner_lv, "#match-menu-sheet")
      refute has_element?(owner_lv, "#match-give-up-sheet")

      # Open menu -> shows rules and Desistir da partida; guesses are paused while menu is open
      owner_lv |> element("#match-menu-button") |> render_click()
      assert has_element?(owner_lv, ~s|#match-menu-button[aria-expanded="true"]|)
      assert has_element?(owner_lv, "#match-menu-sheet")
      assert has_element?(owner_lv, "#match-menu-sheet-close")

      assert has_element?(
               owner_lv,
               "#match-menu-rules",
               "10 pontos por letra e você joga de novo."
             )

      assert has_element?(owner_lv, "#match-menu-rules", "a corda desgasta e a vez passa.")

      assert has_element?(
               owner_lv,
               "#match-menu-rules",
               "bônus de 10 por letra e corda nova."
             )

      assert has_element?(
               owner_lv,
               "#match-menu-rules",
               "A ordem gira a cada palavra: quem vem depois na ordem começa a próxima."
             )

      assert has_element?(owner_lv, "#match-menu-give-up-button", "Desistir da partida")

      render_hook(owner_lv, "guess_letter", %{"letter" => "L", "word" => "1"})
      assert has_element?(owner_lv, "#match-player-score-#{owner.id}", "20 pts")

      # Choose give up -> confirmation opens showing locked points; menu closes
      owner_lv |> element("#match-menu-give-up-button") |> render_click()
      refute has_element?(owner_lv, "#match-menu-sheet")
      assert has_element?(owner_lv, "#match-give-up-sheet")
      assert has_element?(owner_lv, "#give-up-heading", "Desistir da partida?")

      assert has_element?(
               owner_lv,
               "#give-up-description",
               "Você fica fora até o fim desta partida e seus 20 pontos ficam travados. Não dá para voltar."
             )

      # Cancel -> returns to board and changes nothing
      owner_lv |> element("#give-up-cancel-button") |> render_click()
      refute has_element?(owner_lv, "#match-give-up-sheet")
      assert has_element?(owner_lv, ~s|#match-menu-button[aria-expanded="false"]|)
      assert has_element?(owner_lv, "h1#match-turn-heading", "Sua vez, lia!")
      assert has_element?(owner_lv, "#match-viewer-rope", "6 de 6")
      assert has_element?(owner_lv, "#match-player-score-#{owner.id}", "20 pts")
      assert has_element?(owner_lv, ~s|#match-keyboard[data-disabled="false"]|)
      refute has_element?(owner_lv, "#match-give-up-notice")
      assert has_element?(guest_lv, "h1#match-turn-heading", "Vez de lia")

      # Open menu -> ask give up -> confirm
      owner_lv |> element("#match-menu-button") |> render_click()
      owner_lv |> element("#match-menu-give-up-button") |> render_click()
      owner_lv |> element("#give-up-confirm-button") |> render_click()
      _ = render(owner_lv)
      _ = render(guest_lv)

      # Player 1 lands directly on watching board (not Eliminado sheet) with neutral wait copy, notice, and locked score
      refute has_element?(owner_lv, "#match-give-up-sheet")
      refute has_element?(owner_lv, "#match-eliminated-stage")

      assert has_element?(
               owner_lv,
               "#match-give-up-notice",
               "Você desistiu. Seus pontos ficaram travados."
             )

      assert has_element?(
               owner_lv,
               "h1#match-turn-heading",
               "Você está assistindo · vez de bruno"
             )

      assert has_element?(owner_lv, "#match-player-#{owner.id}", "Fora")
      assert has_element?(owner_lv, "#match-player-score-#{owner.id}", "20 pts")
      assert has_element?(owner_lv, "#match-player-score-#{owner.id}", "pontos travados")
      assert has_element?(owner_lv, ~s|#match-keyboard[data-disabled="true"]|)

      assert has_element?(
               owner_lv,
               "#match-keyboard-wait-note",
               "Você está fora. Você acompanha as letras de bruno ao vivo."
             )

      refute has_element?(owner_lv, "#match-keyboard-wait-note", "corda rompeu")

      # Reloading while :player_gave_up is STILL the latest tick does not replay the notice and keeps neutral copy
      {:ok, reloaded_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      refute has_element?(reloaded_lv, "#match-give-up-notice")

      assert has_element?(
               reloaded_lv,
               "h1#match-turn-heading",
               "Você está assistindo · vez de bruno"
             )

      assert has_element?(
               reloaded_lv,
               "#match-keyboard-wait-note",
               "Você está fora. Você acompanha as letras de bruno ao vivo."
             )

      refute has_element?(reloaded_lv, "#match-keyboard-wait-note", "corda rompeu")

      # Player 2 sees it live with no reload, gets turn, and gets sr-only announcement
      refute has_element?(guest_lv, "#match-give-up-notice")
      refute has_element?(guest_lv, "#match-eliminated-stage")
      assert has_element?(guest_lv, "h1#match-turn-heading", "Sua vez, bruno!")
      assert has_element?(guest_lv, "#match-player-#{owner.id}", "Fora")
      assert has_element?(guest_lv, "#match-player-score-#{owner.id}", "20 pts")
      assert has_element?(guest_lv, "#match-player-score-#{owner.id}", "pontos travados")

      assert has_element?(
               guest_lv,
               "#match-elimination-status",
               "lia desistiu da partida com 20 pts travados."
             )

      # Out player can still open the menu to read rules without Desistir da partida, and close via close_match_menu
      owner_lv |> element("#match-menu-button") |> render_click()
      assert has_element?(owner_lv, "#match-menu-sheet")
      assert has_element?(owner_lv, "#match-menu-sheet-close")
      assert has_element?(owner_lv, "#match-menu-rules", "Acertou:")
      refute has_element?(owner_lv, "#match-menu-give-up-button")
      render_hook(owner_lv, "close_match_menu", %{})
      refute has_element?(owner_lv, "#match-menu-sheet")

      # Next guess by Bruno clears Lia's transient give-up notice while keeping neutral wait copy
      guest_lv |> element(~s|#match-keyboard button[data-letter="L"]|) |> render_click()
      _ = render(owner_lv)
      refute has_element?(owner_lv, "#match-give-up-notice")
      assert has_element?(owner_lv, "#match-player-score-#{guest.id}", "10 pts")

      assert has_element?(
               owner_lv,
               "#match-keyboard-wait-note",
               "Você está fora. Você acompanha as letras de bruno ao vivo."
             )
    end

    test "non-turn give-up keeps turn; last remaining player giving up ends match with all-out state for everyone",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = menu_match_fixture()

      {:ok, owner_lv, _} =
        conn |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, guest_lv, _} =
        build_conn() |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      # Bruno (NOT on turn) gives up -> turn stays on Lia
      guest_lv |> element("#match-menu-button") |> render_click()
      guest_lv |> element("#match-menu-give-up-button") |> render_click()
      guest_lv |> element("#give-up-confirm-button") |> render_click()
      _ = render(owner_lv)
      _ = render(guest_lv)

      assert has_element?(owner_lv, "h1#match-turn-heading", "Sua vez, lia!")
      assert has_element?(owner_lv, "#match-player-#{guest.id}", "Fora")
      assert has_element?(guest_lv, "h1#match-turn-heading", "Você está assistindo · vez de lia")

      # Lia (last remaining player) gives up -> both views show Todo mundo caiu!
      owner_lv |> element("#match-menu-button") |> render_click()
      owner_lv |> element("#match-menu-give-up-button") |> render_click()
      owner_lv |> element("#give-up-confirm-button") |> render_click()
      _ = render(owner_lv)
      _ = render(guest_lv)

      for lv <- [owner_lv, guest_lv] do
        refute has_element?(lv, "#match-give-up-sheet")
        refute has_element?(lv, "#match-give-up-notice")
        refute has_element?(lv, "#match-keyboard")
        assert has_element?(lv, "#match-all-out-stage h2#all-out-heading", "Todo mundo caiu!")

        assert has_element?(
                 lv,
                 "#all-out-subtitle",
                 "Ninguém sobrou para fechar a palavra. lia termina na frente com 20 pontos."
               )
      end
    end

    test "confirm requires open confirmation sheet, crafted params only affect scoped actor, late/repeat confirms are refused, and dead-render fails safely",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = menu_match_fixture()

      # Dead-render (JS-off) fails safely: menu trigger is <button type="button"> outside any form
      dead_html =
        conn
        |> log_in_player(owner)
        |> get(~p"/rooms/#{game.id}/match")
        |> html_response(200)

      dead_doc = LazyHTML.from_fragment(dead_html)
      menu_btn = LazyHTML.query(dead_doc, "#match-menu-button")
      assert Enum.count(menu_btn) == 1
      assert LazyHTML.attribute(menu_btn, "type") == ["button"]
      assert LazyHTML.attribute(menu_btn, "aria-label") == ["Menu da partida"]
      assert Enum.empty?(LazyHTML.query(dead_doc, "header[data-match-header] form"))

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, guest_lv, _} =
        build_conn() |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      # Forged ask_give_up and confirm_give_up without opening the corresponding sheet leave state unchanged
      render_hook(owner_lv, "ask_give_up", %{})
      refute has_element?(owner_lv, "#match-give-up-sheet")

      render_hook(owner_lv, "confirm_give_up", %{})
      _ = render(owner_lv)
      _ = render(guest_lv)
      assert has_element?(owner_lv, "h1#match-turn-heading", "Sua vez, lia!")
      assert has_element?(owner_lv, "#match-viewer-rope", "6 de 6")
      assert has_element?(owner_lv, "#match-player-score-#{owner.id}", "20 pts")
      refute has_element?(owner_lv, "#match-player-#{owner.id}", "Fora")
      assert has_element?(guest_lv, "h1#match-turn-heading", "Vez de lia")

      # Confirm received after Cancel also changes nothing
      owner_lv |> element("#match-menu-button") |> render_click()
      owner_lv |> element("#match-menu-give-up-button") |> render_click()
      owner_lv |> element("#give-up-cancel-button") |> render_click()
      render_hook(owner_lv, "confirm_give_up", %{})
      _ = render(owner_lv)
      assert has_element?(owner_lv, "h1#match-turn-heading", "Sua vez, lia!")
      assert has_element?(owner_lv, "#match-viewer-rope", "6 de 6")
      refute has_element?(owner_lv, "#match-player-#{owner.id}", "Fora")

      # With confirmation open, crafted params naming guest still only give up the scoped actor (owner)
      owner_lv |> element("#match-menu-button") |> render_click()
      owner_lv |> element("#match-menu-give-up-button") |> render_click()

      render_hook(owner_lv, "confirm_give_up", %{
        "player_id" => guest.id,
        "game_id" => Ecto.UUID.generate()
      })

      _ = render(owner_lv)
      _ = render(guest_lv)

      assert has_element?(owner_lv, "#match-player-#{owner.id}", "Fora")
      assert has_element?(guest_lv, "h1#match-turn-heading", "Sua vez, bruno!")

      # Already-out owner forging ask_give_up (even with menu open) or confirm_give_up is quietly refused
      owner_lv |> element("#match-menu-button") |> render_click()
      render_hook(owner_lv, "ask_give_up", %{})
      refute has_element?(owner_lv, "#match-give-up-sheet")

      render_hook(owner_lv, "confirm_give_up", %{})
      _ = render(owner_lv)
      refute has_element?(owner_lv, "#flash-error")
      assert has_element?(guest_lv, "h1#match-turn-heading", "Sua vez, bruno!")

      # Word completion auto-clears an open confirmation sheet, and a late confirm afterwards does NOT concede
      guest_lv |> element("#match-menu-button") |> render_click()
      guest_lv |> element("#match-menu-give-up-button") |> render_click()
      assert has_element?(guest_lv, "#match-give-up-sheet")

      for l <- ~w(l i o), do: :ok = Games.guess(Scope.for_player(guest), game.id, l)
      _ = render(guest_lv)
      refute has_element?(guest_lv, "#match-give-up-sheet")
      assert has_element?(guest_lv, "#match-word-complete-stage")

      render_hook(guest_lv, "confirm_give_up", %{})
      _ = render(guest_lv)
      refute has_element?(guest_lv, "#match-player-#{guest.id}", "Fora")
      assert has_element?(guest_lv, "#match-word-complete-stage")
    end

    # MAX-84: the menu sheet is still closing when the confirmation opens, and a tap on
    # Desistir there makes its click-away send the menu's close before confirm_give_up.
    test "a close from the menu sheet once the confirmation is open keeps the give-up",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = menu_match_fixture()

      {:ok, owner_lv, _} =
        conn |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, guest_lv, _} =
        build_conn() |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      owner_lv |> element("#match-menu-button") |> render_click()
      owner_lv |> element("#match-menu-give-up-button") |> render_click()

      render_hook(owner_lv, "close_match_menu", %{"sheet" => "list"})
      assert has_element?(owner_lv, "#match-give-up-sheet")

      owner_lv |> element("#give-up-confirm-button") |> render_click()
      _ = render(owner_lv)
      _ = render(guest_lv)

      assert has_element?(owner_lv, "#match-player-#{owner.id}", "Fora")

      assert has_element?(
               owner_lv,
               "h1#match-turn-heading",
               "Você está assistindo · vez de bruno"
             )

      assert has_element?(guest_lv, "h1#match-turn-heading", "Sua vez, bruno!")
    end

    test "each sheet's close only closes that sheet", %{conn: conn} do
      %{game: game, owner: owner} = menu_match_fixture()

      {:ok, owner_lv, _} =
        conn |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      owner_lv |> element("#match-menu-button") |> render_click()
      render_hook(owner_lv, "close_match_menu", %{"sheet" => "confirm"})
      assert has_element?(owner_lv, "#match-menu-sheet")

      render_hook(owner_lv, "close_match_menu", %{"sheet" => "list"})
      refute has_element?(owner_lv, "#match-menu-sheet")

      owner_lv |> element("#match-menu-button") |> render_click()
      owner_lv |> element("#match-menu-give-up-button") |> render_click()
      render_hook(owner_lv, "close_match_menu", %{"sheet" => "confirm"})
      refute has_element?(owner_lv, "#match-give-up-sheet")
      refute has_element?(owner_lv, "#match-menu-sheet")
    end
  end

  describe "desktop move log" do
    test "live moves stream newest-first on both players without reload, survive reload and word transitions, and appear after dismissing draw",
         %{conn: conn} do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      cat = insert(:category, name: "Escola", language: "pt")

      for text <- ["lição", "vento", "nuvem", "trovão"],
          do: insert(:word, text: text, category: cat, hint: "Dica secreta")

      {:ok, game} =
        Games.create_game(owner.id, %{
          name: "Noite de palavras",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)

      fix_match_draw(
        player_order: [guest.id, owner.id],
        word_order: ["lição", "vento", "nuvem", "trovão"]
      )

      owner_conn = log_in_player(conn, owner)
      guest_conn = log_in_player(build_conn(), guest)
      {:ok, owner_lobby, _} = live(owner_conn, ~p"/rooms/#{game.id}")
      {:ok, guest_lobby, _} = live(guest_conn, ~p"/rooms/#{game.id}")

      {:ok, owner_lv, _} =
        owner_lobby
        |> element("#start-match-button")
        |> render_click()
        |> follow_redirect(owner_conn, ~p"/rooms/#{game.id}/match?draw=1")

      {:ok, guest_lv, _} =
        follow_redirect(
          {:error,
           {:live_redirect,
            %{
              to: ~p"/rooms/#{game.id}/match?draw=1",
              flash: assert_redirect(guest_lobby, ~p"/rooms/#{game.id}/match?draw=1")
            }}},
          guest_conn
        )

      _ = render_async(owner_lv)
      _ = render_async(guest_lv)

      # Guest dismisses draw first and sees empty log; owner stays on draw screen
      guest_lv |> element("#draw-continue-button") |> render_click()
      assert has_element?(guest_lv, "#match-move-log-panel")
      assert has_element?(guest_lv, "#match-move-log-heading", "Lances")
      assert has_element?(guest_lv, "#match-move-log-empty", "Nenhum lance ainda.")
      refute has_element?(guest_lv, "#match-move-log > li[data-move-tick]")

      # Guest hits C (+10) while owner is still on the draw screen
      guest_lv |> element(~s|#match-keyboard button[data-letter="C"]|) |> render_click()

      # Owner dismisses draw now -> immediately sees the move made while on draw screen
      owner_lv |> element("#draw-continue-button") |> render_click()

      for lv <- [guest_lv, owner_lv] do
        doc = LazyHTML.from_fragment(render(lv))
        items = LazyHTML.query(doc, "#match-move-log > li[data-move-tick]")
        assert Enum.count(items) == 1
        assert LazyHTML.text(items) =~ "bruno"
        assert LazyHTML.text(items) =~ "chutou C"
        assert LazyHTML.text(items) =~ "+10"
      end

      # Guest misses Z (errou -> turn passes to owner), then owner misses X (errou) ->
      # newest-first on both LiveViews with no reload
      guest_lv |> element(~s|#match-keyboard button[data-letter="Z"]|) |> render_click()
      owner_lv |> element(~s|#match-keyboard button[data-letter="X"]|) |> render_click()

      expected_rows = [
        {"lia", "chutou X", "errou"},
        {"bruno", "chutou Z", "errou"},
        {"bruno", "chutou C", "+10"}
      ]

      for lv <- [guest_lv, owner_lv] do
        html = render(lv)
        refute String.downcase(html) =~ "lição"
        refute String.downcase(html) =~ "vento"
        assert has_element?(lv, "#match-word-hint", "Dica secreta")

        items =
          html
          |> LazyHTML.from_fragment()
          |> LazyHTML.query("#match-move-log > li[data-move-tick]")
          |> Enum.map(&LazyHTML.text/1)

        assert length(items) == 3

        for {text, {who, action, res}} <- Enum.zip(items, expected_rows) do
          assert text =~ who
          assert text =~ action
          assert text =~ res
        end
      end

      # Reload restores all moves made so far from server state in exact newest-first order
      {:ok, reloaded_lv, reloaded_html} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      assert has_element?(reloaded_lv, "#match-move-log-panel")

      reloaded_items =
        reloaded_html
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#match-move-log > li[data-move-tick]")
        |> Enum.map(&LazyHTML.text/1)

      assert length(reloaded_items) == 3

      for {text, {who, action, res}} <- Enum.zip(reloaded_items, expected_rows) do
        assert text =~ who
        assert text =~ action
        assert text =~ res
      end

      # Non-participant still cannot access the match or its move log
      outsider = insert(:player, username: "caio")

      assert {:error, {:live_redirect, %{to: redirect_to}}} =
               build_conn() |> log_in_player(outsider) |> live_loaded(~p"/rooms/#{game.id}/match")

      assert redirect_to == ~p"/rooms/#{game.id}/join"
    end
  end

  describe "final standings screen" do
    test "finishing the final word opens final-word sheet, dismissing shows identical standings, podium, completed words and back button, and reload preserves standings",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = completion_match_fixture()
      guest_scope = Scope.for_player(guest)
      owner_scope = Scope.for_player(owner)

      # Finish words 1..3 and leave word 4 ("céu") one letter ("u") from complete
      for {scope, l} <-
            Enum.map(~w(l i c a o), &{guest_scope, &1}) ++
              [{owner_scope, "z"} | Enum.map(~w(v e n t o), &{guest_scope, &1})] ++
              Enum.map(~w(n u v e m), &{guest_scope, &1}) ++
              [{owner_scope, "z"} | Enum.map(~w(c e), &{guest_scope, &1})],
          do: :ok = Games.guess(scope, game.id, l)

      {:ok, guest_lv, _} =
        conn |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, owner_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      guest_lv |> element(~s|#match-keyboard button[data-letter="U"]|) |> render_click()

      for lv <- [guest_lv, owner_lv] do
        _ = render(lv)
        assert has_element?(lv, "#match-word-complete-stage")
        lv |> element("#word-complete-continue-button") |> render_click()
        refute has_element?(lv, "#match-word-complete-stage")
        refute has_element?(lv, "#match-keyboard")
        assert has_element?(lv, "#match-results")
        assert has_element?(lv, "#results-podium")
        assert has_element?(lv, "#results-standing-#{guest.id}[data-rank='1']", "bruno")
        assert has_element?(lv, "#results-standing-#{owner.id}[data-rank='2']", "lia")
        assert has_element?(lv, "#results-words-list", "LIÇÃO")
        assert has_element?(lv, "#results-words-list", "CÉU")
        assert has_element?(lv, ~s|a#results-back-to-rooms[href="/"]|, "Ver outras salas")
      end

      assert has_element?(guest_lv, "h1#match-results-heading", "Você venceu, bruno!")
      assert has_element?(owner_lv, "h1#match-results-heading", "bruno venceu!")
      assert page_title(owner_lv) =~ "Resultado"

      # Reloading lands directly on the exact same standings without replaying Cura
      {:ok, reloaded_lv, _} =
        build_conn() |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      refute has_element?(reloaded_lv, "#match-word-complete-stage")
      assert has_element?(reloaded_lv, "h1#match-results-heading", "bruno venceu!")
      assert has_element?(reloaded_lv, "#results-standing-#{guest.id}[data-rank='1']", "bruno")
      assert has_element?(reloaded_lv, "#results-standing-#{owner.id}[data-rank='2']", "lia")
      assert has_element?(reloaded_lv, "#results-words-list", "CÉU")
      assert has_element?(reloaded_lv, ~s|a#results-back-to-rooms[href="/"]|)
    end

    test "tied players share rank 1 and appear in drawn turn order", %{conn: conn} do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      third = insert(:player, username: "caio")
      cat = insert(:category, name: "Clima", language: "pt")

      for text <- ~w(sol mar lua céu paz luz), do: insert(:word, text: text, category: cat)

      {:ok, game} =
        Games.create_game(owner.id, %{
          name: "Empate",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
      {:ok, :joined} = Games.join_room(Scope.for_player(third), game.id)

      fix_match_draw(
        player_order: [guest.id, owner.id, third.id],
        word_order: ~w(sol mar lua céu paz luz)
      )

      :ok = Games.start_game(Scope.for_player(owner), game.id)

      # Bruno completes "sol" (60 pts), misses 'z'; Lia completes "mar" (60 pts);
      # then all three give up -> tie 60, 60, 0
      guest_scope = Scope.for_player(guest)
      owner_scope = Scope.for_player(owner)
      third_scope = Scope.for_player(third)

      for l <- ~w(s o l), do: :ok = Games.guess(guest_scope, game.id, l)
      for l <- ~w(m a r), do: :ok = Games.guess(owner_scope, game.id, l)
      :ok = Games.give_up_game(guest_scope, game.id)
      :ok = Games.give_up_game(owner_scope, game.id)
      :ok = Games.give_up_game(third_scope, game.id)

      {:ok, lv, html} =
        conn |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      assert has_element?(lv, "h1#match-results-heading", "Todo mundo caiu!")
      assert has_element?(lv, "#results-standing-#{guest.id}[data-rank='1']", "bruno")
      assert has_element?(lv, "#results-standing-#{guest.id}", "1 palavra fechada")

      assert has_element?(
               lv,
               "#results-standing-#{guest.id}",
               "Desistiu na palavra 3 · pontos travados"
             )

      assert has_element?(lv, "#results-standing-#{owner.id}[data-rank='1']", "lia")
      assert has_element?(lv, "#results-standing-#{owner.id}", "1 palavra fechada")

      assert has_element?(
               lv,
               "#results-standing-#{owner.id}",
               "Desistiu na palavra 3 · pontos travados"
             )

      assert has_element?(lv, "#results-standing-#{third.id}[data-rank='3']", "caio")
      assert has_element?(lv, "#results-standing-#{third.id}", "Nenhuma palavra fechada")

      assert has_element?(
               lv,
               "#results-standing-#{third.id}",
               "Desistiu na palavra 3 · pontos travados"
             )

      doc = LazyHTML.from_fragment(html)
      order = LazyHTML.attribute(LazyHTML.query(doc, "#results-standings-list > li"), "id")

      assert order == [
               "results-standing-#{guest.id}",
               "results-standing-#{owner.id}",
               "results-standing-#{third.id}"
             ]
    end
  end

  describe "rematch from results" do
    defp finished_results_fixture do
      %{game: game, owner: owner, guest: guest} = completion_match_fixture()
      guest_scope = Scope.for_player(guest)
      owner_scope = Scope.for_player(owner)

      for {scope, l} <-
            Enum.map(~w(l i c a o), &{guest_scope, &1}) ++
              [{owner_scope, "z"} | Enum.map(~w(v e n t o), &{guest_scope, &1})] ++
              Enum.map(~w(n u v e m), &{guest_scope, &1}) ++
              [{owner_scope, "z"} | Enum.map(~w(c e u), &{guest_scope, &1})],
          do: :ok = Games.guess(scope, game.id, l)

      %{game: game, owner: owner, guest: guest}
    end

    test "owner returns the group to the lobby with reset scores and ropes, non-owner follows live, reload shows the lobby, and match 2 plays normally",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = finished_results_fixture()
      owner_conn = log_in_player(conn, owner)
      guest_conn = log_in_player(build_conn(), guest)

      {:ok, owner_lv, _} = live_loaded(owner_conn, ~p"/rooms/#{game.id}/match")
      {:ok, guest_lv, _} = live_loaded(guest_conn, ~p"/rooms/#{game.id}/match")

      assert has_element?(owner_lv, "#results-rematch-button", "Jogar de novo")
      assert has_element?(owner_lv, ~s|a#results-back-to-rooms[href="/"]|, "Ver outras salas")
      refute has_element?(owner_lv, "#results-waiting-status")

      assert has_element?(guest_lv, "#results-waiting-status", "Esperando lia reiniciar a sala")
      assert has_element?(guest_lv, ~s|a#results-back-to-rooms[href="/"]|, "Ver outras salas")
      refute has_element?(guest_lv, "#results-rematch-button")

      # Owner clicks Jogar de novo -> owner and live-mounted guest both navigate to lobby
      {:ok, owner_lobby, _} =
        owner_lv
        |> element("#results-rematch-button")
        |> render_click()
        |> follow_redirect(owner_conn, ~p"/rooms/#{game.id}")

      assert_redirect(guest_lv, ~p"/rooms/#{game.id}")
      {:ok, guest_lobby, _} = live(guest_conn, ~p"/rooms/#{game.id}")

      assert has_element?(owner_lobby, "#start-match-button")
      assert has_element?(guest_lobby, "#room-waiting-status", "Esperando lia começar")

      # Reloading /match after rematch redirects to the lobby
      assert {:error, {:live_redirect, %{to: redirect_to}}} =
               build_conn() |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      assert redirect_to == ~p"/rooms/#{game.id}"

      # Scores and ropes are reset on the server
      summary = GameServer.get_game(game.id)
      assert summary.game_status == :lobby

      Enum.each(summary.players, fn {_pos, gp} ->
        assert gp.score == 0
        assert gp.lives == 6
        assert gp.status == :alive
      end)

      # Match 2 starts from lobby, displays 0 pts and 6/6 ropes, accepts guesses, and ends normally
      fix_match_draw(
        player_order: [owner.id, guest.id],
        word_order: ["céu", "vento", "nuvem", "lição"]
      )

      {:ok, owner_m2, _} =
        owner_lobby
        |> element("#start-match-button")
        |> render_click()
        |> follow_redirect(owner_conn, ~p"/rooms/#{game.id}/match?draw=1")

      _ = render_async(owner_m2)
      owner_m2 |> element("#draw-continue-button") |> render_click()
      assert has_element?(owner_m2, "#match-player-score-#{owner.id}", "0 pts")
      assert has_element?(owner_m2, "#match-player-score-#{guest.id}", "0 pts")
      assert has_element?(owner_m2, "#match-viewer-rope", "6 de 6")

      owner_m2 |> element(~s|#match-keyboard button[data-letter="C"]|) |> render_click()
      assert has_element?(owner_m2, "#match-player-score-#{owner.id}", "10 pts")
    end

    test "forged non-owner or mid-match restart_match is refused, and the dead render fails safely",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = finished_results_fixture()

      # JS-off dead render: button type="button" outside any form, working back link
      dead_html =
        conn
        |> log_in_player(owner)
        |> get(~p"/rooms/#{game.id}/match")
        |> html_response(200)

      dead_doc = LazyHTML.from_fragment(dead_html)
      rematch_btn = LazyHTML.query(dead_doc, "button#results-rematch-button")
      assert Enum.count(rematch_btn) == 1
      assert LazyHTML.attribute(rematch_btn, "type") == ["button"]
      assert Enum.empty?(LazyHTML.query(dead_doc, "#results-actions form"))

      assert LazyHTML.attribute(LazyHTML.query(dead_doc, "a#results-back-to-rooms"), "href") == [
               "/"
             ]

      {:ok, guest_lv, _} =
        build_conn() |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      render_hook(guest_lv, "restart_match", %{"owner_id" => owner.id})
      assert has_element?(guest_lv, "#flash-error", "Apenas quem comanda a sala")
      assert {:ok, %{status: :finished}} = Games.get_match_view(Scope.for_player(guest), game.id)

      # Forged restart_match while :playing is refused silently
      %{game: live_game, owner: live_owner} =
        started_room_fixture(owner_name: "caio", guest_name: "duda")

      {:ok, live_lv, _} =
        build_conn() |> log_in_player(live_owner) |> live_loaded(~p"/rooms/#{live_game.id}/match")

      render_hook(live_lv, "restart_match", %{})

      assert {:ok, %{status: :playing}} =
               Games.get_match_view(Scope.for_player(live_owner), live_game.id)
    end

    test "restart_match leaves the socket unchanged while the match is not loaded" do
      for assigns <- [%{match: nil, match_state: :loading}, %{match: nil, match_state: :failed}] do
        socket = %Phoenix.LiveView.Socket{assigns: Map.put(assigns, :__changed__, %{})}

        assert {:noreply, ^socket} = ForkaWeb.MatchLive.handle_event("restart_match", %{}, socket)
      end
    end

    test "owner seated in another room is refused with a flash; non-owner seated elsewhere is dropped and redirected home",
         %{conn: conn} do
      %{game: game, owner: owner, guest: guest} = finished_results_fixture()
      owner_scope = Scope.for_player(owner)
      guest_scope = Scope.for_player(guest)

      # Case 1: Owner creates another active room -> clicking Jogar de novo is refused
      {:ok, other_owner_room} =
        Games.create_room(owner_scope, %{name: "Outra do dono", max_players: 4})

      {:ok, owner_lv, _} =
        conn |> log_in_player(owner) |> live_loaded(~p"/rooms/#{game.id}/match")

      {:ok, guest_lv, _} =
        build_conn() |> log_in_player(guest) |> live_loaded(~p"/rooms/#{game.id}/match")

      owner_lv |> element("#results-rematch-button") |> render_click()
      assert has_element?(owner_lv, "#flash-error", "Você já está em outra sala")
      assert {:ok, %{status: :finished}} = Games.get_match_view(owner_scope, game.id)
      assert has_element?(guest_lv, "#match-results")

      # Owner leaves other room, while guest joins a different active room
      :ok = Games.leave_game(owner_scope, other_owner_room.id, confirm: :archive)

      {:ok, guest_other_room} =
        Games.create_room(guest_scope, %{name: "Sala do Bruno", max_players: 4})

      # Case 2: Owner clicks Jogar de novo -> owner enters lobby, dropped guest's results tab redirects to /
      owner_lv |> element("#results-rematch-button") |> render_click()
      assert_redirect(owner_lv, ~p"/rooms/#{game.id}")

      flash = assert_redirect(guest_lv, ~p"/")
      assert flash["info"] =~ "Você já está em outra sala"

      guest_other_id = guest_other_room.id
      assert {:ok, %{id: ^guest_other_id}} = Games.current_seat(guest_scope)
      assert {:ok, %{player_count: 1}} = Games.get_room_lobby(owner_scope, game.id)
    end
  end

  describe "confetti on a fresh finish" do
    # Lia and Bruno close two three-letter words each: a tie, with "U" left to guess.
    defp tie_match_fixture do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      cat = insert(:category, name: "Clima", language: "pt")
      words = ~w(sol mar lua céu)
      for text <- words, do: insert(:word, text: text, category: cat)

      {:ok, game} =
        Games.create_game(owner.id, %{
          name: "Empate",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      owner_scope = Scope.for_player(owner)
      guest_scope = Scope.for_player(guest)
      {:ok, :joined} = Games.join_room(guest_scope, game.id)
      fix_match_draw(player_order: [guest.id, owner.id], word_order: words)
      :ok = Games.start_game(owner_scope, game.id)
      play_tie_to_last_letter(game, owner_scope, guest_scope)

      %{
        game: game,
        owner: owner,
        guest: guest,
        owner_scope: owner_scope,
        guest_scope: guest_scope
      }
    end

    defp play_tie_to_last_letter(game, owner_scope, guest_scope) do
      for {scope, letters} <- [
            {guest_scope, ~w(s o l)},
            {owner_scope, ~w(m a r)},
            {guest_scope, ~w(l u a)},
            {owner_scope, ~w(c e)}
          ],
          letter <- letters,
          do: :ok = Games.guess(scope, game.id, letter)
    end

    defp open_match(player, game) do
      {:ok, lv, _} =
        build_conn() |> log_in_player(player) |> live_loaded(~p"/rooms/#{game.id}/match")

      lv
    end

    test "AC-03, EDGE-01: a tie drops confetti for every player once the last sheet closes, and never after a reload" do
      %{game: game, owner: owner, guest: guest, owner_scope: owner_scope} = tie_match_fixture()
      lvs = [open_match(owner, game), open_match(guest, game)]

      :ok = Games.guess(owner_scope, game.id, "u")

      for lv <- lvs do
        assert has_element?(lv, "#match-word-complete-stage")
        assert has_element?(lv, "#match-results")
        refute has_element?(lv, "#results-confetti")

        lv |> element("#word-complete-continue-button") |> render_click()
        assert has_element?(lv, "#results-confetti")
      end

      reloaded = open_match(owner, game)
      assert has_element?(reloaded, "#match-results")
      refute has_element?(reloaded, "#results-confetti")
    end

    test "EDGE-03: when every rope snaps on the last word, neither player sees confetti" do
      %{
        game: game,
        owner: owner,
        guest: guest,
        owner_scope: owner_scope,
        guest_scope: guest_scope
      } =
        one_miss_from_elimination_fixture(last_word?: true)

      lvs = [open_match(owner, game), open_match(guest, game)]
      :ok = Games.guess(owner_scope, game.id, "n")
      :ok = Games.guess(guest_scope, game.id, "p")

      for lv <- lvs do
        assert has_element?(lv, "#match-word-unsolved-stage")
        refute has_element?(lv, "#results-confetti")

        lv |> element("#word-unsolved-continue-button") |> render_click()
        refute has_element?(lv, "#results-confetti")
      end
    end

    test "AC-03: a solved last word still drops confetti even if one player's rope snapped" do
      %{
        game: game,
        owner: owner,
        guest: guest,
        owner_scope: owner_scope,
        guest_scope: guest_scope
      } =
        one_miss_from_elimination_fixture(last_word?: true)

      lvs = [open_match(owner, game), open_match(guest, game)]
      :ok = Games.guess(owner_scope, game.id, "n")
      for l <- ~w(l i o), do: :ok = Games.guess(guest_scope, game.id, l)

      for lv <- lvs do
        assert has_element?(lv, "#match-word-complete-stage")
        refute has_element?(lv, "#results-confetti")

        lv |> element("#word-complete-continue-button") |> render_click()
        assert has_element?(lv, "#results-confetti")
      end
    end

    test "EDGE-03: Todo mundo caiu! has no confetti" do
      %{game: game, owner: owner, owner_scope: owner_scope, guest_scope: guest_scope} =
        menu_match_fixture()

      lv = open_match(owner, game)
      :ok = Games.give_up_game(guest_scope, game.id)
      :ok = Games.give_up_game(owner_scope, game.id)

      assert has_element?(lv, "#match-all-out-stage")
      lv |> element("#all-out-continue-button") |> render_click()
      assert has_element?(lv, "h1#match-results-heading", "Todo mundo caiu!")
      refute has_element?(lv, "#results-confetti")
    end

    test "EDGE-02: a rematch that ends in a win drops confetti again" do
      %{
        game: game,
        owner: owner,
        guest: guest,
        owner_scope: owner_scope,
        guest_scope: guest_scope
      } =
        tie_match_fixture()

      :ok = Games.guess(owner_scope, game.id, "u")
      :ok = Games.restart_game(owner_scope, game.id)
      fix_match_draw(player_order: [guest.id, owner.id], word_order: ~w(sol mar lua céu))
      :ok = Games.start_game(owner_scope, game.id)
      play_tie_to_last_letter(game, owner_scope, guest_scope)

      lv = open_match(guest, game)
      :ok = Games.guess(owner_scope, game.id, "u")
      assert has_element?(lv, "#match-word-complete-stage")
      lv |> element("#word-complete-continue-button") |> render_click()
      assert has_element?(lv, "#results-confetti")
    end
  end

  describe "buzz when the viewer's own rope wears out" do
    test "AC-05: each player's wrong guess reaches only that player's screen; right guesses reach none" do
      %{
        game: game,
        owner: owner,
        guest: guest,
        owner_scope: owner_scope,
        guest_scope: guest_scope
      } =
        menu_match_fixture()

      owner_lv = open_match(owner, game)
      guest_lv = open_match(guest, game)

      :ok = Games.guess(owner_scope, game.id, "l")
      _ = render(owner_lv)
      refute_push_event(owner_lv, "rope-worn", %{})

      :ok = Games.guess(owner_scope, game.id, "z")
      _ = render(guest_lv)
      assert_push_event(owner_lv, "rope-worn", %{})
      refute_push_event(guest_lv, "rope-worn", %{})

      :ok = Games.guess(guest_scope, game.id, "x")
      _ = render(owner_lv)
      assert_push_event(guest_lv, "rope-worn", %{})
      refute_push_event(owner_lv, "rope-worn", %{})
    end

    test "AC-05: the sixth miss counts, even when it ends the word and renews the rope" do
      %{
        game: game,
        owner: owner,
        guest: guest,
        owner_scope: owner_scope,
        guest_scope: guest_scope
      } =
        one_miss_from_elimination_fixture()

      owner_lv = open_match(owner, game)
      guest_lv = open_match(guest, game)

      :ok = Games.guess(owner_scope, game.id, "n")
      assert has_element?(owner_lv, "#match-eliminated-stage")
      assert_push_event(owner_lv, "rope-worn", %{})

      :ok = Games.guess(guest_scope, game.id, "p")
      assert has_element?(guest_lv, "#match-word-unsolved-stage")
      assert has_element?(guest_lv, "#match-viewer-rope", "6 de 6")
      assert_push_event(guest_lv, "rope-worn", %{})
    end

    test "AC-05: giving up empties the rope without a buzz" do
      %{game: game, owner: owner, owner_scope: owner_scope} = menu_match_fixture()
      lv = open_match(owner, game)

      :ok = Games.give_up_game(owner_scope, game.id)
      assert has_element?(lv, "#match-give-up-notice")
      refute_push_event(lv, "rope-worn", %{})
    end
  end

  describe "sounds of the Match" do
    # The screen got this sound and no other since the last check.
    defp assert_only_sound(lv, sound) do
      url = "/sounds/#{sound}.mp3"
      _ = render(lv)
      assert_push_event(lv, "match-sound", %{url: ^url})
      refute_push_event(lv, "match-sound", %{})
    end

    defp refute_sound(lv) do
      _ = render(lv)
      refute_push_event(lv, "match-sound", %{})
    end

    test "AC-02: both players get the hit and the miss of either player" do
      %{
        game: game,
        owner: owner,
        guest: guest,
        owner_scope: owner_scope,
        guest_scope: guest_scope
      } = menu_match_fixture()

      lvs = [open_match(owner, game), open_match(guest, game)]

      for {scope, letter, sound} <- [
            {owner_scope, "l", "hit"},
            {owner_scope, "z", "miss"},
            {guest_scope, "i", "hit"},
            {guest_scope, "x", "miss"}
          ] do
        :ok = Games.guess(scope, game.id, letter)
        for lv <- lvs, do: assert_only_sound(lv, sound)
      end
    end

    test "EDGE-02: a miss that snaps the rope is the snap alone, even when it ends the word" do
      %{
        game: game,
        owner: owner,
        guest: guest,
        owner_scope: owner_scope,
        guest_scope: guest_scope
      } = one_miss_from_elimination_fixture()

      lvs = [open_match(owner, game), open_match(guest, game)]

      for {scope, letter} <- [{owner_scope, "n"}, {guest_scope, "p"}] do
        :ok = Games.guess(scope, game.id, letter)
        for lv <- lvs, do: assert_only_sound(lv, "snap")
      end
    end

    test "EDGE-01: opening or reloading a Match, or an update with no new move, replays nothing" do
      %{
        game: game,
        owner: owner,
        owner_scope: owner_scope,
        guest_scope: guest_scope
      } = menu_match_fixture()

      # Two hits are already in the move log.
      _first = open_match(owner, game)
      lv = open_match(owner, game)
      refute_sound(lv)

      :ok = Games.give_up_game(guest_scope, game.id)
      refute_sound(lv)

      :ok = Games.guess(owner_scope, game.id, "l")
      assert_only_sound(lv, "hit")
    end

    test "EDGE-01: an older snapshot cannot rearm sound for an already heard move" do
      %{game: game, owner: owner, owner_scope: scope} = menu_match_fixture()
      {:ok, initial} = Games.get_match_view(scope, game.id)
      :ok = Games.subscribe_to_match_view(scope, initial)
      lv = open_match(owner, game)

      :ok = Games.guess(scope, game.id, "l")
      assert_receive {:match_updated, older}
      assert_only_sound(lv, "hit")

      :ok = Games.guess(scope, game.id, "z")
      assert_receive {:match_updated, newer}
      assert_only_sound(lv, "miss")

      send(lv.pid, {:match_updated, older})
      send(lv.pid, {:match_updated, newer})
      refute_sound(lv)
    end

    test "AC-02: a tie sends the win to each player when they close the last sheet, once" do
      %{game: game, owner: owner, guest: guest, owner_scope: owner_scope} = tie_match_fixture()
      lvs = [open_match(owner, game), open_match(guest, game)]

      :ok = Games.guess(owner_scope, game.id, "u")
      for lv <- lvs, do: assert_only_sound(lv, "hit")

      for lv <- lvs do
        lv |> element("#word-complete-continue-button") |> render_click()
        assert_only_sound(lv, "win")
      end

      reloaded = open_match(owner, game)
      assert has_element?(reloaded, "#match-results")
      refute_sound(reloaded)
    end

    test "AC-02: a Match with a winner sends the win when nobody solved the last word" do
      %{
        game: game,
        owner: owner,
        guest: guest,
        owner_scope: owner_scope,
        guest_scope: guest_scope
      } = one_miss_from_elimination_fixture(last_word?: true)

      lvs = [open_match(owner, game), open_match(guest, game)]

      for {scope, letter} <- [{owner_scope, "n"}, {guest_scope, "p"}] do
        :ok = Games.guess(scope, game.id, letter)
        for lv <- lvs, do: assert_only_sound(lv, "snap")
      end

      for lv <- lvs do
        lv |> element("#word-unsolved-continue-button") |> render_click()
        assert has_element?(lv, "#match-results")
        assert_only_sound(lv, "win")
      end
    end

    test "AC-02: Todo mundo caiu! has no win" do
      %{game: game, owner: owner, owner_scope: owner_scope, guest_scope: guest_scope} =
        menu_match_fixture()

      lv = open_match(owner, game)
      :ok = Games.give_up_game(guest_scope, game.id)
      :ok = Games.give_up_game(owner_scope, game.id)

      assert has_element?(lv, "#match-all-out-stage")
      lv |> element("#all-out-continue-button") |> render_click()
      assert has_element?(lv, "h1#match-results-heading", "Todo mundo caiu!")
      refute_sound(lv)
    end
  end
end
