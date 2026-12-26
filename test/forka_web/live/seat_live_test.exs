defmodule ForkaWeb.SeatLiveTest do
  use ForkaWeb.ConnCase

  import Phoenix.LiveViewTest

  import Forka.TestHelpers,
    only: [archive_idle_room!: 1, fix_match_draw: 1, override_game_server_timeouts: 1]

  alias Forka.Games
  alias Forka.Games.GameServer
  alias Forka.Games.Repository
  alias Forka.Scope

  describe "seat card on the room list" do
    test "a lobby seat is pinned with Back to the room and Leave", %{conn: conn} do
      lia = insert(:player, username: "lia")

      {:ok, room} =
        Games.create_room(Scope.for_player(lia), %{name: "Sala da Lia", max_players: 4})

      {:ok, lv, _html} = conn |> log_in_player(lia) |> live_loaded(~p"/")

      assert has_element?(lv, "#seat-card #seat-card-room", "Sala da Lia")
      assert has_element?(lv, "#seat-card-occupancy", "1/4")
      assert has_element?(lv, ~s|#seat-card-return[href="/rooms/#{room.id}"]|)
      assert has_element?(lv, "#seat-card-leave")
    end

    test "a seatless player and a guest see no card", %{conn: conn} do
      {:ok, lv, _html} = conn |> log_in_player(insert(:player)) |> live_loaded(~p"/")
      refute has_element?(lv, "#seat-card")
      {:ok, guest_lv, _html} = live_loaded(build_conn(), ~p"/")
      refute has_element?(guest_lv, "#seat-card")
    end

    test "the card follows the start live and offers only Back to the match",
         %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      insert_list(6, :word)
      {:ok, room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room.id)

      {:ok, lv, _html} = conn |> log_in_player(bruno) |> live_loaded(~p"/")
      assert has_element?(lv, "#seat-card-occupancy", "2/4")

      :ok = Games.start_game(Scope.for_player(lia), room.id)
      _ = render(lv)

      assert has_element?(
               lv,
               ~s|#seat-card-return[href="/rooms/#{room.id}"]|,
               "Voltar para a partida"
             )

      refute has_element?(lv, "#seat-card-leave")

      assert {:error, {:live_redirect, %{to: redirect_to}}} =
               lv |> element("#seat-card-return") |> render_click()

      assert redirect_to == ~p"/rooms/#{room.id}"

      assert {:error, {:live_redirect, %{to: match_to}}} =
               build_conn() |> log_in_player(bruno) |> live(redirect_to)

      assert match_to == ~p"/rooms/#{room.id}/match?draw=1"
    end

    test "the card disappears when the player leaves from another page", %{conn: conn} do
      lia = insert(:player)
      bruno = insert(:player)
      {:ok, room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room.id)

      {:ok, lv, _html} = conn |> log_in_player(bruno) |> live_loaded(~p"/")
      assert has_element?(lv, "#seat-card")

      :ok = Games.leave_game(Scope.for_player(bruno), room.id)
      _ = render(lv)
      refute has_element?(lv, "#seat-card")
    end

    test "account settings open while seated", %{conn: conn} do
      lia = insert(:player)
      {:ok, _room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      assert {:ok, _lv, _html} = conn |> log_in_player(lia) |> live(~p"/players/settings")
    end

    test "a member cancels, then confirms, and leaves", %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      {:ok, room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room.id)

      {:ok, lv, _html} = conn |> log_in_player(bruno) |> live_loaded(~p"/")
      lv |> element("#seat-card-leave") |> render_click()
      assert has_element?(lv, "#seat-leave-confirm", "Sala")
      refute has_element?(lv, "#seat-leave-confirm-handoff")
      lv |> element("#seat-leave-confirm-cancel") |> render_click()
      refute has_element?(lv, "#seat-leave-confirm")

      lv |> element("#seat-card-leave") |> render_click()
      lv |> element("#seat-leave-confirm-confirm") |> render_click()
      refute has_element?(lv, "#seat-card")
      assert {:error, :not_seated} = Games.current_seat(Scope.for_player(bruno))
    end

    test "the owner's modal names the next owner; alone it says the room is archived",
         %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      {:ok, room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room.id)

      {:ok, lv, _html} = conn |> log_in_player(lia) |> live_loaded(~p"/")
      lv |> element("#seat-card-leave") |> render_click()
      assert has_element?(lv, "#seat-leave-confirm-handoff", "bruno")
      lv |> element("#seat-leave-confirm-confirm") |> render_click()
      refute has_element?(lv, "#seat-card")
      bruno_id = bruno.id

      assert {:ok, %{owner_id: ^bruno_id}} =
               Games.get_room_lobby(Scope.for_player(bruno), room.id)

      solo = insert(:player)
      {:ok, solo_room} = Games.create_room(Scope.for_player(solo), %{name: "Só", max_players: 4})
      {:ok, solo_lv, _html} = build_conn() |> log_in_player(solo) |> live_loaded(~p"/")
      solo_lv |> element("#seat-card-leave") |> render_click()
      assert has_element?(solo_lv, "#seat-leave-confirm-archive")
      solo_lv |> element("#seat-leave-confirm-confirm") |> render_click()
      assert Repository.get_game_status(solo_room.id) == {:ok, :archived}
    end

    test "a confirm outside an open dialog leaves nobody", %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      {:ok, room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room.id)
      room_id = room.id

      {:ok, lv, _html} = conn |> log_in_player(bruno) |> live_loaded(~p"/")

      render_hook(lv, "confirm_leave_seat", %{"consequence" => "member"})
      assert has_element?(lv, "#seat-card")
      assert {:ok, %{id: ^room_id}} = Games.current_seat(Scope.for_player(bruno))

      lv |> element("#seat-card-leave") |> render_click()
      lv |> element("#seat-leave-confirm-cancel") |> render_click()
      render_hook(lv, "confirm_leave_seat", %{"consequence" => "member"})
      assert has_element?(lv, "#seat-card")
      assert {:ok, %{id: ^room_id}} = Games.current_seat(Scope.for_player(bruno))
    end

    test "a player who left results for / before rematch sees the room pin live and returns to the lobby",
         %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      outsider = insert(:player, username: "caio")
      cat = insert(:category, name: "Clima", language: "pt")
      for text <- ~w(sol mar lua céu), do: insert(:word, text: text, category: cat)

      {:ok, room} =
        Games.create_room(Scope.for_player(lia), %{
          name: "Sala da Lia",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room.id)
      :ok = Games.start_game(Scope.for_player(lia), room.id)
      :ok = Games.give_up_game(Scope.for_player(lia), room.id)
      :ok = Games.give_up_game(Scope.for_player(bruno), room.id)

      # Bruno left results for / before the rematch; outsider is also on /
      bruno_conn = log_in_player(conn, bruno)
      {:ok, bruno_lv, _} = live_loaded(bruno_conn, ~p"/")
      {:ok, outsider_lv, _} = build_conn() |> log_in_player(outsider) |> live_loaded(~p"/")

      # F-02: Bruno keeps the room pinned while Lia has not restarted: a waiting line, no way in
      assert has_element?(bruno_lv, "#seat-card #seat-card-room", "Sala da Lia")
      assert has_element?(bruno_lv, "#seat-card-waiting", "Esperando lia reiniciar a sala")
      refute has_element?(bruno_lv, "#seat-card-return")
      refute has_element?(bruno_lv, "#seat-card-leave")
      refute has_element?(outsider_lv, "#seat-card")

      # Lia triggers rematch -> the same pin leads to the lobby live; outsider sees no card
      :ok = Games.restart_game(Scope.for_player(lia), room.id)
      _ = render_async(bruno_lv)
      _ = render_async(outsider_lv)

      refute has_element?(bruno_lv, "#seat-card-waiting")

      assert has_element?(bruno_lv, "#seat-card #seat-card-room", "Sala da Lia")

      assert has_element?(
               bruno_lv,
               ~s|#seat-card-return[href="/rooms/#{room.id}"]|,
               "Voltar para a sala"
             )

      refute has_element?(outsider_lv, "#seat-card")
      refute has_element?(outsider_lv, "#seat-loading")

      # Clicking Voltar para a sala returns Bruno to the lobby
      {:ok, lobby_lv, _} =
        bruno_lv
        |> element("#seat-card-return")
        |> render_click()
        |> follow_redirect(bruno_conn, ~p"/rooms/#{room.id}")

      assert has_element?(lobby_lv, "#room-waiting-status", "Esperando lia começar")
    end

    test "a player who left results and joined another room keeps the other room pinned when the old room restarts",
         %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      cat = insert(:category, name: "Clima", language: "pt")
      for text <- ~w(sol mar lua céu), do: insert(:word, text: text, category: cat)

      {:ok, room_a} =
        Games.create_room(Scope.for_player(lia), %{
          name: "Sala A",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room_a.id)
      :ok = Games.start_game(Scope.for_player(lia), room_a.id)
      :ok = Games.give_up_game(Scope.for_player(lia), room_a.id)
      :ok = Games.give_up_game(Scope.for_player(bruno), room_a.id)

      {:ok, room_b} =
        Games.create_room(Scope.for_player(bruno), %{name: "Sala B", max_players: 4})

      {:ok, bruno_lv, _} = conn |> log_in_player(bruno) |> live_loaded(~p"/")
      assert has_element?(bruno_lv, "#seat-card #seat-card-room", "Sala B")

      :ok = Games.restart_game(Scope.for_player(lia), room_a.id)
      _ = render(bruno_lv)

      assert has_element?(bruno_lv, "#seat-card #seat-card-room", "Sala B")
      assert has_element?(bruno_lv, ~s|#seat-card-return[href="/rooms/#{room_b.id}"]|)
    end

    test "an active seat elsewhere is authoritative over the ended room waiting for a rematch",
         %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      cat = insert(:category, name: "Clima", language: "pt")
      for text <- ~w(sol mar lua céu), do: insert(:word, text: text, category: cat)

      {:ok, room_a} =
        Games.create_room(Scope.for_player(lia), %{
          name: "Sala A",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room_a.id)
      :ok = Games.start_game(Scope.for_player(lia), room_a.id)
      :ok = Games.give_up_game(Scope.for_player(lia), room_a.id)
      :ok = Games.give_up_game(Scope.for_player(bruno), room_a.id)

      # Waiting on the ended room alone: no active seat, so the pending rematch is read
      assert {:error, :not_seated} = Games.current_seat(Scope.for_player(bruno))
      assert {:ok, %{id: id}} = Games.pending_rematch(Scope.for_player(bruno))
      assert id == room_a.id
      assert {:error, :not_seated} = Games.pending_rematch(Scope.for_player(lia))

      {:ok, room_b} =
        Games.create_room(Scope.for_player(bruno), %{name: "Sala B", max_players: 4})

      {:ok, lv, _} = conn |> log_in_player(bruno) |> live_loaded(~p"/")

      assert has_element?(lv, "#seat-card #seat-card-room", "Sala B")
      assert has_element?(lv, ~s|#seat-card-return[href="/rooms/#{room_b.id}"]|)
      refute has_element?(lv, "#seat-card-waiting")
    end

    test "the waiting pin goes away when the restart drops the guest", %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      cat = insert(:category, name: "Clima", language: "pt")
      for text <- ~w(sol mar lua céu), do: insert(:word, text: text, category: cat)

      {:ok, room_a} =
        Games.create_room(Scope.for_player(lia), %{
          name: "Sala A",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room_a.id)
      :ok = Games.start_game(Scope.for_player(lia), room_a.id)
      :ok = Games.give_up_game(Scope.for_player(lia), room_a.id)
      :ok = Games.give_up_game(Scope.for_player(bruno), room_a.id)

      {:ok, lv, _} = conn |> log_in_player(bruno) |> live_loaded(~p"/")
      assert has_element?(lv, "#seat-card-waiting")

      {:ok, _room_b} =
        Games.create_room(Scope.for_player(bruno), %{name: "Sala B", max_players: 4})

      :ok = Games.restart_game(Scope.for_player(lia), room_a.id)
      _ = render_async(lv)

      refute has_element?(lv, "#seat-card-waiting")
      assert has_element?(lv, "#seat-card-room", "Sala B")
    end

    test "pin badge shows Na sala for a lobby match", %{conn: conn} do
      lia = insert(:player, username: "lia")

      {:ok, _room} =
        Games.create_room(Scope.for_player(lia), %{name: "Sala Espera", max_players: 4})

      {:ok, lv, _} = conn |> log_in_player(lia) |> live_loaded(~p"/")
      assert has_element?(lv, "#seat-card-room", "Na sala")
      refute has_element?(lv, "#seat-card-room", "Aguardando jogadores")
    end

    test "pin badge shows Jogando for a match in play", %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      insert_list(4, :word)
      {:ok, room} = Games.create_room(Scope.for_player(lia), %{name: "Sala Jogo", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room.id)
      :ok = Games.start_game(Scope.for_player(lia), room.id)

      {:ok, lv, _} = conn |> log_in_player(bruno) |> live_loaded(~p"/")
      assert has_element?(lv, "#seat-card-room", "Jogando")
      refute has_element?(lv, "#seat-card-room", "Em andamento")
    end

    test "pin badge shows Terminada for a finished match", %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      cat = insert(:category, name: "Clima", language: "pt")
      words = ~w(sol mar lua céu)
      for text <- words, do: insert(:word, text: text, category: cat)

      {:ok, room} =
        Games.create_room(Scope.for_player(lia), %{
          name: "Sala Fim",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      lia_scope = Scope.for_player(lia)
      bruno_scope = Scope.for_player(bruno)
      {:ok, :joined} = Games.join_room(bruno_scope, room.id)
      fix_match_draw(player_order: [lia.id, bruno.id], word_order: words)
      :ok = Games.start_game(lia_scope, room.id)

      for {scope, letter} <-
            Enum.map(~w(s o l), &{lia_scope, &1}) ++
              Enum.map(~w(m a r), &{bruno_scope, &1}) ++
              Enum.map(~w(l u a), &{lia_scope, &1}) ++
              Enum.map(~w(c e u), &{bruno_scope, &1}),
          do: :ok = Games.guess(scope, room.id, letter)

      {:ok, lv, _} = conn |> log_in_player(bruno) |> live_loaded(~p"/")
      assert has_element?(lv, "#seat-card-room", "Terminada")
      refute has_element?(lv, "#seat-card-room", "Finalizada")
    end

    test "pin badge shows Terminada when everyone gives up", %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      cat = insert(:category, name: "Clima", language: "pt")
      for text <- ~w(sol mar lua céu), do: insert(:word, text: text, category: cat)

      {:ok, room} =
        Games.create_room(Scope.for_player(lia), %{
          name: "Sala Desistida",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room.id)
      :ok = Games.start_game(Scope.for_player(lia), room.id)
      :ok = Games.give_up_game(Scope.for_player(lia), room.id)
      :ok = Games.give_up_game(Scope.for_player(bruno), room.id)

      {:ok, lv, _} = conn |> log_in_player(bruno) |> live_loaded(~p"/")
      assert has_element?(lv, "#seat-card-room", "Terminada")
      refute has_element?(lv, "#seat-card-room", "Encerrada")
    end

    test "waiting pin disappears when its finished room archives", %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")

      room =
        insert(:game,
          owner: lia,
          name: "Sala da Lia",
          status: :finished,
          game_player: [
            %Forka.Games.Schemas.GamePlayer{player_id: lia.id, position: 0},
            %Forka.Games.Schemas.GamePlayer{player_id: bruno.id, position: 1}
          ]
        )

      {:ok, lv, _} = conn |> log_in_player(bruno) |> live_loaded(~p"/")
      assert has_element?(lv, "#seat-card #seat-card-room", "Sala da Lia")
      assert has_element?(lv, "#seat-card-waiting", "Esperando lia reiniciar a sala")

      :ok = archive_idle_room!(room.id)
      _ = render_async(lv)

      refute has_element?(lv, "#seat-card")
      refute has_element?(lv, "#seat-card-waiting")
    end

    test "waiting pin disappears when idle finished room times out", %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")

      room =
        insert(:game,
          owner: lia,
          name: "Sala da Lia",
          status: :finished,
          game_player: [
            %Forka.Games.Schemas.GamePlayer{player_id: lia.id, position: 0},
            %Forka.Games.Schemas.GamePlayer{player_id: bruno.id, position: 1}
          ]
        )

      {:ok, lv, _} = conn |> log_in_player(bruno) |> live_loaded(~p"/")
      assert has_element?(lv, "#seat-card #seat-card-room", "Sala da Lia")
      assert has_element?(lv, "#seat-card-waiting", "Esperando lia reiniciar a sala")

      pid = GameServer.whereis(room.id)
      assert is_pid(pid)
      ref = Process.monitor(pid)
      send(pid, :timeout)
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}

      _ = render_async(lv)

      assert Repository.get_game_status(room.id) == {:ok, :archived}
      refute has_element?(lv, "#seat-card")
      refute has_element?(lv, "#seat-card-waiting")
    end

    test "pinned room and directory owner update when pinned lobby owner is removed", %{
      conn: conn
    } do
      lia = insert(:player, username: "lia")
      caio = insert(:player, username: "caio")
      bruno = insert(:player, username: "bruno")

      room =
        insert(:game,
          owner: lia,
          name: "Sala da Lia",
          status: :lobby,
          game_player: [
            %Forka.Games.Schemas.GamePlayer{player_id: lia.id, position: 0},
            %Forka.Games.Schemas.GamePlayer{player_id: caio.id, position: 1},
            %Forka.Games.Schemas.GamePlayer{player_id: bruno.id, position: 2}
          ]
        )

      {:ok, lv, _} = conn |> log_in_player(bruno) |> live_loaded(~p"/")
      assert has_element?(lv, "#seat-card #seat-card-room", "Sala da Lia")
      assert has_element?(lv, "#seat-card-occupancy", "3/4 jogadores")
      assert has_element?(lv, "#rooms-#{room.id}", "lia")

      :ok = Games.remove_player_from_games(lia.id)
      _ = render_async(lv)

      assert has_element?(lv, "#seat-card-occupancy", "2/4 jogadores")
      assert has_element?(lv, "#rooms-#{room.id}", "caio")
    end

    test "waiting pin keeps lia when pinned finished room owner is removed, and updates on transfer",
         %{conn: conn} do
      lia = insert(:player, username: "lia")
      caio = insert(:player, username: "caio")
      bruno = insert(:player, username: "bruno")

      room =
        insert(:game,
          owner: lia,
          name: "Sala da Lia",
          status: :finished,
          game_player: [
            %Forka.Games.Schemas.GamePlayer{player_id: lia.id, position: 0},
            %Forka.Games.Schemas.GamePlayer{player_id: caio.id, position: 1},
            %Forka.Games.Schemas.GamePlayer{player_id: bruno.id, position: 2}
          ]
        )

      {:ok, lv, _} = conn |> log_in_player(bruno) |> live_loaded(~p"/")
      assert has_element?(lv, "#seat-card-waiting", "Esperando lia reiniciar a sala")

      :ok = Games.remove_player_from_games(lia.id)
      _ = render_async(lv)

      assert has_element?(lv, "#seat-card-waiting", "Esperando lia reiniciar a sala")

      assert :ok = Games.transfer_ownership(Scope.for_player(lia), room.id, caio.id)
      _ = render_async(lv)

      assert has_element?(lv, "#seat-card-waiting", "Esperando caio reiniciar a sala")
    end
  end

  describe "a seat whose room does not answer" do
    setup do
      override_game_server_timeouts(call_timeout_ms: 50, ready_timeout_ms: 50)
      :ok
    end

    defp suspend_room(room_id) do
      pid = GameServer.whereis(room_id)
      :ok = :sys.suspend(pid)

      on_exit(fn ->
        :ok = :sys.resume(pid)
        # Let the room drain the timed-out calls while the sandbox is still open.
        _ = :sys.get_state(pid)
      end)
    end

    test "a leave that times out, then a timed-out re-read, keeps the seat card",
         %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      {:ok, room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room.id)

      {:ok, lv, _html} = conn |> log_in_player(bruno) |> live_loaded(~p"/")
      suspend_room(room.id)

      lv |> element("#seat-card-leave") |> render_click()
      lv |> element("#seat-leave-confirm-confirm") |> render_click()

      assert has_element?(lv, "#flash-error", "A sala demorou demais")
      assert has_element?(lv, "#seat-card-room", "Sala")
    end

    test "opening the room list while the seat's room is silent flashes and keeps the page",
         %{conn: conn} do
      lia = insert(:player, username: "lia")
      {:ok, room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      suspend_room(room.id)

      {:ok, lv, _html} = conn |> log_in_player(lia) |> live_loaded(~p"/")

      assert has_element?(lv, "#flash-error", "A sala demorou demais")
    end

    test "the room list static render shows the failed seat", %{conn: conn} do
      lia = insert(:player, username: "lia")
      {:ok, room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      suspend_room(room.id)

      html = conn |> log_in_player(lia) |> get(~p"/") |> html_response(200)
      doc = LazyHTML.from_fragment(html)

      assert LazyHTML.query(doc, "#seat-read-failed #seat-retry") |> Enum.count() == 1
      assert LazyHTML.query(doc, "#seat-card") |> Enum.empty?()
      assert LazyHTML.query(doc, "#flash-error") |> LazyHTML.text() =~ "A sala demorou demais"
    end

    test "an invite page keeps the seat when the leave and the re-read both time out",
         %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      caio = insert(:player, username: "caio")
      {:ok, a} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), a.id)
      {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})

      {:ok, lv, _html} = conn |> log_in_player(lia) |> live_loaded(~p"/rooms/#{b.id}/join")
      lv |> element("#seat-notice-switch") |> render_click()
      suspend_room(a.id)
      lv |> element("#seat-switch-confirm-confirm") |> render_click()

      assert has_element?(lv, "#flash-error", "A sala demorou demais")
      assert has_element?(lv, "#seat-notice", "Sala A")
      refute has_element?(lv, "#invite-join-button")
    end

    test "an invite page opened while the seat's room is silent flashes",
         %{conn: conn} do
      lia = insert(:player, username: "lia")
      caio = insert(:player, username: "caio")
      {:ok, a} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
      {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})
      suspend_room(a.id)

      {:ok, lv, _html} = conn |> log_in_player(lia) |> live_loaded(~p"/rooms/#{b.id}/join")

      assert has_element?(lv, "#flash-error", "A sala demorou demais")
    end

    test "waiting pin ignores updates from another room", %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      caio = insert(:player, username: "caio")

      room_a =
        insert(:game,
          owner: lia,
          name: "Sala A",
          status: :finished,
          game_player: [
            %Forka.Games.Schemas.GamePlayer{player_id: lia.id, position: 0},
            %Forka.Games.Schemas.GamePlayer{player_id: bruno.id, position: 1}
          ]
        )

      {:ok, room_b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})

      {:ok, lv, _} = conn |> log_in_player(bruno) |> live_loaded(~p"/")
      assert has_element?(lv, "#seat-card-waiting", "Esperando lia reiniciar a sala")

      suspend_room(room_a.id)

      :ok = archive_idle_room!(room_b.id)
      _ = render_async(lv)

      assert has_element?(lv, "#seat-card #seat-card-room", "Sala A")
      assert has_element?(lv, "#seat-card-waiting", "Esperando lia reiniciar a sala")
      refute has_element?(lv, "#flash-error")
    end
  end

  describe "a seat that loads after mount" do
    defp suspended(room_id), do: GameServer.whereis(room_id) |> tap(&:sys.suspend/1)

    test "the room list shows a skeleton, then the card", %{conn: conn} do
      lia = insert(:player, username: "lia")
      {:ok, room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      conn = conn |> log_in_player(lia) |> get(~p"/")
      pid = suspended(room.id)

      {:ok, lv, _html} = live(conn)

      try do
        assert has_element?(lv, "#seat-loading")
        refute has_element?(lv, "#seat-card")
      after
        :sys.resume(pid)
      end

      render_async(lv)
      assert has_element?(lv, "#seat-card-room", "Sala")
      refute has_element?(lv, "#seat-loading")
      refute has_element?(lv, "#flash-error")
    end

    test "the room list shows a failed seat with retry, and the rooms stay usable",
         %{conn: conn} do
      override_game_server_timeouts(call_timeout_ms: 50, ready_timeout_ms: 50)
      lia = insert(:player, username: "lia")
      {:ok, room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})
      conn = conn |> log_in_player(lia) |> get(~p"/")
      pid = suspended(room.id)

      {:ok, lv, _html} = live(conn)

      try do
        render_async(lv, 1_000)
        assert has_element?(lv, "#flash-error", "A sala demorou demais")
        assert has_element?(lv, "#seat-read-failed")
        refute has_element?(lv, "#seat-card")
        assert has_element?(lv, "#rooms-list")
        assert has_element?(lv, "#create-room-desktop")
      after
        :sys.resume(pid)
      end

      _ = :sys.get_state(pid)
      # Hold the room again, with a long timeout, so the retry cannot finish before the
      # skeleton is checked.
      override_game_server_timeouts(call_timeout_ms: 5_000, ready_timeout_ms: 5_000)
      :ok = :sys.suspend(pid)

      try do
        lv |> element("#seat-retry") |> render_click()
        assert has_element?(lv, "#seat-loading")
      after
        :sys.resume(pid)
      end

      render_async(lv)
      assert has_element?(lv, "#seat-card-room", "Sala")
      refute has_element?(lv, "#seat-read-failed")
    end

    test "an invite offers no Join until the seat is known", %{conn: conn} do
      lia = insert(:player, username: "lia")
      caio = insert(:player, username: "caio")
      {:ok, mine} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
      {:ok, other} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})
      conn = conn |> log_in_player(lia) |> get(~p"/rooms/#{other.id}/join")
      pid = suspended(mine.id)

      {:ok, lv, _html} = live(conn)

      try do
        assert has_element?(lv, "#seat-loading")
        refute has_element?(lv, "#invite-join-button")
        refute has_element?(lv, "#seat-notice")
      after
        :sys.resume(pid)
      end

      render_async(lv)
      assert has_element?(lv, "#seat-notice", "Sala A")
      refute has_element?(lv, "#invite-join-button")
    end

    test "an invite for a seatless player shows Join once the seat is known", %{conn: conn} do
      lia = insert(:player, username: "lia")
      caio = insert(:player, username: "caio")
      {:ok, other} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})

      {:ok, lv, _html} = conn |> log_in_player(lia) |> live(~p"/rooms/#{other.id}/join")

      render_async(lv)
      refute has_element?(lv, "#seat-loading")
      assert has_element?(lv, "#invite-join-button")
    end

    test "an invite shows a failed seat with retry instead of Join", %{conn: conn} do
      override_game_server_timeouts(call_timeout_ms: 50, ready_timeout_ms: 50)
      lia = insert(:player, username: "lia")
      caio = insert(:player, username: "caio")
      {:ok, mine} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
      {:ok, other} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})
      conn = conn |> log_in_player(lia) |> get(~p"/rooms/#{other.id}/join")
      pid = suspended(mine.id)

      {:ok, lv, _html} = live(conn)

      try do
        render_async(lv, 1_000)
        assert has_element?(lv, "#flash-error", "A sala demorou demais")
        assert has_element?(lv, "#seat-read-failed")
        assert has_element?(lv, "#invite-directory-link")
        refute has_element?(lv, "#invite-join-button")
      after
        :sys.resume(pid)
      end

      _ = :sys.get_state(pid)
      lv |> element("#seat-retry") |> render_click()
      render_async(lv)
      assert has_element?(lv, "#seat-notice", "Sala A")
      refute has_element?(lv, "#seat-read-failed")
    end

    test "a full invite shows a failed seat with retry", %{conn: conn} do
      override_game_server_timeouts(call_timeout_ms: 50, ready_timeout_ms: 50)
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      caio = insert(:player, username: "caio")
      {:ok, mine} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
      {:ok, full} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 2})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), full.id)
      conn = conn |> log_in_player(lia) |> get(~p"/rooms/#{full.id}/join")
      pid = suspended(mine.id)

      {:ok, lv, _html} = live(conn)

      try do
        render_async(lv, 1_000)
        assert has_element?(lv, "#flash-error", "A sala demorou demais")
        assert has_element?(lv, "#seat-read-failed #seat-retry")
        assert has_element?(lv, "#invite-directory-link")
        refute has_element?(lv, "#invite-join-button")
      after
        :sys.resume(pid)
      end

      _ = :sys.get_state(pid)
      lv |> element("#seat-retry") |> render_click()
      render_async(lv)
      assert has_element?(lv, "#seat-notice", "Sala A")
      refute has_element?(lv, "#seat-read-failed")
    end

    test "the form stays without a skeleton while the seat loads", %{conn: conn} do
      lia = insert(:player, username: "lia")
      {:ok, mine} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
      conn = conn |> log_in_player(lia) |> get(~p"/rooms/new")
      pid = suspended(mine.id)

      {:ok, lv, _html} = live(conn)

      try do
        assert has_element?(lv, "#room-form")
        refute has_element?(lv, "#seat-loading")
        refute has_element?(lv, "#seat-read-failed")
      after
        :sys.resume(pid)
      end

      render_async(lv)
      assert has_element?(lv, "#seat-notice", "Sala A")
      refute has_element?(lv, "#room-form")
    end

    test "the form shows a failed seat with retry and no fields", %{conn: conn} do
      override_game_server_timeouts(call_timeout_ms: 50, ready_timeout_ms: 50)
      lia = insert(:player, username: "lia")
      {:ok, mine} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
      conn = conn |> log_in_player(lia) |> get(~p"/rooms/new")
      pid = suspended(mine.id)

      {:ok, lv, _html} = live(conn)

      try do
        render_async(lv, 1_000)
        assert has_element?(lv, "#flash-error", "A sala demorou demais")
        assert has_element?(lv, "#seat-read-failed #seat-retry")
        refute has_element?(lv, "#room-form")
      after
        :sys.resume(pid)
      end

      _ = :sys.get_state(pid)
      lv |> element("#seat-retry") |> render_click()
      render_async(lv)
      assert has_element?(lv, "#seat-notice", "Sala A")
      refute has_element?(lv, "#seat-read-failed")
      refute has_element?(lv, "#room-form")
    end
  end

  describe "room form while seated" do
    test "a seated player sees the notice and no form fields", %{conn: conn} do
      lia = insert(:player)

      {:ok, room} =
        Games.create_room(Scope.for_player(lia), %{
          name: "Anticonstitucionalmente",
          max_players: 4
        })

      {:ok, lv, _html} = conn |> log_in_player(lia) |> live(~p"/rooms/new")
      _ = render_async(lv)

      assert has_element?(lv, "#seat-notice", "Anticonstitucionalmente")
      assert has_element?(lv, ~s|#seat-notice-return[href="/rooms/#{room.id}"]|)
      refute has_element?(lv, "#room-form")
      refute has_element?(lv, "#room-name")
      refute has_element?(lv, "#room-form-submit")
    end

    test "a player without a seat sees the form", %{conn: conn} do
      lia = insert(:player)
      {:ok, lv, _html} = conn |> log_in_player(lia) |> live(~p"/rooms/new")
      _ = render_async(lv)

      assert has_element?(lv, "#room-form")
      assert has_element?(lv, "#room-name")
      refute has_element?(lv, "#seat-notice")
    end

    test "a seat taken after the form opened is still refused on submit", %{conn: conn} do
      lia = insert(:player)
      {:ok, lv, _html} = conn |> log_in_player(lia) |> live(~p"/rooms/new")
      _ = render_async(lv)

      {:ok, _room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})

      lv |> form("#room-form", room_settings: %{name: "Outra"}) |> render_submit()
      {path, flash} = assert_redirect(lv)
      assert path == "/"

      assert flash["error"] ==
               "Você já está em uma sala. Saia dela antes de criar outra."
    end
  end

  describe "invite page for a seated player" do
    test "a lobby seat shows the notice and Leave and join moves the seat",
         %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      caio = insert(:player, username: "caio")
      {:ok, a} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), a.id)
      {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})

      {:ok, lv, _html} = conn |> log_in_player(lia) |> live_loaded(~p"/rooms/#{b.id}/join")
      assert has_element?(lv, "#seat-notice", "Sala A")
      assert has_element?(lv, ~s|#seat-notice-return[href="/rooms/#{a.id}"]|)
      refute has_element?(lv, "#invite-join-button")
      assert has_element?(lv, "#seat-notice-switch.text-danger-ink")

      lv |> element("#seat-notice-switch") |> render_click()
      assert has_element?(lv, "#seat-switch-confirm-handoff", "bruno")

      assert {:error, {:live_redirect, %{to: to}}} =
               lv |> element("#seat-switch-confirm-confirm") |> render_click()

      assert to == "/rooms/#{b.id}"
      b_id = b.id
      assert {:ok, %{id: ^b_id}} = Games.current_seat(Scope.for_player(lia))
      bruno_id = bruno.id
      assert {:ok, %{owner_id: ^bruno_id}} = Games.get_room_lobby(Scope.for_player(bruno), a.id)
    end

    test "a Match seat links back to the Match without Leave and join", %{conn: conn} do
      lia = insert(:player)
      bruno = insert(:player)
      caio = insert(:player)
      insert_list(6, :word)
      {:ok, a} = Games.create_room(Scope.for_player(lia), %{name: "Partida", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), a.id)
      :ok = Games.start_game(Scope.for_player(lia), a.id)
      {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})

      {:ok, lv, _html} = conn |> log_in_player(lia) |> live_loaded(~p"/rooms/#{b.id}/join")

      assert has_element?(
               lv,
               "#seat-notice",
               "Você já está jogando uma partida. Pode entrar em outra sala quando ela terminar."
             )

      refute has_element?(lv, "#seat-notice", "Sua partida está em andamento")

      assert has_element?(
               lv,
               ~s|#seat-notice-return[href="/rooms/#{a.id}"]|,
               "Voltar para a partida"
             )

      refute has_element?(lv, "#seat-notice-switch")

      assert {:error, {:live_redirect, %{to: match_to}}} =
               build_conn() |> log_in_player(lia) |> live(~p"/rooms/#{a.id}")

      assert match_to == ~p"/rooms/#{a.id}/match?draw=1"

      render_hook(lv, "confirm_switch_seat", %{"consequence" => "member"})
      assert has_element?(lv, "#seat-notice")
      a_id = a.id
      assert {:ok, %{id: ^a_id}} = Games.current_seat(Scope.for_player(lia))

      {:ok, lobby_b} = Games.get_room_lobby(Scope.for_player(caio), b.id)
      assert Enum.map(lobby_b.players, & &1.id) == [caio.id]
    end

    test "seat notice says already playing in English" do
      seat = %Forka.Games.RoomLobby{
        id: "room-1",
        name: "Partida",
        status: :playing,
        players: []
      }

      Gettext.put_locale(ForkaWeb.Gettext, "en")

      html =
        try do
          render_component(&ForkaWeb.SeatComponents.seat_notice/1, %{
            seat: seat,
            switchable?: false
          })
        after
          Gettext.put_locale(ForkaWeb.Gettext, "pt_BR")
        end

      text = visible_text(html)

      assert text =~
               "You're already playing a match. You can join another room when it ends."

      refute text =~ "Your match is in progress"
    end

    test "a confirm outside an open dialog moves nobody", %{conn: conn} do
      lia = insert(:player)
      bruno = insert(:player)
      caio = insert(:player)
      {:ok, a} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), a.id)
      {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})
      a_id = a.id

      {:ok, lv, _html} = conn |> log_in_player(bruno) |> live_loaded(~p"/rooms/#{b.id}/join")

      render_hook(lv, "confirm_switch_seat", %{"consequence" => "member"})
      assert has_element?(lv, "#seat-notice")
      assert {:ok, %{id: ^a_id}} = Games.current_seat(Scope.for_player(bruno))

      lv |> element("#seat-notice-switch") |> render_click()
      lv |> element("#seat-switch-confirm-cancel") |> render_click()
      refute has_element?(lv, "#seat-switch-confirm")
      render_hook(lv, "confirm_switch_seat", %{"consequence" => "member"})
      assert has_element?(lv, "#seat-notice")
      assert {:ok, %{id: ^a_id}} = Games.current_seat(Scope.for_player(bruno))
    end

    test "the notice gives way to Join when the seat ends elsewhere, dialog open or not",
         %{conn: conn} do
      lia = insert(:player)
      bruno = insert(:player)
      caio = insert(:player)
      {:ok, a} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), a.id)
      {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})

      {:ok, lv, _html} = conn |> log_in_player(bruno) |> live_loaded(~p"/rooms/#{b.id}/join")
      lv |> element("#seat-notice-switch") |> render_click()
      assert has_element?(lv, "#seat-switch-confirm")

      :ok = Games.leave_game(Scope.for_player(bruno), a.id)
      _ = render(lv)

      refute has_element?(lv, "#seat-notice")
      refute has_element?(lv, "#seat-switch-confirm")
      assert has_element?(lv, "#invite-join-button")
    end

    test "an ended source with a stale open dialog shows no error about the destination",
         %{conn: conn} do
      lia = insert(:player)
      caio = insert(:player)

      ended =
        insert(:game,
          owner: lia,
          status: :finished,
          game_player: [%Forka.Games.Schemas.GamePlayer{player_id: lia.id, position: 0}]
        )

      {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})
      {:ok, lv, _html} = conn |> log_in_player(lia) |> live_loaded(~p"/rooms/#{b.id}/join")
      assert has_element?(lv, "#invite-join-button")

      # The seat the page holds is stale: the room ended after the page read it. The status
      # cannot be flipped in the database here (the GameServer caches it), so the stale seat
      # is planted in the LiveView.
      stale = %Forka.Games.RoomLobby{
        id: ended.id,
        name: "Velha",
        status: :lobby,
        is_owner?: true,
        participant?: true,
        players: []
      }

      :sys.replace_state(lv.pid, fn state ->
        socket =
          state.socket
          |> Phoenix.Component.assign(:seat, stale)
          |> Phoenix.Component.assign(:confirm_switch?, true)

        %{state | socket: socket}
      end)

      render_hook(lv, "confirm_switch_seat", %{"consequence" => "archive"})

      refute has_element?(lv, "#seat-switch-confirm")
      refute has_element?(lv, "#seat-notice")
      # The error state is the first branch of the invite's `cond`, so the join button only
      # renders when no error state (such as "Já estão jogando") was set.
      assert has_element?(lv, "#invite-join-button")
    end

    test "Entrar in the room list lands on the notice, not on an error", %{conn: conn} do
      lia = insert(:player)
      caio = insert(:player)
      {:ok, _a} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
      {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})
      conn = log_in_player(conn, lia)

      {:ok, lv, _html} = live_loaded(conn, ~p"/")
      _ = render_async(lv)

      {:ok, invite_lv, _html} =
        lv
        |> element(~s|#rooms-list button[phx-value-id="#{b.id}"]|)
        |> render_click()
        |> follow_redirect(conn, ~p"/rooms/#{b.id}/join")

      _ = render_async(invite_lv)
      assert has_element?(invite_lv, "#seat-notice", "Sala A")
      refute has_element?(invite_lv, "#invite-join-button")
    end

    test "a join refused by a seat taken after mount shows the notice", %{conn: conn} do
      lia = insert(:player)
      caio = insert(:player)
      {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})
      {:ok, lv, _html} = conn |> log_in_player(lia) |> live_loaded(~p"/rooms/#{b.id}/join")
      {:ok, _a} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})

      lv |> element("#invite-join-button") |> render_click()

      assert has_element?(lv, "#seat-notice", "Sala A")
      refute has_element?(lv, "#invite-join-button")
    end
  end

  describe "the invited room changes while the dialog is open" do
    test "a started target is refused and the player keeps the room", %{conn: conn} do
      insert_list(6, :word)
      edu = insert(:player)
      fabi = Scope.for_player(insert(:player))
      {:ok, a} = Games.create_room(Scope.for_player(edu), %{name: "Sala do Edu", max_players: 4})
      {:ok, b} = Games.create_room(fabi, %{name: "Sala B", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(insert(:player)), b.id)

      {:ok, lv, _html} = conn |> log_in_player(edu) |> live_loaded(~p"/rooms/#{b.id}/join")
      :ok = Games.start_game(fabi, b.id)
      lv |> element("#seat-notice-switch") |> render_click()
      lv |> element("#seat-switch-confirm-confirm") |> render_click()

      assert has_element?(lv, "#room-invite-card h2", "Já estão jogando")
      refute has_element?(lv, "#room-invite-card h2", "Partida em andamento")
      assert has_element?(lv, ~s|#seat-notice-return[href="/rooms/#{a.id}"]|)
      refute has_element?(lv, "#seat-notice-switch")
      refute has_element?(lv, "#seat-switch-confirm")
      a_id = a.id
      assert {:ok, %{id: ^a_id}} = Games.current_seat(Scope.for_player(edu))
    end
  end

  describe "invite page of a room a seated player cannot join" do
    setup %{conn: conn} do
      lia = insert(:player)
      {:ok, a} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
      %{conn: log_in_player(conn, lia), lia: lia, a: a}
    end

    test "a full room keeps the notice and the way back", %{conn: conn, lia: lia, a: a} do
      {:ok, b} =
        Games.create_room(Scope.for_player(insert(:player)), %{name: "Sala B", max_players: 2})

      {:ok, :joined} = Games.join_room(Scope.for_player(insert(:player)), b.id)

      {:ok, lv, _html} = live_loaded(conn, ~p"/rooms/#{b.id}/join")

      assert has_element?(lv, "#room-invite-card h2", "Sala cheia")
      assert has_element?(lv, "#seat-notice", "Sala A")
      assert has_element?(lv, ~s|#seat-notice-return[href="/rooms/#{a.id}"]|)
      refute has_element?(lv, "#seat-notice-switch")

      # Forged events: with nothing to join, the seat is never given up.
      render_hook(lv, "ask_switch_seat", %{})
      refute has_element?(lv, "#seat-switch-confirm")
      render_hook(lv, "confirm_switch_seat", %{"consequence" => "archive"})
      a_id = a.id
      assert {:ok, %{id: ^a_id}} = Games.current_seat(Scope.for_player(lia))
    end

    test "a playing room keeps the notice and the way back", %{conn: conn, a: a} do
      insert_list(6, :word)
      owner = Scope.for_player(insert(:player))
      {:ok, b} = Games.create_room(owner, %{name: "Sala B", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(insert(:player)), b.id)
      :ok = Games.start_game(owner, b.id)

      {:ok, lv, _html} = live_loaded(conn, ~p"/rooms/#{b.id}/join")

      assert has_element?(lv, "#room-invite-card h2", "Já estão jogando")
      refute has_element?(lv, "#room-invite-card h2", "Partida em andamento")
      assert has_element?(lv, ~s|#seat-notice-return[href="/rooms/#{a.id}"]|)
      refute has_element?(lv, "#seat-notice-switch")
    end

    test "a finished room keeps the notice and the way back", %{conn: conn, a: a} do
      b = insert(:game, status: :finished)

      {:ok, lv, _html} = live_loaded(conn, ~p"/rooms/#{b.id}/join")

      assert has_element?(lv, "#room-invite-card h2", "Partida terminada")
      assert has_element?(lv, ~s|#seat-notice-return[href="/rooms/#{a.id}"]|)
      refute has_element?(lv, "#seat-notice-switch")
    end
  end
end
