defmodule ForkaWeb.RoomDirectoryLiveTest do
  use ForkaWeb.ConnCase

  import Phoenix.LiveViewTest

  import Forka.TestHelpers, only: [archive_idle_room!: 1]

  alias Forka.Games
  alias Forka.Race
  alias ForkaWeb.RoomDirectoryLive

  describe "initial render, loading, empty state, and room list" do
    test "GET / renders player header with active Salas nav and initial loading skeleton",
         %{
           conn: conn
         } do
      html = conn |> get(~p"/") |> html_response(200)
      doc = LazyHTML.from_document(html)

      refute html =~ "Phoenix Framework"
      assert Enum.count(LazyHTML.query(doc, ~s|header nav a[href="/"][aria-current="page"]|)) == 1
      assert Enum.count(LazyHTML.query(doc, "#rooms-loading")) == 1
      assert LazyHTML.text(LazyHTML.query(doc, "main h1")) =~ "Salas"
    end

    test "shows empty state when no visible rooms exist after async load", %{conn: conn} do
      owner = insert(:player)
      insert(:game, owner: owner, status: :archived, name: "Arquivada")

      {:ok, lv, _html} = live(conn, ~p"/")
      html = render_async(lv)

      assert page_title(lv) =~ "Salas"
      refute has_element?(lv, "#rooms-loading")
      assert has_element?(lv, "#rooms-empty")
      assert html =~ "Nenhuma sala aberta"
      assert html =~ "Ao vivo · nenhuma sala"
    end

    test "renders visible rooms with details and count after async load", %{conn: conn} do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      cat_music = insert(:category, name: "Música", language: "pt")

      {:ok, open_game} =
        Games.create_game(owner.id, %{
          name: "Noite de palavras",
          max_players: 6,
          word_options: %{language: "pt", category_ids: [cat_music.id]}
        })

      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(guest), open_game.id)

      playing_game =
        insert(:game,
          owner: owner,
          status: :playing,
          name: "Turma do RPG",
          max_players: 4
        )

      archived_game =
        insert(:game,
          owner: owner,
          status: :archived,
          name: "Sala antiga",
          max_players: 4
        )

      {:ok, lv, _html} = live(conn, ~p"/")
      html = render_async(lv)
      text = visible_text(html)

      refute has_element?(lv, "#rooms-empty")
      assert has_element?(lv, "#rooms-#{open_game.id}")
      assert has_element?(lv, "#rooms-#{playing_game.id}")
      refute has_element?(lv, "#rooms-#{archived_game.id}")
      assert text =~ "Ao vivo · 2 salas"
      assert text =~ "Noite de palavras"
      assert text =~ "de lia"
      assert text =~ "PT"
      assert text =~ "2/6 jogadores"
      assert text =~ "Música"
      assert text =~ "Turma do RPG"
      assert text =~ "Jogando"
      refute text =~ "Em andamento"
    end

    test "handle_async failure exposes recoverable error state and retry_load restarts loading" do
      socket = %Phoenix.LiveView.Socket{
        assigns: %{
          __changed__: %{},
          loading?: true,
          load_error: nil,
          pending_events: [],
          rooms_count: 0,
          room_ids: MapSet.new()
        }
      }

      {:noreply, failed_socket} =
        RoomDirectoryLive.handle_async(:load_rooms, {:exit, :db_unavailable}, socket)

      assert failed_socket.assigns.loading? == false
      assert failed_socket.assigns.load_error == "Não foi possível carregar as salas agora."

      {:noreply, retried_socket} =
        RoomDirectoryLive.handle_event("retry_load", %{}, failed_socket)

      assert retried_socket.assigns.loading? == true
      assert retried_socket.assigns.load_error == nil
    end

    test "load error status shows disconnected copy and ignores PubSub events until retry" do
      socket =
        %Phoenix.LiveView.Socket{
          assigns: %{
            __changed__: %{},
            current_player: nil,
            directory_limit: Games.directory_limit(),
            capped?: false,
            loading?: true,
            load_error: nil,
            pending_events: [],
            rooms_count: 0,
            room_order: [],
            room_ids: MapSet.new(),
            seat: nil,
            seat_state: :loaded,
            confirm_leave_seat?: false,
            code_sheet_open?: false
          },
          private: %{
            lifecycle: %Phoenix.LiveView.Lifecycle{},
            live_temp: %{}
          }
        }
        |> Phoenix.LiveView.stream(:rooms, [])

      {:noreply, failed_socket} =
        RoomDirectoryLive.handle_async(:load_rooms, {:exit, :db_unavailable}, socket)

      event = %{
        id: Ecto.UUID.generate(),
        name: "Criada durante erro",
        status: :lobby,
        player_count: 1,
        max_players: 4,
        owner_username: "eva",
        language: "pt",
        category_names: []
      }

      {:noreply, after_event_socket} =
        RoomDirectoryLive.handle_info({:game_list_updated, event}, failed_socket)

      assert after_event_socket.assigns.rooms_count == 0
      assert after_event_socket.assigns.room_ids == MapSet.new()
      assert after_event_socket.assigns.pending_events == []

      html = render_component(&RoomDirectoryLive.render/1, after_event_socket.assigns)
      assert html =~ "Sem conexão com a lista"
      refute html =~ "Ao vivo"
      assert html =~ "Erro ao carregar salas"
    end

    test "shows capped notice in live status when directory hits directory_limit/0" do
      limit = Games.directory_limit()

      socket =
        %Phoenix.LiveView.Socket{
          assigns: %{
            __changed__: %{},
            current_player: nil,
            directory_limit: limit,
            capped?: true,
            loading?: false,
            load_error: nil,
            pending_events: [],
            rooms_count: limit,
            room_order: [],
            room_ids: MapSet.new(),
            seat: nil,
            seat_state: :loaded,
            confirm_leave_seat?: false,
            code_sheet_open?: false
          },
          private: %{
            lifecycle: %Phoenix.LiveView.Lifecycle{},
            live_temp: %{}
          }
        }
        |> Phoenix.LiveView.stream(:rooms, [])

      html = render_component(&RoomDirectoryLive.render/1, socket.assigns)

      assert visible_text(html) =~
               "Ao vivo · #{limit} salas · mostrando as #{limit} mais recentes"
    end
  end

  describe "live PubSub updates" do
    test "streams newly created rooms, player count/capacity changes, settings updates, and status transitions live",
         %{conn: conn} do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")
      cat_games = insert(:category, name: "Jogos", language: "pt")

      for text <- ~w(forka xadrez dama truco) do
        insert(:word, text: text, category: cat_games)
      end

      {:ok, lv, _html} = live(conn, ~p"/")
      _ = render_async(lv)

      assert has_element?(lv, "#rooms-empty")

      {:ok, game} =
        Games.create_game(owner.id, %{
          name: "Sala ao vivo",
          max_players: 2,
          word_options: %{language: "pt", category_ids: [cat_games.id]}
        })

      text = lv |> render() |> visible_text()
      refute has_element?(lv, "#rooms-empty")
      assert has_element?(lv, "#rooms-#{game.id}")
      assert text =~ "Ao vivo · 1 sala"
      assert text =~ "Sala ao vivo"
      assert text =~ "1/2 jogadores"
      assert text =~ "Jogos"

      assert lv |> render() |> visible_text() =~ "1/2 jogadores"

      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(guest), game.id)
      full_text = lv |> render() |> visible_text()
      assert full_text =~ "2/2 jogadores"
      assert full_text =~ "Cheia"

      :ok =
        Games.update_room_settings(Forka.Scope.for_player(owner), game.id, %{
          name: "Sala renomeada"
        })

      assert render(lv) =~ "Sala renomeada"

      :ok = Games.start_game(Forka.Scope.for_player(owner), game.id)
      playing_html = render(lv)
      assert playing_html =~ "Jogando"
      refute playing_html =~ "Em andamento"
    end

    test "removes archived rooms live and restores empty state when last room disappears",
         %{
           conn: conn
         } do
      owner = insert(:player, username: "lia")
      {:ok, game} = Games.create_game(owner.id, %{name: "Sala temporária", max_players: 4})

      {:ok, lv, _html} = live(conn, ~p"/")
      _ = render_async(lv)

      assert has_element?(lv, "#rooms-#{game.id}")
      assert render(lv) =~ "Ao vivo · 1 sala"

      :ok = archive_idle_room!(game.id)

      html = render(lv)
      refute has_element?(lv, "#rooms-#{game.id}")
      assert has_element?(lv, "#rooms-empty")
      assert html =~ "Ao vivo · nenhuma sala"
      assert html =~ "Nenhuma sala aberta"
    end

    test "replays PubSub events that arrive while the initial async load is still in flight" do
      id = Ecto.UUID.generate()

      socket =
        %Phoenix.LiveView.Socket{
          assigns: %{
            __changed__: %{},
            directory_limit: Games.directory_limit(),
            capped?: false,
            loading?: true,
            load_error: nil,
            pending_events: [],
            rooms_count: 0,
            room_order: [],
            room_ids: MapSet.new(),
            seat: nil,
            seat_state: :loaded,
            confirm_leave_seat?: false,
            code_sheet_open?: false
          },
          private: %{
            lifecycle: %Phoenix.LiveView.Lifecycle{},
            live_temp: %{}
          }
        }
        |> Phoenix.LiveView.stream(:rooms, [])

      event = %{
        id: id,
        name: "Chegou durante load",
        status: :lobby,
        player_count: 1,
        max_players: 4,
        owner_username: "eva",
        language: "pt",
        category_names: []
      }

      {:noreply, buffered_socket} =
        RoomDirectoryLive.handle_info({:game_list_updated, event}, socket)

      assert buffered_socket.assigns.pending_events == [event]

      {:noreply, loaded_socket} =
        RoomDirectoryLive.handle_async(:load_rooms, {:ok, []}, buffered_socket)

      assert loaded_socket.assigns.loading? == false
      assert loaded_socket.assigns.pending_events == []
      assert loaded_socket.assigns.rooms_count == 1
      assert MapSet.member?(loaded_socket.assigns.room_ids, id)
    end

    test "enforces directory cap on live updates: ignores unknown updates and evicts oldest on new room",
         %{conn: conn} do
      owner = insert(:player, username: "lia")
      limit = Games.directory_limit()

      games =
        for i <- 1..(limit + 1) do
          insert(:game, owner: owner, status: :lobby, name: "Sala #{i}")
        end

      ordered = Enum.sort_by(games, &{DateTime.to_unix(&1.inserted_at), &1.id}, :desc)
      oldest_game = List.last(ordered)
      second_oldest_game = Enum.at(ordered, limit - 1)

      {:ok, lv, _html} = live(conn, ~p"/")
      initial_text = lv |> render_async() |> visible_text()

      refute has_element?(lv, "#rooms-#{oldest_game.id}")
      assert has_element?(lv, "#rooms-#{second_oldest_game.id}")

      assert initial_text =~
               "Ao vivo · #{limit} salas · mostrando as #{limit} mais recentes"

      # An :updated broadcast for a room beyond the cap must not insert it or raise the count
      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(insert(:player)), oldest_game.id)
      after_update_text = lv |> render() |> visible_text()
      refute has_element?(lv, "#rooms-#{oldest_game.id}")
      assert after_update_text =~ "Ao vivo · #{limit} salas · mostrando as #{limit} mais recentes"

      # A :created broadcast prepends the new room and evicts the oldest visible room to stay capped
      {:ok, created_game} = Games.create_game(owner.id, %{name: "Sala novinha", max_players: 4})
      after_create_text = lv |> render() |> visible_text()
      assert has_element?(lv, "#rooms-#{created_game.id}")
      refute has_element?(lv, "#rooms-#{second_oldest_game.id}")
      assert after_create_text =~ "Ao vivo · #{limit} salas · mostrando as #{limit} mais recentes"

      # Archiving a visible room keeps the capped notice because older rooms remain hidden
      :ok = archive_idle_room!(created_game.id)
      after_archive_text = lv |> render() |> visible_text()
      refute has_element?(lv, "#rooms-#{created_game.id}")

      assert after_archive_text =~
               "Ao vivo · #{limit - 1} salas · mostrando as #{limit} mais recentes"
    end

    test "does not show capped notice when visible room count equals directory_limit/0", %{
      conn: conn
    } do
      owner = insert(:player, username: "lia")
      limit = Games.directory_limit()

      for i <- 1..limit do
        insert(:game, owner: owner, status: :lobby, name: "Sala #{i}")
      end

      {:ok, lv, _html} = live(conn, ~p"/")
      text = lv |> render_async() |> visible_text()

      assert text =~ "Ao vivo · #{limit} salas"
      refute text =~ "mostrando as #{limit} mais recentes"
    end

    test "hides ownerless rooms without inflating the visible count or capped notice", %{
      conn: conn
    } do
      owner = insert(:player, username: "lia")
      orphan_owner = insert(:player, username: "ex_dono")
      limit = Games.directory_limit()

      for i <- 1..limit do
        insert(:game, owner: owner, status: :lobby, name: "Sala #{i}")
      end

      orphan = insert(:game, owner: orphan_owner, status: :lobby, name: "Sala Orfa")
      Forka.TestHelpers.legacy_delete_player!(orphan_owner)

      {:ok, lv, _html} = live(conn, ~p"/")
      text = lv |> render_async() |> visible_text()

      assert text =~ "Ao vivo · #{limit} salas"
      refute text =~ "mostrando as #{limit} mais recentes"
      refute has_element?(lv, "#rooms-#{orphan.id}")
    end

    test "two players creating rooms concurrently appear exactly once in each open room list",
         %{conn: conn} do
      owner_a = insert(:player, username: "lia")
      owner_b = insert(:player, username: "bruno")
      cat_a = insert(:category, name: "Animais", language: "pt")
      cat_b = insert(:category, name: "Música", language: "pt")

      {:ok, dir_a, _html} = conn |> log_in_player(owner_a) |> live(~p"/")
      _ = render_async(dir_a)

      {:ok, dir_b, _html} = build_conn() |> log_in_player(owner_b) |> live(~p"/")
      _ = render_async(dir_b)

      assert has_element?(dir_a, "#rooms-empty")
      assert has_element?(dir_b, "#rooms-empty")

      test_pid = self()

      # Interleave owner_b's room creation (and a mid-race directory mount) right
      # after owner_a's room is committed and its GameServer is up, immediately
      # before owner_a's :created PubSub broadcast (`Words.list_categories_by_ids/1`).
      :ok =
        Race.after_query(
          test_pid,
          fn metadata ->
            metadata.source == "categories" and is_binary(metadata.query) and
              String.contains?(metadata.query, "ORDER BY")
          end,
          fn ->
            {:ok, game_b} =
              Games.create_room(Forka.Scope.for_player(owner_b), %{
                name: "Sala do Bruno",
                max_players: 4,
                word_options: %{language: "pt", category_ids: [cat_b.id]}
              })

            {:ok, dir_mid_race, _html} =
              build_conn() |> log_in_player(owner_b) |> live(~p"/")

            _ = render_async(dir_mid_race)
            send(test_pid, {:raced, game_b, dir_mid_race})
          end
        )

      {:ok, game_a} =
        Games.create_room(Forka.Scope.for_player(owner_a), %{
          name: "Sala da Lia",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat_a.id]}
        })

      assert_receive {:raced, game_b, dir_mid_race}

      for lv <- [dir_a, dir_b, dir_mid_race] do
        html = render(lv)
        doc = LazyHTML.from_fragment(html)
        text = visible_text(html)

        refute has_element?(lv, "#rooms-empty")
        assert text =~ "Ao vivo · 2 salas"
        assert Enum.count(LazyHTML.query(doc, "#rooms-list > article")) == 2
        assert Enum.count(LazyHTML.query(doc, "#rooms-#{game_a.id}")) == 1
        assert Enum.count(LazyHTML.query(doc, "#rooms-#{game_b.id}")) == 1
        assert text =~ "Sala da Lia"
        assert text =~ "Sala do Bruno"
      end
    end
  end

  describe "entry points and header controls" do
    test "guests have login entry points for create and join and cannot bypass via socket events",
         %{conn: conn} do
      owner = insert(:player, username: "lia")
      {:ok, game} = Games.create_game(owner.id, %{name: "Sala aberta", max_players: 4})

      {:ok, lv, _html} = live(conn, ~p"/")
      _ = render_async(lv)

      assert has_element?(lv, ~s|#create-room-desktop[href="/players/log_in"]|)
      assert has_element?(lv, ~s|#create-room-mobile[href="/players/log_in"]|)
      login = ~p"/players/log_in?return_to=#{~p"/rooms/#{game.id}/join"}"
      assert has_element?(lv, ~s|#rooms-#{game.id} a[href="#{login}"]|, "Entrar")

      # Security S2: forged socket events from an unauthenticated visitor redirect to login
      assert {:error, {:live_redirect, %{to: "/players/log_in"}}} =
               render_hook(lv, "create_room", %{})

      {:ok, lv2, _html} = live(conn, ~p"/")
      _ = render_async(lv2)

      assert {:error, {:live_redirect, %{to: redirect_to}}} =
               render_hook(lv2, "join_room", %{"id" => game.id})

      assert redirect_to == ~p"/players/log_in?return_to=#{~p"/rooms/#{game.id}/join"}"
    end

    test "signed-in players trigger create and join entry points with pt-BR feedback", %{
      conn: conn
    } do
      player = insert(:player, username: "ana")
      {:ok, game} = Games.create_game(player.id, %{name: "Sala aberta", max_players: 4})

      {:ok, lv, _html} = conn |> log_in_player(player) |> live(~p"/")
      _ = render_async(lv)

      lv
      |> element(~s|#rooms-#{game.id} button[phx-click="join_room"]|)
      |> render_click()

      assert_redirect(lv, ~p"/rooms/#{game.id}")

      {:ok, lv_create, _html} = conn |> log_in_player(player) |> live(~p"/")
      _ = render_async(lv_create)
      lv_create |> element("#create-room-desktop") |> render_click()
      assert_redirect(lv_create, ~p"/rooms/new")
    end

    test "redirects authenticated player to /rooms/:id/join when room becomes full before click",
         %{
           conn: conn
         } do
      owner = insert(:player)
      p2 = insert(:player)
      outsider = insert(:player)
      {:ok, game} = Games.create_game(owner.id, %{name: "Sala Quase Cheia", max_players: 2})

      {:ok, lv, _html} = conn |> log_in_player(outsider) |> live(~p"/")
      _ = render_async(lv)

      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(p2), game.id)

      assert {:error, {:live_redirect, %{to: redirect_to}}} =
               render_hook(lv, "join_room", %{"id" => game.id})

      assert redirect_to == ~p"/rooms/#{game.id}/join"
    end

    test "handles malformed join_room payloads without disconnecting", %{conn: conn} do
      {:ok, guest_lv, _html} = live(conn, ~p"/")
      _ = render_async(guest_lv)

      assert {:error, {:live_redirect, %{to: "/players/log_in"}}} =
               render_hook(guest_lv, "join_room", %{})

      {:ok, guest_lv2, _html} = live(conn, ~p"/")
      _ = render_async(guest_lv2)

      assert {:error, {:live_redirect, %{to: "/players/log_in"}}} =
               render_hook(guest_lv2, "join_room", %{"id" => %{"nested" => "bad"}})

      player = insert(:player)
      {:ok, auth_lv, _html} = conn |> log_in_player(player) |> live(~p"/")
      _ = render_async(auth_lv)

      assert render_hook(auth_lv, "join_room", %{}) =~ "Sala não encontrada."

      assert render_hook(auth_lv, "join_room", %{"id" => %{"nested" => "bad"}}) =~
               "Sala não encontrada."
    end

    test "header connects theme toggle and account links for both guests and signed-in players",
         %{conn: conn} do
      guest_doc = conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()
      assert Enum.count(LazyHTML.query(guest_doc, "header [data-theme-toggle]")) == 1
      assert Enum.count(LazyHTML.query(guest_doc, ~s|header a[href="/players/register"]|)) == 1
      assert Enum.count(LazyHTML.query(guest_doc, ~s|header a[href="/players/log_in"]|)) == 1

      player = insert(:player, email: "ana@example.com")

      authed_doc =
        conn
        |> log_in_player(player)
        |> get(~p"/")
        |> html_response(200)
        |> LazyHTML.from_document()

      assert Enum.count(LazyHTML.query(authed_doc, "header [data-theme-toggle]")) == 1
      assert Enum.count(LazyHTML.query(authed_doc, ~s|header a[href="/players/settings"]|)) == 1

      assert Enum.count(
               LazyHTML.query(
                 authed_doc,
                 ~s|header a[href="/players/log_out"][data-method="delete"]|
               )
             ) == 1
    end

    test "unavailable rooms do not render a join entry point", %{conn: conn} do
      owner = insert(:player, username: "lia")
      guest = insert(:player, username: "bruno")

      {:ok, full_game} = Games.create_game(owner.id, %{name: "Sala cheia", max_players: 2})
      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(guest), full_game.id)

      {:ok, lv, _html} = conn |> log_in_player(owner) |> live(~p"/")
      html = render_async(lv)

      assert has_element?(lv, "#rooms-#{full_game.id}")
      assert html =~ "Cheia"
      refute has_element?(lv, ~s|#rooms-#{full_game.id} button[phx-click="join_room"]|)
      refute has_element?(lv, ~s|#rooms-#{full_game.id} a[href="/players/log_in"]|)
    end

    test "crafted player_id in join_room event joins the authenticated actor, never another player",
         %{conn: conn} do
      owner = insert(:player, username: "lia")
      actor = insert(:player, username: "bruno")
      victim = insert(:player, username: "vitima")

      {:ok, game} =
        Games.create_room(Forka.Scope.for_player(owner), %{name: "Sala Segura", max_players: 4})

      {:ok, lv, _html} = conn |> log_in_player(actor) |> live(~p"/")
      _ = render_async(lv)

      assert {:error, {:live_redirect, %{to: redirect_to}}} =
               render_hook(lv, "join_room", %{"id" => game.id, "player_id" => victim.id})

      assert redirect_to == ~p"/rooms/#{game.id}"

      {:ok, lobby} = Games.get_room_lobby(Forka.Scope.for_player(owner), game.id)
      player_ids = Enum.map(lobby.players, & &1.id)
      assert actor.id in player_ids
      refute victim.id in player_ids
    end

    test "clicking join on a room archived just before click stays on directory with archived flash and removes card",
         %{conn: conn} do
      owner = insert(:player, username: "lia")
      joiner = insert(:player, username: "bruno")
      {:ok, game} = Games.create_game(owner.id, %{name: "Sala Arquivando", max_players: 4})

      {:ok, lv, _html} = conn |> log_in_player(joiner) |> live(~p"/")
      _ = render_async(lv)
      assert has_element?(lv, "#rooms-#{game.id}")

      :ok = archive_idle_room!(game.id)
      html = render_hook(lv, "join_room", %{"id" => game.id})

      assert html =~ "Esta sala foi arquivada."
      refute has_element?(lv, "#rooms-#{game.id}")
    end
  end

  describe "join by code" do
    test "the room list opens a code sheet with six empty tiles; Cancel closes it",
         %{conn: conn} do
      player = insert(:player)
      {:ok, lv, _html} = conn |> log_in_player(player) |> live(~p"/")
      _ = render_async(lv)

      assert has_element?(lv, "#join-by-code-button", "Entrar com código")
      refute has_element?(lv, "#join-code-sheet")

      open_code_sheet(lv)

      assert has_element?(lv, "#join-code-sheet #join-code-heading", "Entrar com código")
      assert has_element?(lv, ~s|#join-code-form label[for="join-code-input"]|, "Código da sala")

      assert has_element?(
               lv,
               ~s|#join-code-input[name="room_code[code]"][type="text"][autocomplete="off"][aria-describedby="join-code-input-feedback"]|
             )

      assert has_element?(
               lv,
               "#join-code-input-feedback",
               "6 letras ou números. Maiúsculas e minúsculas tanto faz."
             )

      # a browser cap would cut a long paste into a different, shorter value
      refute has_element?(lv, "#join-code-input[maxlength]")

      for index <- 0..5, do: assert(has_element?(lv, "#join-code-input-tile-#{index}"))
      refute has_element?(lv, "#join-code-input-tile-6")

      assert has_element?(
               lv,
               ~s|#join-code-submit[disabled][form="join-code-form"]|,
               "Entrar na sala"
             )

      lv |> element("#join-code-cancel", "Cancelar") |> render_click()
      refute has_element?(lv, "#join-code-sheet")

      open_code_sheet(lv)
      render_click(lv, "close_code_sheet", %{})
      refute has_element?(lv, "#join-code-sheet")
    end

    test "typed text shows as upper-case tiles without separators and enables join",
         %{conn: conn} do
      player = insert(:player)
      {:ok, lv, _html} = conn |> log_in_player(player) |> live(~p"/")
      _ = render_async(lv)
      open_code_sheet(lv)

      lv |> form("#join-code-form", room_code: %{code: "kx7·4"}) |> render_change()

      for {char, index} <- Enum.with_index(~w(K X 7 4)),
          do: assert(has_element?(lv, "#join-code-input-tile-#{index}", char))

      assert has_element?(lv, "#join-code-submit[disabled]")

      lv |> form("#join-code-form", room_code: %{code: " kx7·42o "}) |> render_change()

      assert has_element?(lv, "#join-code-input-tile-5", "0")
      refute has_element?(lv, "#join-code-submit[disabled]")
      refute has_element?(lv, "#join-code-sheet", "·")

      lv |> form("#join-code-form", room_code: %{code: "kx742q9"}) |> render_change()

      assert has_element?(lv, "#join-code-input-feedback", "O código tem só 6 letras ou números.")
      assert has_element?(lv, ~s|#join-code-input[aria-invalid="true"]|)
      assert has_element?(lv, "#join-code-submit[disabled]")
    end

    test "a valid code typed in lower case joins the room and opens its lobby", %{conn: conn} do
      owner = insert(:player)
      guest = insert(:player)
      {:ok, game} = Games.create_game(owner.id, %{name: "Sala do código", max_players: 4})

      {:ok, lv, _html} = conn |> log_in_player(guest) |> live(~p"/")
      _ = render_async(lv)
      open_code_sheet(lv)

      {head, tail} = game.code |> String.downcase() |> String.split_at(3)

      assert {:error, {:live_redirect, %{to: to}}} =
               lv
               |> form("#join-code-form", room_code: %{code: "#{head} #{tail}"})
               |> render_submit()

      assert to == ~p"/rooms/#{game.id}"
      assert Games.room_participant?(Forka.Scope.for_player(guest), game.id)
    end

    test "a code no room has keeps the sheet open with the reason", %{conn: conn} do
      owner = insert(:player)
      player = insert(:player)
      {:ok, game} = Games.create_game(owner.id, %{name: "Sala do código", max_players: 4})
      wrong_code = if game.code == "ZZZZZZ", do: "yyyyyy", else: "zzzzzz"

      {:ok, lv, _html} = conn |> log_in_player(player) |> live(~p"/")
      _ = render_async(lv)
      open_code_sheet(lv)

      lv |> form("#join-code-form", room_code: %{code: wrong_code}) |> render_submit()

      assert has_element?(
               lv,
               "#join-code-input-feedback",
               "Nenhuma sala tem este código. Confira com quem criou a sala."
             )

      assert has_element?(lv, ~s|#join-code-input[value="#{wrong_code}"]|)
      refute Games.room_participant?(Forka.Scope.for_player(player), game.id)
    end

    test "a full, started, finished or closed room says why it cannot be joined",
         %{conn: conn} do
      owner = insert(:player)
      second = insert(:player)
      outsider = insert(:player)
      insert_list(4, :word)

      {:ok, full_game} = Games.create_game(owner.id, %{name: "Sala cheia", max_players: 2})
      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(second), full_game.id)
      finished = insert(:game, status: :finished)
      archived = insert(:game, status: :archived)

      {:ok, lv, _html} = conn |> log_in_player(outsider) |> live(~p"/")
      _ = render_async(lv)
      open_code_sheet(lv)

      submit_code = fn code ->
        lv |> form("#join-code-form", room_code: %{code: code}) |> render_submit()
      end

      submit_code.(full_game.code)
      assert has_element?(lv, "#join-code-input-feedback", "Esta sala está cheia.")

      :ok = Games.start_game(Forka.Scope.for_player(owner), full_game.id)
      submit_code.(full_game.code)
      assert has_element?(lv, "#join-code-input-feedback", "A partida desta sala já começou.")

      submit_code.(finished.code)
      assert has_element?(lv, "#join-code-input-feedback", "A partida desta sala já terminou.")

      submit_code.(archived.code)
      assert has_element?(lv, "#join-code-input-feedback", "Esta sala foi encerrada.")

      refute Games.room_participant?(Forka.Scope.for_player(outsider), full_game.id)
    end

    test "a seated player goes to the invite page to switch; their own code opens their lobby",
         %{conn: conn} do
      owner = insert(:player)
      seated = insert(:player)
      {:ok, target} = Games.create_game(owner.id, %{name: "Sala alvo", max_players: 4})

      {:ok, own_room} =
        Games.create_room(Forka.Scope.for_player(seated), %{name: "Minha sala", max_players: 4})

      {:ok, lv, _html} = conn |> log_in_player(seated) |> live(~p"/")
      _ = render_async(lv)
      open_code_sheet(lv)

      assert {:error, {:live_redirect, %{to: to}}} =
               lv |> form("#join-code-form", room_code: %{code: target.code}) |> render_submit()

      assert to == ~p"/rooms/#{target.id}/join"
      refute Games.room_participant?(Forka.Scope.for_player(seated), target.id)

      {:ok, lv2, _html} = conn |> log_in_player(seated) |> live(~p"/")
      _ = render_async(lv2)
      open_code_sheet(lv2)

      assert {:error, {:live_redirect, %{to: own_to}}} =
               lv2
               |> form("#join-code-form", room_code: %{code: own_room.code})
               |> render_submit()

      assert own_to == ~p"/rooms/#{own_room.id}"
    end

    test "a signed-out visitor with a valid code goes to log in and back to the invite page",
         %{conn: conn} do
      owner = insert(:player)
      {:ok, game} = Games.create_game(owner.id, %{name: "Sala do código", max_players: 4})
      wrong_code = if game.code == "ZZZZZZ", do: "YYYYYY", else: "ZZZZZZ"

      {:ok, lv, _html} = live(conn, ~p"/")
      _ = render_async(lv)
      open_code_sheet(lv)

      lv |> form("#join-code-form", room_code: %{code: wrong_code}) |> render_submit()

      assert has_element?(
               lv,
               "#join-code-input-feedback",
               "Nenhuma sala tem este código. Confira com quem criou a sala."
             )

      assert {:error, {:live_redirect, %{to: to}}} =
               lv
               |> form("#join-code-form", room_code: %{code: String.downcase(game.code)})
               |> render_submit()

      assert to == ~p"/rooms/#{game.id}/join"
    end

    test "signed-out code opens guest choice while a card asks for login", %{conn: conn} do
      owner = insert(:player)

      {:ok, game} =
        Games.create_room(Forka.Scope.for_player(owner), %{name: "Noite", max_players: 2})

      invite = ~p"/rooms/#{game.id}/join"
      {:ok, cards, _} = live(conn, ~p"/")
      render_async(cards)
      card_link = element(cards, ~s|#rooms-#{game.id} a[aria-label="Entrar na sala Noite"]|)
      login = ~p"/players/log_in?return_to=#{invite}"
      assert render(card_link) =~ ~s|href="#{login}"|
      assert {:error, {:live_redirect, %{to: ^login}}} = render_click(card_link)

      {:ok, sheet, _} = live(conn, ~p"/")
      render_async(sheet)
      sheet |> element("#join-by-code-button") |> render_click()

      sheet
      |> form("#join-code-form", %{"room_code" => %{"code" => game.code}})
      |> render_submit()

      assert_redirect(sheet, invite)
    end

    test "an over-limit value is refused and not kept, on change and on submit", %{conn: conn} do
      owner = insert(:player)
      player = insert(:player)
      {:ok, game} = Games.create_game(owner.id, %{name: "Sala do código", max_players: 4})
      oversized = game.code <> String.duplicate(" ", 64)

      {:ok, lv, _html} = conn |> log_in_player(player) |> live(~p"/")
      _ = render_async(lv)

      for send_code <- [&render_change/1, &render_submit/1] do
        open_code_sheet(lv)
        lv |> form("#join-code-form", room_code: %{code: oversized}) |> send_code.()

        assert has_element?(lv, "#join-code-input-feedback", "O código tem 6 letras ou números.")
        assert has_element?(lv, ~s|#join-code-input[value=""]|)
        assert has_element?(lv, "#join-code-submit[disabled]")
        render_click(lv, "close_code_sheet", %{})
      end

      refute Games.room_participant?(Forka.Scope.for_player(player), game.id)
    end

    test "forged or malformed code events never crash the room list", %{conn: conn} do
      player = insert(:player)
      {:ok, lv, _html} = conn |> log_in_player(player) |> live(~p"/")
      _ = render_async(lv)
      open_code_sheet(lv)

      render_hook(lv, "join_by_code", %{"room_code" => %{"code" => ["x"]}})
      assert has_element?(lv, "#join-code-input-feedback", "O código tem 6 letras ou números.")

      render_hook(lv, "change_code", %{"room_code" => 1})
      refute has_element?(lv, ~s|#join-code-input[aria-invalid="true"]|)

      render_hook(lv, "join_by_code", %{"room_code" => %{"code" => String.duplicate("A", 100)}})
      assert has_element?(lv, "#join-code-input-feedback", "O código tem 6 letras ou números.")

      render_hook(lv, "join_by_code", %{})
      assert has_element?(lv, "#join-code-input-feedback", "O código tem 6 letras ou números.")
    end
  end

  defp open_code_sheet(lv) do
    lv |> element("#join-by-code-button") |> render_click()
    lv
  end
end
