defmodule ForkaWeb.RoomFormLiveTest do
  use ForkaWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Forka.Games
  alias Forka.Games.GameServer
  alias Forka.Games.Repository

  import Forka.TestHelpers, only: [archive_idle_room!: 1, override_game_server_timeouts: 1]

  describe "creating a room whose process is slow to start" do
    test "a readiness timeout takes the owner to the room that was created", %{conn: conn} do
      override_game_server_timeouts(ready_timeout_ms: 0)
      owner = insert(:player, username: "lia")
      insert_list(6, :word)
      :ok = Games.subscribe_to_game_list()

      {:ok, lv, _html} = conn |> log_in_player(owner) |> live(~p"/rooms/new")

      _ = render_async(lv)

      assert {:error, {:live_redirect, %{to: "/rooms/" <> game_id}}} =
               lv
               |> form("#room-form", room_settings: %{name: "Sala Lenta"})
               |> render_submit()

      on_exit(fn ->
        if pid = GameServer.whereis(game_id) do
          DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
        end
      end)

      assert Repository.seated_game_id(owner.id) == game_id
      assert_receive {:game_list_updated, %{id: ^game_id, action: :created}}
      _ = :sys.get_state(GameServer.whereis(game_id))
    end
  end

  describe "GET /rooms/new (:new)" do
    test "redirects unauthenticated visitor to login", %{conn: conn} do
      assert {:error, {:redirect, %{to: "/players/log_in"}}} = live(conn, ~p"/rooms/new")
    end

    test "renders defaults (PT, 4 players, all categories), switches language, and creates a room",
         %{conn: conn} do
      player = insert(:player, username: "lia")
      pt_animals = insert(:category, name: "Animais", language: "pt")
      pt_music = insert(:category, name: "Música", language: "pt")
      en_movies = insert(:category, name: "Movies", language: "en")

      conn = log_in_player(conn, player)
      {:ok, lv, _html} = live(conn, ~p"/rooms/new")
      html = render_async(lv)

      assert page_title(lv) =~ "Criar sala"
      assert has_element?(lv, "#room-form")
      assert has_element?(lv, ~s|#room-max-players button[aria-checked="true"]|, "4")
      assert has_element?(lv, ~s|#room-language button[aria-checked="true"]|, "Português")
      assert has_element?(lv, "#category-chip-all[aria-pressed='true']")
      assert html =~ "Animais"
      assert html =~ "Música"
      refute html =~ "Movies"

      # Select a PT category, then switch to EN: PT selection clears and EN categories appear
      lv |> element("#category-chip-#{pt_animals.id}") |> render_click()
      assert has_element?(lv, "#category-chip-#{pt_animals.id}[aria-pressed='true']")
      assert has_element?(lv, "#category-chip-all[aria-pressed='false']")

      lv |> element(~s|#room-language button[phx-value-option="en"]|) |> render_click()
      assert has_element?(lv, ~s|#room-language button[aria-checked="true"]|, "Inglês")
      assert has_element?(lv, "#category-chip-all[aria-pressed='true']")
      assert has_element?(lv, "#category-chip-#{en_movies.id}")
      refute has_element?(lv, "#category-chip-#{pt_animals.id}")

      # Switch back to PT, pick Música, set capacity 6, enter name, and submit
      lv |> element(~s|#room-language button[phx-value-option="pt"]|) |> render_click()
      lv |> element("#category-chip-#{pt_music.id}") |> render_click()
      lv |> element(~s|#room-max-players button[phx-value-option="6"]|) |> render_click()

      {:ok, lobby_lv, lobby_html} =
        lv
        |> form("#room-form", room_settings: %{name: "Turma de Sexta"})
        |> render_submit()
        |> follow_redirect(conn)

      assert lobby_lv.module == ForkaWeb.RoomLive
      text = visible_text(lobby_html)
      assert text =~ "Turma de Sexta"
      assert text =~ "1/6 jogadores"
      assert text =~ "Música"
    end
  end

  describe "GET /rooms/:id/settings (:edit)" do
    test "prefills existing lobby settings, updates them, and returns to the lobby", %{
      conn: conn
    } do
      owner = insert(:player, username: "lia")
      pt_cat = insert(:category, name: "Filmes", language: "pt")
      en_cat = insert(:category, name: "Science", language: "en")

      {:ok, game} =
        Games.create_game(owner.id, %{
          name: "Sala Original",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [pt_cat.id]}
        })

      conn = log_in_player(conn, owner)
      {:ok, lv, _html} = live(conn, ~p"/rooms/#{game.id}/settings")

      assert page_title(lv) =~ "Configurações da sala"
      assert has_element?(lv, ~s|#room-name[value="Sala Original"]|)
      assert has_element?(lv, ~s|#room-max-players button[aria-checked="true"]|, "4")
      assert has_element?(lv, ~s|#room-language button[aria-checked="true"]|, "Português")
      assert has_element?(lv, "#category-chip-#{pt_cat.id}[aria-pressed='true']")

      lv |> element(~s|#room-language button[phx-value-option="en"]|) |> render_click()
      lv |> element("#category-chip-#{en_cat.id}") |> render_click()
      lv |> element(~s|#room-max-players button[phx-value-option="5"]|) |> render_click()

      {:ok, lobby_lv, lobby_html} =
        lv
        |> form("#room-form", room_settings: %{name: "Sala Atualizada"})
        |> render_submit()
        |> follow_redirect(conn, ~p"/rooms/#{game.id}")

      assert lobby_lv.module == ForkaWeb.RoomLive
      text = visible_text(lobby_html)
      assert text =~ "Sala Atualizada"
      assert text =~ "1/5 jogadores"
      assert text =~ "Inglês"
      assert text =~ "Science"
    end

    test "blocks non-owner from mounting edit form and redirects to lobby", %{conn: conn} do
      owner = insert(:player)
      other = insert(:player)
      {:ok, game} = Games.create_game(owner.id, %{name: "Sala da Lia", max_players: 4})

      assert {:error,
              {:live_redirect,
               %{
                 to: "/rooms/" <> _,
                 flash: %{"error" => "Apenas quem criou a sala pode editar as configurações."}
               }}} =
               conn |> log_in_player(other) |> live(~p"/rooms/#{game.id}/settings")
    end

    test "blocks editing once the game is no longer in lobby", %{conn: conn} do
      owner = insert(:player)
      guest = insert(:player)
      {:ok, game} = Games.create_game(owner.id, %{name: "Em jogo", max_players: 4})
      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(guest), game.id)
      insert_list(4, :word)
      :ok = Games.start_game(Forka.Scope.for_player(owner), game.id)

      assert {:error,
              {:live_redirect,
               %{
                 to: "/rooms/" <> _,
                 flash: %{
                   "error" => "As configurações só podem ser alteradas antes da partida começar."
                 }
               }}} =
               conn |> log_in_player(owner) |> live(~p"/rooms/#{game.id}/settings")
    end

    test "former owner with settings page open is redirected back to lobby with a notice on ownership transfer",
         %{conn: conn} do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      {:ok, game} = Games.create_game(owner.id, %{name: "Corrida", max_players: 4})
      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(guest), game.id)

      conn = log_in_player(conn, owner)
      {:ok, lv, _html} = live(conn, ~p"/rooms/#{game.id}/settings")

      :ok = Games.transfer_ownership(Forka.Scope.for_player(owner), game.id, guest.id)

      flash = assert_redirect(lv, ~p"/rooms/#{game.id}")
      assert flash["error"] == "Agora bruno comanda a sala."
    end

    test "submit raced behind ownership transfer redirects back to lobby with error flash",
         %{conn: conn} do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      owner_scope = Forka.Scope.for_player(owner)
      {:ok, game} = Games.create_game(owner.id, %{name: "Corrida Submit", max_players: 4})
      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(guest), game.id)

      conn = log_in_player(conn, owner)
      {:ok, lv, _html} = live(conn, ~p"/rooms/#{game.id}/settings")

      game_pid = GameServer.whereis(game.id)
      task_supervisor = start_supervised!(Task.Supervisor)
      :ok = :sys.suspend(game_pid)

      {transfer_task, save_task} =
        try do
          :erlang.trace(game_pid, true, [:receive])

          transfer_task =
            Task.Supervisor.async_nolink(task_supervisor, fn ->
              Games.transfer_ownership(owner_scope, game.id, guest.id)
            end)

          assert_receive {:trace, ^game_pid, :receive, {:"$gen_call", _, msg}}, 1_000
          assert elem(msg, 0) == :transfer_ownership

          save_task =
            Task.Supervisor.async_nolink(task_supervisor, fn ->
              lv
              |> form("#room-form", room_settings: %{name: "Tarde demais"})
              |> render_submit()
            end)

          assert_receive {:trace, ^game_pid, :receive, {:"$gen_call", _, save_msg}}, 1_000
          assert elem(save_msg, 0) == :update_settings

          {transfer_task, save_task}
        after
          :erlang.trace(game_pid, false, [:receive])
          :sys.resume(game_pid)
        end

      assert :ok = Task.await(transfer_task, 5_000)

      {:ok, _lobby_lv, lobby_html} =
        save_task
        |> Task.await(5_000)
        |> follow_redirect(conn, ~p"/rooms/#{game.id}")

      assert lobby_html =~ "Apenas quem criou a sala pode editar as configurações."
    end

    test "redirects to directory immediately when room is archived while settings page is open and on reopen",
         %{conn: conn} do
      owner = insert(:player)
      {:ok, game} = Games.create_game(owner.id, %{name: "Sala Arquivada", max_players: 4})

      conn = log_in_player(conn, owner)
      {:ok, lv, _html} = live(conn, ~p"/rooms/#{game.id}/settings")

      :ok = archive_idle_room!(game.id)

      flash = assert_redirect(lv, ~p"/")
      assert flash["error"] == "Esta sala foi arquivada."

      assert {:error,
              {:live_redirect, %{to: "/", flash: %{"error" => "Esta sala foi arquivada."}}}} =
               live(conn, ~p"/rooms/#{game.id}/settings")
    end

    test "redirects owner from open settings page to match when game starts", %{
      conn: conn
    } do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      insert_list(4, :word)

      {:ok, game} = Games.create_game(owner.id, %{name: "Sala Inicia", max_players: 4})
      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(guest), game.id)

      conn = log_in_player(conn, owner)
      {:ok, lv, _html} = live(conn, ~p"/rooms/#{game.id}/settings")

      :ok = Games.start_game(Forka.Scope.for_player(owner), game.id)

      flash = assert_redirect(lv, ~p"/rooms/#{game.id}/match?draw=1")
      assert flash["error"] == "As configurações só podem ser alteradas antes da partida começar."

      {:ok, match_lv, _} =
        build_conn()
        |> log_in_player(owner)
        |> live_loaded(~p"/rooms/#{game.id}/match?draw=1")

      assert has_element?(match_lv, "#match-draw-stage")
    end

    test "redirects owner from open settings page to board without draw when match ends", %{
      conn: conn
    } do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      insert_list(4, :word)

      {:ok, game} = Games.create_game(owner.id, %{name: "Sala Termina", max_players: 4})
      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(guest), game.id)

      {:ok, lv, _html} = conn |> log_in_player(owner) |> live(~p"/rooms/#{game.id}/settings")

      payload = %{
        id: game.id,
        name: "Sala Termina",
        status: :game_over,
        max_players: 4,
        player_count: 2,
        language: "pt",
        category_names: [],
        owner_id: owner.id,
        owner_username: owner.username,
        players: [
          %{id: owner.id, username: owner.username, guest?: false},
          %{id: guest.id, username: guest.username, guest?: false}
        ]
      }

      send(lv.pid, {:room_lobby_updated, payload})

      flash = assert_redirect(lv, ~p"/rooms/#{game.id}/match")
      assert flash["error"] == "As configurações só podem ser alteradas antes da partida começar."
    end

    test "removing a category so the word pool becomes too small blocks start while keeping other settings",
         %{conn: conn} do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      cat_keep = insert(:category, name: "Animals", language: "en")
      cat_drop = insert(:category, name: "Space", language: "en")

      for text <- ~w(tiger zebra), do: insert(:word, text: text, category: cat_keep)
      for text <- ~w(orbit comet), do: insert(:word, text: text, category: cat_drop)

      {:ok, game} =
        Games.create_game(owner.id, %{
          name: "Noite da Turma",
          max_players: 5,
          word_options: %{language: "en", category_ids: [cat_keep.id, cat_drop.id]}
        })

      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(guest), game.id)

      conn = log_in_player(conn, owner)
      {:ok, lv, _html} = live(conn, ~p"/rooms/#{game.id}/settings")

      assert has_element?(lv, ~s|#room-name[value="Noite da Turma"]|)
      assert has_element?(lv, ~s|#room-max-players button[aria-checked="true"]|, "5")
      assert has_element?(lv, ~s|#room-language button[aria-checked="true"]|, "Inglês")
      assert has_element?(lv, "#category-chip-#{cat_keep.id}[aria-pressed='true']")
      assert has_element?(lv, "#category-chip-#{cat_drop.id}[aria-pressed='true']")

      # Deselect Space, leaving only Animals (2 playable words < 4 required for 2 players)
      lv |> element("#category-chip-#{cat_drop.id}") |> render_click()
      assert has_element?(lv, "#category-chip-#{cat_drop.id}[aria-pressed='false']")
      assert has_element?(lv, "#category-chip-#{cat_keep.id}[aria-pressed='true']")

      {:ok, lobby_lv, lobby_html} =
        lv
        |> form("#room-form")
        |> render_submit()
        |> follow_redirect(conn, ~p"/rooms/#{game.id}")

      assert lobby_lv.module == ForkaWeb.RoomLive
      assert visible_text(lobby_html) =~ "Na sala"
      refute visible_text(lobby_html) =~ "Aguardando jogadores"

      # Other settings are preserved
      assert has_element?(lobby_lv, "h1", "Noite da Turma")
      assert has_element?(lobby_lv, "#room-lobby-occupancy", "2/5 jogadores")
      assert has_element?(lobby_lv, "#room-lobby-language", "Inglês")
      assert has_element?(lobby_lv, "#room-lobby-categories", "Animals")
      refute has_element?(lobby_lv, "#room-lobby-categories", "Space")

      # Lobby shows the warning alert, broadening guidance, and blocked waiting status
      assert has_element?(
               lobby_lv,
               "#room-word-availability-alert",
               "Poucas palavras para começar"
             )

      assert has_element?(lobby_lv, "#room-word-availability-alert", "2 palavras válidas")
      assert has_element?(lobby_lv, "#room-word-availability-alert", "escolha mais categorias")

      assert has_element?(
               lobby_lv,
               ~s|#broaden-word-selection[href="/rooms/#{game.id}/settings"]|
             )

      assert has_element?(
               lobby_lv,
               "#room-waiting-status",
               "Ajuste as configurações para ter palavras suficientes."
             )

      # Domain kickoff is blocked and persisted settings remain intact
      assert {:error, {:insufficient_words, %{available: 2, required: 4}}} =
               Games.start_game(Forka.Scope.for_player(owner), game.id)

      assert {:ok, %{settings: settings}} =
               Games.get_room_settings_for_edit(Forka.Scope.for_player(owner), game.id)

      assert settings.name == "Noite da Turma"
      assert settings.max_players == 5
      assert settings.word_options.language == "en"
      assert settings.word_options.category_ids == [cat_keep.id]
    end
  end

  describe "validation errors, stale selections, and capacity below occupancy" do
    test "preserves entered values when create submit fails server-side validation", %{
      conn: conn
    } do
      player = insert(:player)
      pt_cat = insert(:category, name: "Jogos", language: "pt")

      conn = log_in_player(conn, player)
      {:ok, lv, _html} = live(conn, ~p"/rooms/new")
      _ = render_async(lv)

      lv |> element(~s|#room-max-players button[phx-value-option="5"]|) |> render_click()
      lv |> element("#category-chip-#{pt_cat.id}") |> render_click()

      html =
        lv
        |> form("#room-form", room_settings: %{name: "   "})
        |> render_submit()

      assert html =~ "não pode ficar em branco"
      assert has_element?(lv, ~s|#room-max-players button[aria-checked="true"]|, "5")
      assert has_element?(lv, "#category-chip-#{pt_cat.id}[aria-pressed='true']")
    end

    test "rejects deleted/stale category on submit, preserves form inputs, and refreshes category chips",
         %{conn: conn} do
      player = insert(:player)
      keep_cat = insert(:category, name: "Animais", language: "pt")
      deleted_cat = insert(:category, name: "Temporária", language: "pt")

      conn = log_in_player(conn, player)
      {:ok, lv, _html} = live(conn, ~p"/rooms/new")
      _ = render_async(lv)

      lv |> element(~s|#room-max-players button[phx-value-option="5"]|) |> render_click()
      lv |> element("#category-chip-#{keep_cat.id}") |> render_click()
      lv |> element("#category-chip-#{deleted_cat.id}") |> render_click()

      # Category is deleted before the user submits
      Forka.Repo.delete!(deleted_cat)

      html =
        lv
        |> form("#room-form", room_settings: %{name: "Sala Persistente"})
        |> render_submit()

      assert has_element?(lv, "#room-categories-error")
      assert html =~ "contém categorias indisponíveis para o idioma selecionado"
      assert has_element?(lv, ~s|#room-name[value="Sala Persistente"]|)
      assert has_element?(lv, ~s|#room-max-players button[aria-checked="true"]|, "5")
      # Stale chip removed, valid selection preserved so user can resubmit cleanly
      refute has_element?(lv, "#category-chip-#{deleted_cat.id}")
      assert has_element?(lv, "#category-chip-#{keep_cat.id}[aria-pressed='true']")

      {:ok, lobby_lv, lobby_html} =
        lv
        |> form("#room-form", room_settings: %{name: "Sala Persistente"})
        |> render_submit()
        |> follow_redirect(conn)

      assert lobby_lv.module == ForkaWeb.RoomLive
      assert visible_text(lobby_html) =~ "Sala Persistente"
      assert visible_text(lobby_html) =~ "Animais"
    end

    test "rejects lowering capacity below current occupancy on edit while preserving entered name",
         %{conn: conn} do
      owner = insert(:player)
      p2 = insert(:player)
      p3 = insert(:player)

      {:ok, game} = Games.create_game(owner.id, %{name: "Sala Cheia", max_players: 4})
      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(p2), game.id)
      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(p3), game.id)

      conn = log_in_player(conn, owner)
      {:ok, lv, _html} = live(conn, ~p"/rooms/#{game.id}/settings")

      lv |> element(~s|#room-max-players button[phx-value-option="2"]|) |> render_click()

      html =
        lv
        |> form("#room-form", room_settings: %{name: "Novo Nome"})
        |> render_submit()

      assert has_element?(lv, "#room-max-players-error")
      assert html =~ "não pode ser menor que o número atual de jogadores (3)"
      assert has_element?(lv, ~s|#room-name[value="Novo Nome"]|)
      assert has_element?(lv, ~s|#room-max-players button[aria-checked="true"]|, "2")

      assert {:ok, %{name: "Sala Cheia"}} =
               Games.get_room_lobby(Forka.Scope.for_player(owner), game.id)
    end

    test "re-selecting the already active language preserves selected categories", %{
      conn: conn
    } do
      player = insert(:player)
      pt_cat = insert(:category, name: "Animais", language: "pt")

      conn = log_in_player(conn, player)
      {:ok, lv, _html} = live(conn, ~p"/rooms/new")
      _ = render_async(lv)

      lv |> element("#category-chip-#{pt_cat.id}") |> render_click()
      assert has_element?(lv, "#category-chip-#{pt_cat.id}[aria-pressed='true']")

      lv |> element(~s|#room-language button[phx-value-option="pt"]|) |> render_click()
      assert has_element?(lv, "#category-chip-#{pt_cat.id}[aria-pressed='true']")
    end

    test "handles malformed submit and validate payloads without crashing", %{
      conn: conn
    } do
      owner = insert(:player)
      pt_cat = insert(:category, name: "Animais", language: "pt")

      {:ok, game} =
        Games.create_game(owner.id, %{
          name: "Sala Robusta",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [pt_cat.id]}
        })

      conn = log_in_player(conn, owner)
      {:ok, lv, _html} = live(conn, ~p"/rooms/#{game.id}/settings")

      render_change(lv, "validate", %{"room_settings" => %{"name" => ["not", "a", "binary"]}})
      assert has_element?(lv, ~s|#room-name[value="Sala Robusta"]|)

      render_submit(lv, "save", %{
        "room_settings" => %{
          "name" => "Sala Robusta",
          "max_players" => "4",
          "word_options" => "not-a-map"
        }
      })

      assert has_element?(lv, "#room-form")
      assert has_element?(lv, "#category-chip-#{pt_cat.id}[aria-pressed='true']")

      render_submit(lv, "save", %{
        "room_settings" => %{
          "name" => "Sala Robusta",
          "max_players" => "4",
          "word_options" => nil
        }
      })

      assert has_element?(lv, "#room-form")
      assert has_element?(lv, "#category-chip-#{pt_cat.id}[aria-pressed='true']")

      render_submit(lv, "save", %{
        "room_settings" => %{
          "name" => "Sala Robusta",
          "max_players" => "4",
          "word_options" => %{"language" => "es", "category_ids" => "scalar"}
        }
      })

      assert has_element?(lv, "#room-language-error")
      assert has_element?(lv, ~s|#room-language button[aria-checked="true"]|, "Português")
      assert has_element?(lv, "#category-chip-#{pt_cat.id}[aria-pressed='true']")
    end
  end

  describe "match-size note" do
    test "displays live wordsNote matching the selected capacity", %{conn: conn} do
      player = insert(:player, username: "lia")
      {:ok, lv, _html} = conn |> log_in_player(player) |> live(~p"/rooms/new")
      _ = render_async(lv)

      # Default max_players is 4 -> 8 words
      assert has_element?(
               lv,
               "#room-words-note",
               "Cada jogador traz 2 palavras: com 4 jogadores, são 8 palavras. Mínimo de 2 para começar."
             )

      lv |> element(~s|#room-max-players button[phx-value-option="2"]|) |> render_click()

      assert has_element?(
               lv,
               "#room-words-note",
               "Cada jogador traz 2 palavras: com 2 jogadores, são 4 palavras. Mínimo de 2 para começar."
             )

      lv |> element(~s|#room-max-players button[phx-value-option="6"]|) |> render_click()

      assert has_element?(
               lv,
               "#room-words-note",
               "Cada jogador traz 2 palavras: com 6 jogadores, são 12 palavras. Mínimo de 2 para começar."
             )
    end
  end

  describe "lobby updates while the settings page is open" do
    setup %{conn: conn} do
      owner = insert(:player, username: "lia")
      {:ok, game} = Games.create_game(owner.id, %{name: "Sala Aberta", max_players: 5})
      {:ok, lv, _html} = conn |> log_in_player(owner) |> live(~p"/rooms/#{game.id}/settings")

      payload = %{
        id: game.id,
        name: "Sala Aberta",
        status: :lobby,
        max_players: 5,
        player_count: 1,
        language: "pt",
        category_names: [],
        owner_id: owner.id,
        owner_username: "lia",
        players: [%{id: owner.id, username: "lia"}]
      }

      %{lv: lv, game: game, owner: owner, payload: payload}
    end

    test "raises the minimum capacity to the number of seated players", %{
      lv: lv,
      payload: payload,
      owner: owner
    } do
      guests = for name <- ~w(bruno caio), do: %{id: Ecto.UUID.generate(), username: name}

      send(
        lv.pid,
        {:room_lobby_updated,
         %{payload | player_count: 3, players: [%{id: owner.id, username: "lia"} | guests]}}
      )

      assert %{min_players: 3} = :sys.get_state(lv.pid).socket.assigns
    end

    test "keeps the minimum capacity at two while fewer players are seated", %{
      lv: lv,
      payload: payload
    } do
      send(lv.pid, {:room_lobby_updated, payload})

      assert %{min_players: 2} = :sys.get_state(lv.pid).socket.assigns
    end

    test "sends the owner to the directory when they are no longer seated", %{
      lv: lv,
      payload: payload
    } do
      send(lv.pid, {:room_lobby_updated, %{payload | player_count: 0, players: []}})

      flash = assert_redirect(lv, ~p"/")
      assert flash["info"] == "Você saiu da sala."
    end

    test "tells the former owner the room has no owner when no username is known", %{
      lv: lv,
      game: game,
      payload: payload
    } do
      send(lv.pid, {:room_lobby_updated, %{payload | owner_id: nil, owner_username: ""}})

      flash = assert_redirect(lv, ~p"/rooms/#{game.id}")
      assert flash["error"] == "Você não comanda mais esta sala."
    end
  end

  describe "time per turn" do
    test "a new room starts at 60 seconds, says what a timeout does, and Sem limite saves no limit",
         %{conn: conn} do
      player = insert(:player, username: "lia")
      conn = log_in_player(conn, player)
      {:ok, lv, _html} = live(conn, ~p"/rooms/new")
      _ = render_async(lv)

      assert has_element?(lv, ~s|#room-turn-seconds button[aria-checked="true"]|, "60 s")

      assert has_element?(
               lv,
               "#room-turn-seconds-note",
               "Quando o tempo acaba, a vez passa para o próximo jogador. Ninguém perde corda."
             )

      lv |> element(~s|#room-turn-seconds button[phx-value-option="off"]|) |> render_click()
      assert has_element?(lv, ~s|#room-turn-seconds button[aria-checked="true"]|, "Sem limite")

      render_hook(lv, "select_turn_seconds", %{"option" => "45"})
      assert has_element?(lv, ~s|#room-turn-seconds button[aria-checked="true"]|, "Sem limite")

      {:ok, _lobby_lv, _html} =
        lv
        |> form("#room-form", room_settings: %{name: "Sem Pressa"})
        |> render_submit()
        |> follow_redirect(conn)

      game_id = Repository.seated_game_id(player.id)

      on_exit(fn ->
        if pid = GameServer.whereis(game_id),
          do: DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
      end)

      assert {:ok, %{settings: %{turn_seconds: nil}}} =
               Games.get_room_settings_for_edit(Forka.Scope.for_player(player), game_id)
    end

    test "keeps the picked limit after a failed submit and refuses forged values without crashing",
         %{conn: conn} do
      player = insert(:player, username: "lia")
      {:ok, lv, _html} = conn |> log_in_player(player) |> live(~p"/rooms/new")
      _ = render_async(lv)

      lv |> element(~s|#room-turn-seconds button[phx-value-option="90"]|) |> render_click()
      lv |> form("#room-form", room_settings: %{name: ""}) |> render_submit()
      assert has_element?(lv, ~s|#room-turn-seconds button[aria-checked="true"]|, "90 s")

      render_submit(lv, "save", %{
        "room_settings" => %{"name" => "Forjada", "turn_seconds" => "45"}
      })

      assert has_element?(lv, "#room-turn-seconds-error")
      assert has_element?(lv, ~s|#room-turn-seconds button[aria-checked="true"]|, "90 s")

      render_submit(lv, "save", %{
        "room_settings" => %{"name" => "Forjada", "turn_seconds" => %{"x" => "1"}}
      })

      assert has_element?(lv, "#room-turn-seconds-error")
      assert has_element?(lv, ~s|#room-turn-seconds button[aria-checked="true"]|, "90 s")
      assert Repository.seated_game_id(player.id) == nil
    end

    test "the edit form shows the room's limit and saves a new one", %{conn: conn} do
      owner = insert(:player, username: "lia")

      {:ok, game} =
        Games.create_game(owner.id, %{name: "Sala Original", max_players: 4, turn_seconds: 30})

      conn = log_in_player(conn, owner)
      {:ok, lv, _html} = live(conn, ~p"/rooms/#{game.id}/settings")

      assert has_element?(lv, ~s|#room-turn-seconds button[aria-checked="true"]|, "30 s")
      lv |> element(~s|#room-turn-seconds button[phx-value-option="90"]|) |> render_click()

      {:ok, _lobby_lv, _html} =
        lv
        |> form("#room-form")
        |> render_submit()
        |> follow_redirect(conn, ~p"/rooms/#{game.id}")

      assert {:ok, %{settings: %{turn_seconds: 90}}} =
               Games.get_room_settings_for_edit(Forka.Scope.for_player(owner), game.id)
    end
  end
end
