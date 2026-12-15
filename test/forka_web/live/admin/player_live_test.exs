defmodule ForkaWeb.Admin.PlayerLiveTest do
  use ForkaWeb.ConnCase

  import Phoenix.LiveViewTest

  alias Backpex.Testing
  alias Forka.Games
  alias Forka.Games.Core
  alias Forka.Games.GameServer
  alias Forka.Games.Repository
  alias Forka.Players.Player
  alias Forka.Players.PlayerToken
  alias Forka.Repo
  alias Forka.Scope
  alias ForkaWeb.Admin.PlayerDeleteAction, as: DeleteAction
  alias ForkaWeb.Admin.PlayerLive
  alias ForkaWeb.Router

  setup :register_and_log_in_admin

  describe "deleting players via PlayerLive" do
    test "hands off ownership to the next seat and updates live RoomLive and RoomDirectoryLive clients",
         %{conn: admin_conn} do
      owner = insert(:player, username: "lia")
      p2 = insert(:player, username: "bruno")

      {:ok, game} =
        Games.create_room(Scope.for_player(owner), %{name: "Sala Viva", max_players: 4})

      assert {:ok, :joined} = Games.join_room(Scope.for_player(p2), game.id)

      on_exit(fn ->
        if pid = GameServer.whereis(game.id) do
          DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
        end
      end)

      # Mount live player views before the admin deletes the owner
      {:ok, room_lv, _html} = build_conn() |> log_in_player(p2) |> live(~p"/rooms/#{game.id}")
      {:ok, dir_lv, _html} = live(build_conn(), ~p"/")
      _ = render_async(dir_lv)

      assert has_element?(dir_lv, "#rooms-#{game.id}", "lia")
      refute has_element?(room_lv, "#edit-room-settings")

      # Admin deletes owner via Backpex PlayerLive
      {:ok, admin_lv, _html} = live(admin_conn, Testing.path(Router, PlayerLive, :index))

      admin_lv
      |> Testing.click_item_action(:delete, owner)
      |> Testing.confirm_item_action()

      assert %Player{deleted_at: %DateTime{}} = Repo.get(Player, owner.id)
      assert {:ok, %{owner_id: p2_owner}} = Games.get_room_lobby(Scope.for_player(p2), game.id)
      assert p2_owner == p2.id

      # Live room client immediately receives ownership and edit controls
      _ = :sys.get_state(room_lv.pid)
      assert has_element?(room_lv, "#edit-room-settings")
      assert render(room_lv) =~ "Agora você comanda a sala."

      # Live directory immediately updates owner username and player count
      _ = :sys.get_state(dir_lv.pid)
      assert has_element?(dir_lv, "#rooms-#{game.id}", "bruno")
    end

    test "archives sole-owner room, stops its GameServer, and removes it from live RoomDirectoryLive",
         %{conn: admin_conn} do
      owner = insert(:player, username: "lia")
      {:ok, game} = Games.create_room(Scope.for_player(owner), %{name: "Solo", max_players: 4})

      pid = GameServer.whereis(game.id)
      ref = Process.monitor(pid)

      {:ok, dir_lv, _html} = live(build_conn(), ~p"/")
      _ = render_async(dir_lv)
      assert has_element?(dir_lv, "#rooms-#{game.id}")

      {:ok, admin_lv, _html} = live(admin_conn, Testing.path(Router, PlayerLive, :index))

      admin_lv
      |> Testing.click_item_action(:delete, owner)
      |> Testing.confirm_item_action()

      assert %Player{deleted_at: %DateTime{}} = Repo.get(Player, owner.id)
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
      assert {:ok, %{status: :archived, owner: nil}} = Repository.get_game_state(game.id)

      _ = :sys.get_state(dir_lv.pid)
      refute has_element?(dir_lv, "#rooms-#{game.id}")
    end

    test "handles a player across several rooms including cold, playing, non-owner, and archived rooms",
         %{conn: admin_conn} do
      target = insert(:player, username: "lia")
      p2 = insert(:player, username: "bruno")
      p3 = insert(:player, username: "caio")
      insert_list(6, :word)

      # Cold sole-owner lobby room (no running server)
      {:ok, cold_solo} = Repository.insert_game(target.id, %{name: "Fria Solo", max_players: 4})
      assert GameServer.whereis(cold_solo.id) == nil

      # Cold shared lobby room (no running server)
      {:ok, cold_shared} =
        Repository.insert_game(target.id, %{name: "Fria Compartilhada", max_players: 4})

      {:ok, cs} = Repository.get_game_state(cold_shared.id)
      {:ok, cs} = Core.join_game(cs, Repository.get_player(p2.id))
      {:ok, _} = Repository.save_game_state(cs)
      assert GameServer.whereis(cold_shared.id) == nil

      # Running playing match
      {:ok, playing} =
        Games.create_game(target.id, %{name: "Em Jogo", max_players: 4})

      assert {:ok, :joined} = GameServer.join_room(playing.id, p2.id)
      assert {:ok, :joined} = GameServer.join_room(playing.id, p3.id)
      assert :ok = Games.start_game(Scope.for_player(target), playing.id)

      # Archived room
      {:ok, archived_room} =
        Repository.insert_game(target.id, %{name: "Arquivada", max_players: 4})

      {:ok, as} = Repository.get_game_state(archived_room.id)
      {:ok, archived} = Core.archive_game(as)
      {:ok, _} = Repository.save_game_state(archived)

      on_exit(fn ->
        for id <- [cold_shared.id, playing.id] do
          if pid = GameServer.whereis(id) do
            DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
          end
        end
      end)

      {:ok, admin_lv, _html} = live(admin_conn, Testing.path(Router, PlayerLive, :index))

      admin_lv
      |> Testing.click_item_action(:delete, target)
      |> Testing.confirm_item_action()

      assert %Player{deleted_at: %DateTime{}} = Repo.get(Player, target.id)
      assert GameServer.whereis(cold_solo.id) == nil
      assert {:ok, %{status: :archived, owner: nil}} = Repository.get_game_state(cold_solo.id)

      assert {:ok, cold_lobby} = Games.get_room_lobby(Scope.for_player(p2), cold_shared.id)
      assert cold_lobby.owner_id == p2.id

      {:ok, playing_lobby} = Games.get_room_lobby(Scope.for_player(p2), playing.id)
      assert playing_lobby.status == :playing
      assert playing_lobby.owner_id in [p2.id, p3.id]
      refute Enum.any?(playing_lobby.players, &(&1.id == target.id))

      assert GameServer.whereis(archived_room.id) == nil
      target_id = target.id

      assert {:ok, %{status: :archived, owner: %{id: ^target_id, username: "lia"}}} =
               Repository.get_game_state(archived_room.id)
    end

    test "batch deleting several players archives a room when all its players are deleted and hands off when one remains",
         %{conn: admin_conn} do
      p1 = insert(:player, username: "ana")
      p2 = insert(:player, username: "bruno")
      p3 = insert(:player, username: "caio")

      # Room with only p1 and p2 (both will be deleted in one batch -> archived)
      {:ok, both_deleted_room} =
        Games.create_room(Scope.for_player(p1), %{name: "Todos Fora", max_players: 4})

      assert {:ok, :joined} = Games.join_room(Scope.for_player(p2), both_deleted_room.id)
      both_pid = GameServer.whereis(both_deleted_room.id)
      both_ref = Process.monitor(both_pid)

      # Room with p1, p2, and p3 (p1 and p2 deleted in batch -> p3 takes over)
      {:ok, survivor_room} =
        Games.create_game(p1.id, %{name: "Sobra Caio", max_players: 4})

      assert {:ok, :joined} = GameServer.join_room(survivor_room.id, p2.id)
      assert {:ok, :joined} = GameServer.join_room(survivor_room.id, p3.id)

      on_exit(fn ->
        if pid = GameServer.whereis(survivor_room.id) do
          DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
        end
      end)

      {:ok, admin_lv, _html} = live(admin_conn, Testing.path(Router, PlayerLive, :index))

      admin_lv
      |> Testing.select_item(p1)
      |> Testing.select_item(p2)
      |> Testing.click_item_action(:delete)
      |> Testing.confirm_item_action()

      assert %Player{deleted_at: %DateTime{}} = Repo.get(Player, p1.id)
      assert %Player{deleted_at: %DateTime{}} = Repo.get(Player, p2.id)
      assert Repo.get(Player, p3.id)

      assert_receive {:DOWN, ^both_ref, :process, ^both_pid, :normal}

      assert {:ok, %{status: :archived, owner: nil, game_players: %{}}} =
               Repository.get_game_state(both_deleted_room.id)

      {:ok, survivor_lobby} = Games.get_room_lobby(Scope.for_player(p3), survivor_room.id)
      assert survivor_lobby.status == :lobby
      assert survivor_lobby.owner_id == p3.id
      assert Enum.map(survivor_lobby.players, & &1.id) == [p3.id]
    end

    test "refuses deletion with an error message instead of crashing when removing from a room fails",
         %{conn: admin_conn} do
      owner = insert(:player, username: "lia")
      p2 = insert(:player, username: "bruno")

      {:ok, game} =
        Games.create_room(Scope.for_player(owner), %{name: "Conflito", max_players: 4})

      assert {:ok, :joined} = Games.join_room(Scope.for_player(p2), game.id)

      pid = GameServer.whereis(game.id)
      task_supervisor = start_supervised!(Task.Supervisor)

      on_exit(fn ->
        _ = :sys.get_state(Process.whereis(Forka.GamesSupervisor))

        if restarted = GameServer.whereis(game.id) do
          DynamicSupervisor.terminate_child(Forka.GamesSupervisor, restarted)
        end
      end)

      {:ok, admin_lv, _html} = live(admin_conn, Testing.path(Router, PlayerLive, :index))
      Testing.click_item_action(admin_lv, :delete, owner)

      :ok = :sys.suspend(pid)

      confirm_task =
        try do
          :erlang.trace(pid, true, [:receive])

          task =
            Task.Supervisor.async_nolink(task_supervisor, fn ->
              Testing.confirm_item_action(admin_lv)
            end)

          assert_receive {:trace, ^pid, :receive, {:"$gen_call", _, {:remove_player, _}}}, 2_000
          Process.exit(pid, :kill)
          task
        after
          :erlang.trace(:all, false, [:receive])
        end

      Task.await(confirm_task, 5_000)

      {path, flash} = assert_redirect(admin_lv)
      assert flash["error"] =~ "Could not remove player from active rooms"
      assert Repo.get(Player, owner.id)

      {:ok, refreshed_lv, _html} = live(admin_conn, path)
      assert has_element?(refreshed_lv, "#row-item-#{owner.id}")
    end

    test "refuses the whole batch deletion when removing one player fails", %{conn: admin_conn} do
      p1 = insert(:player, username: "ana")
      p2 = insert(:player, username: "bruno")
      p3 = insert(:player, username: "caio")

      {:ok, healthy_room} =
        Games.create_room(Scope.for_player(p1), %{name: "Sala Normal", max_players: 4})

      assert {:ok, :joined} = Games.join_room(Scope.for_player(p3), healthy_room.id)

      {:ok, broken_room} =
        Games.create_room(Scope.for_player(p2), %{name: "Sala Conflito", max_players: 4})

      assert {:ok, :joined} = GameServer.join_room(broken_room.id, p3.id)

      broken_pid = GameServer.whereis(broken_room.id)
      task_supervisor = start_supervised!(Task.Supervisor)

      on_exit(fn ->
        _ = :sys.get_state(Process.whereis(Forka.GamesSupervisor))

        for id <- [healthy_room.id, broken_room.id] do
          if pid = GameServer.whereis(id) do
            DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
          end
        end
      end)

      {:ok, admin_lv, _html} = live(admin_conn, Testing.path(Router, PlayerLive, :index))

      admin_lv
      |> Testing.select_item(p1)
      |> Testing.select_item(p2)
      |> Testing.click_item_action(:delete)

      :ok = :sys.suspend(broken_pid)

      confirm_task =
        try do
          :erlang.trace(broken_pid, true, [:receive])

          task =
            Task.Supervisor.async_nolink(task_supervisor, fn ->
              Testing.confirm_item_action(admin_lv)
            end)

          assert_receive {:trace, ^broken_pid, :receive, {:"$gen_call", _, {:remove_player, _}}},
                         2_000

          Process.exit(broken_pid, :kill)
          task
        after
          :erlang.trace(:all, false, [:receive])
        end

      Task.await(confirm_task, 5_000)

      {_path, flash} = assert_redirect(admin_lv)
      assert flash["error"] =~ "Could not remove player from active rooms"
      assert Repo.get(Player, p1.id)
      assert Repo.get(Player, p2.id)
    end

    test "on_item_deleting/2 refuses unauthorized calls without an authenticated admin" do
      owner = insert(:player, username: "lia")
      p2 = insert(:player, username: "bruno")

      {:ok, game} =
        Games.create_room(Scope.for_player(owner), %{name: "Protegida", max_players: 4})

      assert {:ok, :joined} = Games.join_room(Scope.for_player(p2), game.id)

      on_exit(fn ->
        if pid = GameServer.whereis(game.id) do
          DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
        end
      end)

      assert {:error, message} = PlayerLive.on_item_deleting(%{assigns: %{}}, owner)
      assert is_binary(message)

      assert {:ok, %{owner_id: kept_owner}} =
               Games.get_room_lobby(Scope.for_player(owner), game.id)

      assert kept_owner == owner.id
    end

    test "waits past 5s when a room is busy instead of cancelling and leaving a queued removal behind",
         %{conn: admin_conn} do
      owner = insert(:player, username: "f14_lia")
      p2 = insert(:player, username: "f14_bruno")
      owner_id = owner.id

      {:ok, game} =
        Games.create_room(Scope.for_player(owner), %{name: "Sala Ocupada", max_players: 4})

      assert {:ok, :joined} = Games.join_room(Scope.for_player(p2), game.id)
      pid = GameServer.whereis(game.id)
      task_supervisor = start_supervised!(Task.Supervisor)

      on_exit(fn ->
        if running = GameServer.whereis(game.id) do
          DynamicSupervisor.terminate_child(Forka.GamesSupervisor, running)
        end
      end)

      {:ok, admin_lv, _html} = live(admin_conn, Testing.path(Router, PlayerLive, :index))
      Testing.click_item_action(admin_lv, :delete, owner)

      :ok = :sys.suspend(pid)

      confirm_task =
        try do
          :erlang.trace(pid, true, [:receive])

          task =
            Task.Supervisor.async_nolink(task_supervisor, fn ->
              Testing.confirm_item_action(admin_lv)
            end)

          assert_receive {:trace, ^pid, :receive, {:"$gen_call", _, {:remove_player, ^owner_id}}},
                         2_000

          # Hold past the default 5_000ms GenServer.call timeout
          Process.send_after(self(), :resume_busy_room, 5_200)
          assert_receive :resume_busy_room, 6_000

          # No premature timeout cancellation; both account and room remain unchanged while blocked
          assert Task.yield(task, 0) == nil
          assert Repo.get(Player, owner.id) != nil
          assert {:ok, %{owner: %{id: ^owner_id}}} = Repository.get_game_state(game.id)

          :ok = :sys.resume(pid)
          task
        after
          :erlang.trace(:all, false, [:receive])

          try do
            :sys.resume(pid)
          catch
            :exit, _ -> :ok
          end
        end

      Task.await(confirm_task, 5_000)

      assert %Player{deleted_at: %DateTime{}} = Repo.get(Player, owner.id)
      assert {:ok, %{owner_id: p2_owner}} = Games.get_room_lobby(Scope.for_player(p2), game.id)
      assert p2_owner == p2.id
      assert {:ok, %{owner: %{id: p2_id}}} = Repository.get_game_state(game.id)
      assert p2_id == p2.id
    end

    test "distinguishes uncertain removal outcome from an explicit refusal in on_item_deleting/2",
         %{admin: admin} do
      owner = insert(:player, username: "f14_unc_lia")
      p2 = insert(:player, username: "f14_unc_bruno")
      owner_id = owner.id

      {:ok, game} =
        Games.create_room(Scope.for_player(owner), %{name: "Sala Incerta", max_players: 4})

      assert {:ok, :joined} = Games.join_room(Scope.for_player(p2), game.id)
      pid = GameServer.whereis(game.id)
      task_supervisor = start_supervised!(Task.Supervisor)

      on_exit(fn ->
        _ = :sys.get_state(Process.whereis(Forka.GamesSupervisor))

        if restarted = GameServer.whereis(game.id) do
          DynamicSupervisor.terminate_child(Forka.GamesSupervisor, restarted)
        end
      end)

      :ok = :sys.suspend(pid)

      hook_task =
        try do
          :erlang.trace(pid, true, [:receive])

          task =
            Task.Supervisor.async_nolink(task_supervisor, fn ->
              PlayerLive.on_item_deleting(%{assigns: %{current_admin: admin}}, owner)
            end)

          assert_receive {:trace, ^pid, :receive, {:"$gen_call", _, {:remove_player, ^owner_id}}},
                         2_000

          Process.exit(pid, :noconnection)
          task
        after
          :erlang.trace(:all, false, [:receive])
        end

      assert {:error, message} = Task.await(hook_task, 5_000)
      assert message =~ "could not be confirmed"
      assert message =~ "Some rooms may already have changed."
      assert Repo.get(Player, owner.id) != nil
      assert {:ok, %{owner: %{id: ^owner_id}}} = Repository.get_game_state(game.id)
    end

    test "discloses partial room changes when a player's first room commits before a later room fails",
         %{conn: admin_conn} do
      owner = insert(:player, username: "f15_lia")
      p2 = insert(:player, username: "f15_bruno")
      owner_id = owner.id

      {:ok, room_a} =
        Games.create_room(Scope.for_player(owner), %{name: "Sala A F15", max_players: 4})

      assert {:ok, :joined} = Games.join_room(Scope.for_player(p2), room_a.id)

      {:ok, room_b} =
        Games.create_game(owner.id, %{name: "Sala B F15", max_players: 4})

      assert {:ok, :joined} = GameServer.join_room(room_b.id, p2.id)

      pid_a = GameServer.whereis(room_a.id)
      pid_b = GameServer.whereis(room_b.id)
      room_by_pid = %{pid_a => room_a.id, pid_b => room_b.id}
      task_supervisor = start_supervised!(Task.Supervisor)

      on_exit(fn ->
        _ = :sys.get_state(Process.whereis(Forka.GamesSupervisor))

        for id <- [room_a.id, room_b.id] do
          if pid = GameServer.whereis(id) do
            DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
          end
        end
      end)

      {:ok, admin_lv, _html} = live(admin_conn, Testing.path(Router, PlayerLive, :index))
      Testing.click_item_action(admin_lv, :delete, owner)

      :ok = :sys.suspend(pid_a)
      :ok = :sys.suspend(pid_b)

      {confirm_task, first_room_id, second_room_id} =
        try do
          :erlang.trace(pid_a, true, [:receive])
          :erlang.trace(pid_b, true, [:receive])

          task =
            Task.Supervisor.async_nolink(task_supervisor, fn ->
              Testing.confirm_item_action(admin_lv)
            end)

          # Observe whichever room is processed first without assuming query or UUID order
          first_pid =
            receive do
              {:trace, received_pid, :receive, {:"$gen_call", _, {:remove_player, ^owner_id}}}
              when received_pid in [pid_a, pid_b] ->
                received_pid
            after
              2_000 -> flunk("neither room received :remove_player")
            end

          second_pid = if first_pid == pid_a, do: pid_b, else: pid_a
          first_room_id = Map.fetch!(room_by_pid, first_pid)
          second_room_id = Map.fetch!(room_by_pid, second_pid)

          # Let the first room commit its handoff, then fail the second room before processing
          :ok = :sys.resume(first_pid)

          assert_receive {:trace, ^second_pid, :receive,
                          {:"$gen_call", _, {:remove_player, ^owner_id}}},
                         2_000

          Process.exit(second_pid, :kill)
          {task, first_room_id, second_room_id}
        after
          :erlang.trace(:all, false, [:receive])

          for p <- [pid_a, pid_b] do
            try do
              :sys.resume(p)
            catch
              :exit, _ -> :ok
            end
          end
        end

      Task.await(confirm_task, 5_000)

      {_path, flash} = assert_redirect(admin_lv)
      assert flash["error"] =~ "Account deletion stopped."
      assert flash["error"] =~ "Some rooms may already have changed."
      assert Repo.get(Player, owner.id) != nil

      # First room committed the handoff and removed owner's seat
      {:ok, first_persisted} = Repository.get_game_state(first_room_id)
      assert first_persisted.owner.id == p2.id
      assert Map.keys(first_persisted.game_players) == [0]
      assert first_persisted.game_players[0].player.id == p2.id

      # Second room remains unchanged
      {:ok, second_persisted} = Repository.get_game_state(second_room_id)
      assert second_persisted.owner.id == owner.id

      assert second_persisted.game_players
             |> Map.values()
             |> Enum.map(& &1.player.id)
             |> Enum.sort() == Enum.sort([owner.id, p2.id])
    end

    test "batch delete handler discloses partial room changes when an earlier player commits before a later player fails",
         %{admin: admin} do
      p1 = insert(:player, username: "f15_batch_ana")
      p2 = insert(:player, username: "f15_batch_bruno")
      p3 = insert(:player, username: "f15_batch_caio")
      p2_id = p2.id

      {:ok, p1_room} =
        Games.create_room(Scope.for_player(p1), %{name: "Sala Ana F15", max_players: 4})

      assert {:ok, :joined} = Games.join_room(Scope.for_player(p3), p1_room.id)

      {:ok, p2_room} =
        Games.create_room(Scope.for_player(p2), %{name: "Sala Bruno F15", max_players: 4})

      assert {:ok, :joined} = GameServer.join_room(p2_room.id, p3.id)

      p2_pid = GameServer.whereis(p2_room.id)
      task_supervisor = start_supervised!(Task.Supervisor)

      on_exit(fn ->
        _ = :sys.get_state(Process.whereis(Forka.GamesSupervisor))

        for id <- [p1_room.id, p2_room.id] do
          if pid = GameServer.whereis(id) do
            DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
          end
        end
      end)

      socket = %Phoenix.LiveView.Socket{
        assigns: %{
          __changed__: %{},
          flash: %{},
          live_resource: PlayerLive,
          live_action: :index,
          current_admin: admin,
          current_scope: Scope.for_admin(admin)
        }
      }

      :ok = :sys.suspend(p2_pid)

      handle_task =
        try do
          :erlang.trace(p2_pid, true, [:receive])

          task =
            Task.Supervisor.async_nolink(task_supervisor, fn ->
              DeleteAction.handle(socket, [p1, p2], %{})
            end)

          assert_receive {:trace, ^p2_pid, :receive, {:"$gen_call", _, {:remove_player, ^p2_id}}},
                         2_000

          Process.exit(p2_pid, :kill)
          task
        after
          :erlang.trace(:all, false, [:receive])
        end

      assert {:ok, updated_socket} = Task.await(handle_task, 5_000)
      assert updated_socket.assigns.flash["error"] =~ "Account deletion stopped."
      assert updated_socket.assigns.flash["error"] =~ "Some rooms may already have changed."

      # Neither selected account was deleted
      assert Repo.get(Player, p1.id) != nil
      assert Repo.get(Player, p2.id) != nil

      # Earlier player's room committed its handoff before p2 failed
      {:ok, p1_persisted} = Repository.get_game_state(p1_room.id)
      assert p1_persisted.owner.id == p3.id
      assert Map.keys(p1_persisted.game_players) == [0]
      assert p1_persisted.game_players[0].player.id == p3.id

      # Failing player's room remained unchanged
      {:ok, p2_persisted} = Repository.get_game_state(p2_room.id)
      assert p2_persisted.owner.id == p2.id

      assert p2_persisted.game_players
             |> Map.values()
             |> Enum.map(& &1.player.id)
             |> Enum.sort() == Enum.sort([p2.id, p3.id])
    end

    test "AC-P6: deleting a player disconnects their stable socket topic even after token revocation",
         %{conn: admin_conn} do
      player = insert(:player, username: "zumbi")
      topic = ForkaWeb.PlayerAuth.player_socket_id(player)

      revoked_conn =
        ForkaWeb.PlayerAuth.log_in_player(init_test_session(build_conn(), %{}), player)

      active_conn =
        ForkaWeb.PlayerAuth.log_in_player(init_test_session(build_conn(), %{}), player)

      assert get_session(revoked_conn, :live_socket_id) == topic
      assert get_session(active_conn, :live_socket_id) == topic

      :ok = Forka.Players.delete_player_session_token(get_session(revoked_conn, :player_token))
      ForkaWeb.Endpoint.subscribe(topic)

      {:ok, admin_lv, _html} = live(admin_conn, Testing.path(Router, PlayerLive, :index))

      admin_lv
      |> Testing.click_item_action(:delete, player)
      |> Testing.confirm_item_action()

      assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, event: "disconnect"}
      assert Repo.all(PlayerToken.by_player_and_contexts_query(player, :all)) == []
    end

    test "AC-P7: the players list leaves out deleted players", %{conn: admin_conn, admin: admin} do
      alive = insert(:player, username: "viva")
      gone = insert(:player, username: "zumbi")
      {:ok, _deleted} = Forka.Players.delete_player(Scope.for_admin(admin), gone)

      {:ok, admin_lv, _html} = live(admin_conn, Testing.path(Router, PlayerLive, :index))

      assert has_element?(admin_lv, "#row-item-#{alive.id}")
      refute has_element?(admin_lv, "#row-item-#{gone.id}")
      refute PlayerLive.can?(%{}, :delete, Repo.get!(Player, gone.id))
      assert PlayerLive.can?(%{}, :delete, alive)
    end

    test "delete action refuses calls without an admin scope and leaves player and rooms untouched",
         %{admin: admin} do
      player = insert(:player, username: "sem_admin")

      {:ok, game} =
        Games.create_room(Scope.for_player(player), %{name: "Sala Intacta", max_players: 4})

      on_exit(fn ->
        if pid = GameServer.whereis(game.id) do
          DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
        end
      end)

      for assigns <- [
            %{current_scope: Scope.for_player(player)},
            %{current_admin: admin, current_scope: Scope.for_player(player)}
          ] do
        socket = %Phoenix.LiveView.Socket{
          assigns:
            Map.merge(
              %{__changed__: %{}, flash: %{}, live_resource: PlayerLive, live_action: :index},
              assigns
            )
        }

        assert {:ok, updated_socket} = DeleteAction.handle(socket, [player], %{})
        assert updated_socket.assigns.flash["error"] =~ "not authorized"
      end

      assert is_nil(Repo.get!(Player, player.id).deleted_at)

      assert {:ok, %{owner_id: owner_id}} =
               Games.get_room_lobby(Scope.for_player(player), game.id)

      assert owner_id == player.id
    end

    test "deletes a player when another account holds a legacy tombstone email",
         %{conn: admin_conn} do
      owner = insert(:player, email: "lia@example.com", username: "lia")
      p2 = insert(:player, username: "bruno")
      legacy = insert(:player, email: "deleted-#{owner.id}@deleted.invalid")

      {:ok, game} =
        Games.create_room(Scope.for_player(owner), %{name: "Sala Viva", max_players: 4})

      assert {:ok, :joined} = Games.join_room(Scope.for_player(p2), game.id)

      on_exit(fn ->
        if pid = GameServer.whereis(game.id) do
          DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
        end
      end)

      {:ok, admin_lv, _html} = live(admin_conn, Testing.path(Router, PlayerLive, :index))

      admin_lv
      |> Testing.click_item_action(:delete, owner)
      |> Testing.confirm_item_action()

      {path, flash} = assert_redirect(admin_lv)
      assert flash["info"] =~ "has been deleted successfully."

      persisted = Repo.get!(Player, owner.id)
      assert %DateTime{} = persisted.deleted_at
      assert is_nil(persisted.email)
      assert Repo.get!(Player, legacy.id).email == "deleted-#{owner.id}@deleted.invalid"

      {:ok, lobby} = Games.get_room_lobby(Scope.for_player(p2), game.id)
      assert lobby.owner_id == p2.id

      {:ok, refreshed_lv, _html} = live(admin_conn, path)
      refute has_element?(refreshed_lv, "#row-item-#{owner.id}")
    end
  end
end
