defmodule ForkaWeb.RoomInviteLiveTest do
  use ForkaWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Forka.Games
  alias Forka.Games.Core
  alias Forka.Games.GameServer
  alias Forka.Games.Repository
  alias Forka.Scope

  import Forka.TestHelpers, only: [override_game_server_timeouts: 1]

  describe "GET /rooms/:id/join" do
    test "renders room details and sign-in/register links with return_to for unauthenticated guests",
         %{
           conn: conn
         } do
      owner = insert(:player, username: "bia")
      cat = insert(:category, name: "Frutas", language: "pt")

      {:ok, game} =
        Games.create_game(owner.id, %{
          name: "Roda de Sexta",
          max_players: 5,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      {:ok, lv, html} = live(conn, ~p"/rooms/#{game.id}/join")
      text = visible_text(html)

      assert page_title(lv) =~ "Roda de Sexta"
      assert has_element?(lv, "#room-invite-card")
      assert text =~ "Roda de Sexta"
      assert text =~ "1/5 jogadores"
      assert text =~ "Português"
      assert text =~ "Frutas"
      assert text =~ "bia"

      encoded = URI.encode_www_form("/rooms/#{game.id}/join")
      assert has_element?(lv, ~s|#invite-login-link[href="/players/log_in?return_to=#{encoded}"]|)

      assert has_element?(
               lv,
               ~s|#invite-register-link[href="/players/register?return_to=#{encoded}"]|
             )
    end

    test "authenticated new player previews without mutating on GET, then joins via protected action",
         %{
           conn: conn
         } do
      owner = insert(:player)
      joiner = insert(:player, username: "carlos")
      {:ok, game} = Games.create_game(owner.id, %{name: "Sala Aberta", max_players: 4})

      {:ok, lv, _html} =
        conn |> log_in_player(joiner) |> live_loaded(~p"/rooms/#{game.id}/join")

      assert has_element?(lv, "#room-invite-card")
      assert has_element?(lv, "#invite-join-button")

      {:ok, before_lobby} = Games.get_room_lobby(Scope.for_player(owner), game.id)
      refute Enum.any?(before_lobby.players, &(&1.id == joiner.id))

      lv |> element("#invite-join-button") |> render_click()
      assert_redirect(lv, ~p"/rooms/#{game.id}")

      {:ok, after_lobby} = Games.get_room_lobby(Scope.for_player(owner), game.id)
      assert Enum.any?(after_lobby.players, &(&1.id == joiner.id))
    end

    test "returning participant in playing match redirects back to /rooms/:id", %{
      conn: conn
    } do
      owner = insert(:player)
      p2 = insert(:player)
      insert_list(4, :word)
      {:ok, game} = Games.create_game(owner.id, %{name: "Em Jogo", max_players: 2})
      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(p2), game.id)
      :ok = Games.start_game(Forka.Scope.for_player(owner), game.id)

      assert {:error, {:live_redirect, %{to: redirect_to}}} =
               conn |> log_in_player(p2) |> live(~p"/rooms/#{game.id}/join")

      assert redirect_to == "/rooms/#{game.id}"
    end

    test "renders full, in-progress, missing, and archived states with room-list fallback link",
         %{
           conn: conn
         } do
      owner = insert(:player)
      p2 = insert(:player)
      outsider = insert(:player)
      insert_list(4, :word)

      {:ok, full_game} = Games.create_game(owner.id, %{name: "Sala Cheia", max_players: 2})
      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(p2), full_game.id)

      {:ok, lv_full, html_full} =
        conn |> log_in_player(outsider) |> live(~p"/rooms/#{full_game.id}/join")

      assert visible_text(html_full) =~ "Sala cheia"
      assert has_element?(lv_full, ~s|#invite-directory-link[href="/"]|)

      :ok = Games.start_game(Forka.Scope.for_player(owner), full_game.id)

      {:ok, lv_playing, html_playing} =
        conn |> log_in_player(outsider) |> live(~p"/rooms/#{full_game.id}/join")

      assert visible_text(html_playing) =~ "Já estão jogando"
      assert visible_text(html_playing) =~ "Esta partida já começou e não aceita novos jogadores."
      refute visible_text(html_playing) =~ "Partida em andamento"
      assert has_element?(lv_playing, ~s|#invite-directory-link[href="/"]|)

      {:ok, lv_missing, html_missing} = live(conn, ~p"/rooms/#{Ecto.UUID.generate()}/join")
      assert visible_text(html_missing) =~ "Sala não encontrada"
      assert has_element?(lv_missing, ~s|#invite-directory-link[href="/"]|)

      archived = insert(:game, status: :archived)

      assert {:error,
              {:live_redirect, %{to: "/", flash: %{"error" => "Esta sala foi arquivada."}}}} =
               live(conn, ~p"/rooms/#{archived.id}/join")

      assert {:error,
              {:live_redirect, %{to: "/", flash: %{"error" => "Esta sala foi arquivada."}}}} =
               conn |> log_in_player(outsider) |> live(~p"/rooms/#{archived.id}/join")
    end

    test "invite page shows Terminada and Partida terminada", %{conn: conn} do
      finished = insert(:game, status: :finished)
      {:ok, lv_finished, html_finished} = live(conn, ~p"/rooms/#{finished.id}/join")
      assert visible_text(html_finished) =~ "Terminada"
      assert has_element?(lv_finished, "#room-invite-card h2", "Partida terminada")
      assert visible_text(html_finished) =~ "Esta partida já terminou."

      game_over = insert(:game, status: :game_over)
      {:ok, lv_over, html_over} = live(conn, ~p"/rooms/#{game_over.id}/join")
      assert visible_text(html_over) =~ "Terminada"
      assert has_element?(lv_over, "#room-invite-card h2", "Partida terminada")
      assert visible_text(html_over) =~ "Esta partida já terminou."
    end

    test "invite badge shows Na sala and Jogando", %{conn: conn} do
      owner = insert(:player)
      p2 = insert(:player)
      insert_list(4, :word)

      {:ok, game} =
        Games.create_room(Forka.Scope.for_player(owner), %{name: "Sala Convite", max_players: 4})

      {:ok, lv_lobby, _html} = live(conn, ~p"/rooms/#{game.id}/join")
      assert has_element?(lv_lobby, "#room-invite-card span", "Na sala")
      refute has_element?(lv_lobby, "#room-invite-card span", "Aguardando jogadores")

      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(p2), game.id)
      :ok = Games.start_game(Forka.Scope.for_player(owner), game.id)

      {:ok, lv_playing, _html} = live(conn, ~p"/rooms/#{game.id}/join")
      assert has_element?(lv_playing, "#room-invite-card span", "Jogando")
      refute has_element?(lv_playing, "#room-invite-card span", "Em andamento")
    end

    test "guest viewing full or playing room keeps sign-in link with return_to for returning participants",
         %{conn: conn} do
      owner = insert(:player)
      p2 = insert(:player)
      insert_list(4, :word)

      {:ok, game} = Games.create_game(owner.id, %{name: "Sala Cheia", max_players: 2})
      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(p2), game.id)

      encoded = URI.encode_www_form("/rooms/#{game.id}/join")
      {:ok, lv_full, _html} = live(conn, ~p"/rooms/#{game.id}/join")

      assert has_element?(
               lv_full,
               ~s|#invite-login-link[href="/players/log_in?return_to=#{encoded}"]|
             )

      assert has_element?(lv_full, ~s|#invite-directory-link[href="/"]|)

      :ok = Games.start_game(Forka.Scope.for_player(owner), game.id)
      {:ok, lv_playing, _html} = live(conn, ~p"/rooms/#{game.id}/join")

      assert has_element?(
               lv_playing,
               ~s|#invite-login-link[href="/players/log_in?return_to=#{encoded}"]|
             )

      assert has_element?(lv_playing, ~s|#invite-directory-link[href="/"]|)
    end

    test "crafted player_id in invite join_room event joins only the authenticated actor",
         %{conn: conn} do
      owner = insert(:player)
      actor = insert(:player)
      victim = insert(:player)

      {:ok, game} =
        Games.create_room(Forka.Scope.for_player(owner), %{
          name: "Sala Convite Segura",
          max_players: 4
        })

      {:ok, lv, _html} = conn |> log_in_player(actor) |> live(~p"/rooms/#{game.id}/join")

      assert {:error, {:live_redirect, %{to: redirect_to}}} =
               render_hook(lv, "join_room", %{"player_id" => victim.id})

      assert redirect_to == ~p"/rooms/#{game.id}"

      {:ok, lobby} = Games.get_room_lobby(Scope.for_player(owner), game.id)
      player_ids = Enum.map(lobby.players, & &1.id)
      assert actor.id in player_ids
      refute victim.id in player_ids
    end

    test "invite join queued behind final owner leave renders archived state instead of crashing",
         %{conn: conn} do
      owner = insert(:player, username: "bia")
      joiner = insert(:player, username: "carlos")
      owner_scope = Forka.Scope.for_player(owner)

      {:ok, game} = Games.create_room(owner_scope, %{name: "Sala Encerrando", max_players: 4})
      join_conn = conn |> log_in_player(joiner)
      # Join appears once the seat read the connected mount started has landed.
      {:ok, lv, _html} = live_loaded(join_conn, ~p"/rooms/#{game.id}/join")
      assert has_element?(lv, "#invite-join-button")

      game_pid = GameServer.whereis(game.id)
      ref = Process.monitor(game_pid)
      task_supervisor = start_supervised!(Task.Supervisor)
      owner_id = owner.id
      joiner_id = joiner.id

      :ok = :sys.suspend(game_pid)

      {leave_task, join_task} =
        try do
          :erlang.trace(game_pid, true, [:receive])

          leave_task =
            Task.Supervisor.async_nolink(task_supervisor, fn ->
              Games.leave_game(owner_scope, game.id, confirm: :archive)
            end)

          assert_receive {:trace, ^game_pid, :receive, {:"$gen_call", _, msg}}, 1_000
          assert elem(msg, 0) == :leave_game and elem(msg, 1) == owner_id

          join_task =
            Task.Supervisor.async_nolink(task_supervisor, fn ->
              lv |> element("#invite-join-button") |> render_click()
            end)

          assert_receive {:trace, ^game_pid, :receive, {:"$gen_call", _, join_msg}}, 1_000
          assert elem(join_msg, 0) == :join_room and elem(join_msg, 1) == joiner_id

          {leave_task, join_task}
        after
          :erlang.trace(game_pid, false, [:receive])
          :sys.resume(game_pid)
        end

      assert :ok = Task.await(leave_task, 5_000)
      assert_receive {:DOWN, ^ref, :process, ^game_pid, :normal}

      {:ok, _dir_lv, dir_html} =
        join_task
        |> Task.await(5_000)
        |> follow_redirect(join_conn, ~p"/")

      assert dir_html =~ "Esta sala foi arquivada."
    end

    test "invite page heals ownerless room with members remaining and redirects archived when empty",
         %{conn: conn} do
      owner = insert(:player, username: "lia")
      member = insert(:player, username: "bruno")
      {:ok, shared} = Games.create_game(owner.id, %{name: "Convite Orfa", max_players: 4})
      {:ok, :joined} = Games.join_room(Forka.Scope.for_player(member), shared.id)
      Forka.TestHelpers.legacy_delete_player!(owner)

      {:ok, lv, html} = live(conn, ~p"/rooms/#{shared.id}/join")
      assert visible_text(html) =~ "bruno"
      assert has_element?(lv, "#room-invite-owner", "bruno")

      solo_owner = insert(:player, username: "caio")
      {:ok, solo} = Games.create_game(solo_owner.id, %{name: "Convite Solo", max_players: 4})
      Forka.TestHelpers.legacy_delete_player!(solo_owner)

      assert {:error,
              {:live_redirect, %{to: "/", flash: %{"error" => "Esta sala foi arquivada."}}}} =
               live(conn, ~p"/rooms/#{solo.id}/join")
    end

    test "anonymous preview of a cold populated orphan promotes survivor without starting a GameServer",
         %{conn: conn} do
      owner = insert(:player, username: "lia")
      member = insert(:player, username: "bruno")

      {:ok, cold_shared} =
        Repository.insert_game(owner.id, %{name: "Orfa Fria Convite", max_players: 4})

      {:ok, state} = Repository.get_game_state(cold_shared.id)

      {:ok, state} =
        Core.join_game(state, Repository.get_player(member.id))

      {:ok, _} = Repository.save_game_state(state)

      Forka.TestHelpers.legacy_delete_player!(owner)
      assert GameServer.whereis(cold_shared.id) == nil

      {:ok, lv, html} = live(conn, ~p"/rooms/#{cold_shared.id}/join")
      assert visible_text(html) =~ "bruno"
      assert has_element?(lv, "#room-invite-owner", "bruno")

      # No GameServer was started by the preview, so no 30-minute idle archive clock is armed
      assert GameServer.whereis(cold_shared.id) == nil

      {:ok, persisted} = Repository.get_game_state(cold_shared.id)
      assert persisted.status == :lobby
      assert persisted.owner.id == member.id
      assert Map.keys(persisted.game_players) == [0]
      assert persisted.game_players[0].player.id == member.id
    end
  end

  describe "the static render while the player's own room is silent" do
    setup do
      override_game_server_timeouts(call_timeout_ms: 50, ready_timeout_ms: 50)
      :ok
    end

    test "a timed-out seat read hides Join and offers a plain link back to the rooms",
         %{conn: conn} do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")

      {:ok, own} =
        Games.create_room(Scope.for_player(lia), %{name: "Sala da Lia", max_players: 4})

      {:ok, other} =
        Games.create_room(Scope.for_player(bruno), %{name: "Sala do Bruno", max_players: 4})

      pid = GameServer.whereis(own.id)
      :ok = :sys.suspend(pid)

      on_exit(fn ->
        :ok = :sys.resume(pid)
        _ = :sys.get_state(pid)
      end)

      html = conn |> log_in_player(lia) |> get(~p"/rooms/#{other.id}/join") |> html_response(200)
      doc = LazyHTML.from_fragment(html)

      assert LazyHTML.query(doc, "#invite-join-button") |> Enum.empty?()
      assert LazyHTML.query(doc, ~s|#invite-directory-link[href="/"]|) |> Enum.count() == 1
      assert html =~ "A sala demorou demais"
    end
  end

  describe "guest entry" do
    test "open invites show all choices and the selected name form", %{conn: conn} do
      owner = insert(:player)
      {:ok, game} = Games.create_room(Scope.for_player(owner), %{name: "Noite", max_players: 2})
      {:ok, view, _} = live(conn, ~p"/rooms/#{game.id}/join")
      assert has_element?(view, "#invite-guest-link", "Jogar como convidado")
      assert has_element?(view, "#invite-login-link")
      assert has_element?(view, "#invite-register-link")
      refute has_element?(view, "#guest-name")
      {:ok, guest, _} = live(conn, ~p"/rooms/#{game.id}/join?guest=1")
      assert has_element?(guest, "label[for='guest-name']", "Como a turma vai te chamar?")

      assert has_element?(
               guest,
               "form#guest-join-form[method='post'] input[name='_csrf_token']"
             )

      encoded = URI.encode_www_form("/rooms/#{game.id}/join")

      for candidate <- [view, guest] do
        assert has_element?(
                 candidate,
                 ~s|#invite-login-link[href="/players/log_in?return_to=#{encoded}"]|
               )

        assert has_element?(
                 candidate,
                 ~s|#invite-register-link[href="/players/register?return_to=#{encoded}"]|
               )
      end

      assert has_element?(guest, "#guest-account-links", "Quer guardar seu histórico?")
    end

    test "full invitations show the old error and no guest name", %{conn: conn} do
      owner = insert(:player)
      {:ok, game} = Games.create_room(Scope.for_player(owner), %{name: "Noite", max_players: 2})
      assert {:ok, :joined} = Games.join_room(Scope.for_player(insert(:player)), game.id)
      {:ok, view, _} = live(conn, ~p"/rooms/#{game.id}/join?guest=1")
      assert has_element?(view, "h2", "Sala cheia")
      refute has_element?(view, "#guest-name")
      refute has_element?(view, "#invite-guest-link")
    end

    test "playing, ended and gone invitations cannot show the guest form", %{conn: conn} do
      for {status, heading} <- [
            {:playing, "Já estão jogando"},
            {:finished, "Partida terminada"},
            {:game_over, "Partida terminada"}
          ] do
        room = insert(:game, status: status)
        {:ok, view, _} = live(conn, ~p"/rooms/#{room.id}/join?guest=1")
        assert has_element?(view, "#room-invite-card h2", heading)
        refute has_element?(view, "#guest-name")
        refute has_element?(view, "#invite-guest-link")
      end

      missing = Ecto.UUID.generate()
      {:ok, view, _} = live(conn, ~p"/rooms/#{missing}/join?guest=1")
      assert has_element?(view, "#room-invite-card h2", "Sala não encontrada")
      refute has_element?(view, "#guest-name")
      refute has_element?(view, "#invite-guest-link")

      archived = insert(:game, status: :archived)

      assert {:error,
              {:live_redirect, %{to: "/", flash: %{"error" => "Esta sala foi arquivada."}}}} =
               live(conn, ~p"/rooms/#{archived.id}/join?guest=1")
    end
  end
end
