defmodule Forka.Games.GameServerTest do
  use Forka.DataCase

  alias Forka.Games.Core
  alias Forka.Games.GameServer
  alias Forka.Games.Repository
  alias Forka.Games.Schemas.Game
  alias Forka.Games.Schemas.WordOptions

  import Forka.TestHelpers

  @moduletag :capture_log

  setup do
    insert_list(10, :word)
    owner = insert(:player)

    # Create a new game using Game module
    game = insert(:game, owner: owner) |> Repo.preload([:owner, :events])
    game_state = Game.to_game_state(game)

    # Start the game server and wait for handle_continue/2 to finish loading
    {:ok, pid} = GameServer.start_link(game.id)
    {:ok, ^pid} = GameServer.await_ready(pid, game.id)

    # Subscribe to receive game updates
    GameServer.subscribe(game.id)

    on_exit(fn ->
      # Try to archive the game to properly shut down the process
      try do
        GameServer.archive_game(game_state.id, game_state.owner.id)
      catch
        :exit, _ -> :ok
      end
    end)

    %{game_state: game_state, pid: pid}
  end

  describe "start_link/1" do
    test "starts a new game server", %{pid: pid} do
      assert Process.alive?(pid)
    end

    test "stops normally when the game is archived" do
      # Create an archived game
      owner = insert(:player)
      archived_game_state = insert(:game, owner: owner, status: :archived) |> Repo.preload(:owner)

      # Child registers promptly and stops normally during handle_continue/2
      assert {:ok, pid} = GameServer.start_link(archived_game_state.id)
      ref = Process.monitor(pid)
      assert {:error, :game_archived} = GameServer.await_ready(pid, archived_game_state.id)
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}

      # Verify the process doesn't exist
      refute GameServer.exists?(archived_game_state.id)
      assert GameServer.whereis(archived_game_state.id) == nil
    end

    test "stops normally when attempting to start a server for a non-existent game" do
      non_existent_id = UUID.uuid4()

      # Child registers promptly and stops normally during handle_continue/2
      assert {:ok, pid} = GameServer.start_link(non_existent_id)
      ref = Process.monitor(pid)
      assert {:error, :not_found} = GameServer.await_ready(pid, non_existent_id)
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}

      # Verify the process doesn't exist
      refute GameServer.exists?(non_existent_id)
      assert GameServer.whereis(non_existent_id) == nil
    end

    test "registers in Forka.Games.Registry with :ready value and clears on stop", %{
      game_state: game_state,
      pid: pid
    } do
      assert Registry.lookup(Forka.Games.Registry, game_state.id) == [{pid, :ready}]
      assert GenServer.whereis({:via, Registry, {Forka.Games.Registry, game_state.id}}) == pid
      assert GameServer.whereis(game_state.id) == pid

      ref = Process.monitor(pid)
      :ok = GenServer.stop(pid, :normal)
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}

      for {_, partition_pid, :worker, _} <- Supervisor.which_children(Forka.Games.Registry) do
        _ = :sys.get_state(partition_pid)
      end

      assert Registry.lookup(Forka.Games.Registry, game_state.id) == []
      assert GameServer.whereis(game_state.id) == nil
    end

    test "starting a duplicate GameServer returns {:error, {:already_started, pid}}", %{
      game_state: game_state,
      pid: pid
    } do
      assert {:error, {:already_started, ^pid}} = GameServer.start_link(game_state.id)
      assert Registry.lookup(Forka.Games.Registry, game_state.id) == [{pid, :ready}]
    end

    test "await_ready/2 returns {:error, :timeout} after a bounded wait when server does not reply" do
      override_game_server_timeouts(ready_timeout_ms: 50)
      task_supervisor = start_supervised!(Task.Supervisor)

      blocker =
        spawn_link(fn ->
          receive do
            :stop -> :ok
          end
        end)

      on_exit(fn -> send(blocker, :stop) end)

      task =
        Task.Supervisor.async_nolink(task_supervisor, fn ->
          GameServer.await_ready(blocker, UUID.uuid4())
        end)

      assert {:ok, {:error, :timeout}} = Task.yield(task, 500) || Task.shutdown(task)
    end
  end

  describe "exists?/1" do
    test "returns true when the server exists", %{game_state: game_state} do
      assert GameServer.exists?(game_state.id)
    end

    test "returns false when the server doesn't exist" do
      refute GameServer.exists?(UUID.uuid4())
    end
  end

  describe "whereis/1" do
    test "returns the PID when the server exists", %{game_state: game_state, pid: pid} do
      assert GameServer.whereis(game_state.id) == pid
    end

    test "returns :undefined when the server doesn't exist" do
      assert GameServer.whereis(UUID.uuid4()) == nil
    end
  end

  describe "get_game/1" do
    test "returns the current game summary", %{game_state: game_state} do
      assert GameServer.get_game(game_state.id) == Core.to_game_summary(game_state)
    end

    test "returns all the current game summary with all events", %{game_state: game_state} do
      assert GameServer.get_game(game_state.id, load_all_events: true) ==
               Core.to_game_summary(game_state, load_all_events: true)
    end
  end

  describe "join_room/2" do
    test "adds a player to the game and sends update via PubSub", %{game_state: game_state} do
      player = insert(:player)

      assert {:ok, :joined} = GameServer.join_room(game_state.id, player.id)

      # Verify we received the update message
      assert_receive {:game_updated, game_summary}
      assert game_summary.players[0].player.id == player.id
    end

    test "persists the game state after joining", %{game_state: game_state} do
      player = insert(:player)

      assert {:ok, :joined} = GameServer.join_room(game_state.id, player.id)

      # Verify the game state was persisted
      {:ok, persisted_game_state} = Repository.get_game_state(game_state.id)
      persisted_summary = Core.to_game_summary(persisted_game_state)

      assert Enum.any?(persisted_summary.players, fn {_, player_state} ->
               player_state.player.id == player.id
             end)
    end

    test "returns error when the game is full", %{game_state: game_state} do
      # Fill the game with players up to the limit
      for _ <- 1..game_state.max_players do
        player = insert(:player)
        GameServer.join_room(game_state.id, player.id)
      end

      flush_messages()

      # Try to add one more player
      extra_player = insert(:player)
      assert {:error, :maximum_players} = GameServer.join_room(game_state.id, extra_player.id)

      # Don't receive messages in case of errors
      refute_receive {:game_updated, _game_summary}
    end
  end

  describe "leave_game/2" do
    test "removes a player from the game and sends update via PubSub", %{game_state: game_state} do
      player = insert(:player)
      GameServer.join_room(game_state.id, player.id)

      # Clear message inbox
      flush_messages()

      assert :ok = GameServer.leave_game(game_state.id, player.id)

      assert_receive {:game_updated, game_summary}
      refute Map.has_key?(game_summary.players, 0)
    end

    test "persists the game state after leaving", %{game_state: game_state} do
      player = insert(:player)
      GameServer.join_room(game_state.id, player.id)

      assert :ok = GameServer.leave_game(game_state.id, player.id)

      # Verify the game state was persisted
      {:ok, persisted_game_state} = Repository.get_game_state(game_state.id)
      persisted_summary = Core.to_game_summary(persisted_game_state)

      refute Enum.any?(persisted_summary.players, fn {_, player_state} ->
               player_state.player.id == player.id
             end)
    end

    test "owner leaving persists automatic handoff to lowest seat and broadcasts updated owner",
         %{game_state: game_state} do
      owner = game_state.owner
      p2 = insert(:player, username: "bruno")
      p3 = insert(:player, username: "caio")

      assert {:ok, :joined} = GameServer.join_room(game_state.id, owner.id)
      assert {:ok, :joined} = GameServer.join_room(game_state.id, p2.id)
      assert {:ok, :joined} = GameServer.join_room(game_state.id, p3.id)
      :ok = GameServer.subscribe_lobby(game_state.id)
      flush_messages()

      assert :ok = GameServer.leave_game(game_state.id, owner.id)

      assert_receive {:game_updated, game_summary}
      assert game_summary.game_status == :lobby
      assert game_summary.owner.id == p2.id
      assert Map.keys(game_summary.players) |> Enum.sort() == [0, 1]
      assert game_summary.players[0].player.id == p2.id
      assert game_summary.players[1].player.id == p3.id

      assert_receive {:room_lobby_updated, lobby_payload}
      assert lobby_payload.owner_id == p2.id
      assert lobby_payload.owner_username == "bruno"
      assert lobby_payload.player_count == 2

      {:ok, persisted} = Repository.get_game_state(game_state.id)
      assert persisted.status == :lobby
      assert persisted.owner.id == p2.id
    end

    test "last player leaving persists archival, broadcasts updates, and stops the server",
         %{game_state: game_state, pid: pid} do
      owner = game_state.owner
      assert {:ok, :joined} = GameServer.join_room(game_state.id, owner.id)
      :ok = GameServer.subscribe_lobby(game_state.id)
      flush_messages()

      ref = Process.monitor(pid)
      assert :ok = GameServer.leave_game(game_state.id, owner.id)

      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
      assert_receive {:game_updated, %{game_status: :archived, players: players}}
      assert players == %{}
      assert_receive {:room_lobby_updated, %{status: :archived, player_count: 0}}

      {:ok, persisted} = Repository.get_game_state(game_state.id)
      assert persisted.status == :archived
      assert persisted.game_players == %{}
    end

    test "leave_game/3 checks confirmed consequence and returns confirmation_required payload on mismatch without mutating or stopping server",
         %{game_state: game_state, pid: pid} do
      owner = game_state.owner
      guest = insert(:player, username: "bruno")

      assert {:ok, :joined} = GameServer.join_room(game_state.id, owner.id)
      assert {:ok, :joined} = GameServer.join_room(game_state.id, guest.id)
      :ok = GameServer.subscribe_lobby(game_state.id)
      flush_messages()

      assert {:error, {:confirmation_required, payload}} =
               GameServer.leave_game(game_state.id, owner.id, confirm: false)

      assert payload.owner_id == owner.id
      assert payload.player_count == 2
      assert payload.status == :lobby

      assert {:error, {:confirmation_required, ^payload}} =
               GameServer.leave_game(game_state.id, owner.id, confirm: :archive)

      refute_receive {:game_updated, _}
      refute_receive {:room_lobby_updated, _}
      assert Process.alive?(pid)

      assert :ok = GameServer.leave_game(game_state.id, guest.id, confirm: false)
      flush_messages()

      assert {:error, {:confirmation_required, solo_payload}} =
               GameServer.leave_game(game_state.id, owner.id, confirm: {:handoff, guest.id})

      assert solo_payload.player_count == 1
      assert Process.alive?(pid)
    end
  end

  describe "update_settings/3" do
    test "updates game settings and sends update via PubSub", %{game_state: game_state} do
      category_ids = [
        insert(:category, language: "pt").id,
        insert(:category, language: "pt").id
      ]

      settings = %{word_options: %{language: "pt", category_ids: category_ids}}

      assert :ok = GameServer.update_settings(game_state.id, game_state.owner.id, settings)

      assert_receive {:game_updated, game_summary}

      assert %WordOptions{
               language: "pt",
               category_ids: ^category_ids
             } = game_summary.word_options
    end

    test "persists the game state after updating settings", %{game_state: game_state} do
      category_ids = [
        insert(:category, language: "pt").id,
        insert(:category, language: "pt").id
      ]

      settings = %{word_options: %{language: "pt", category_ids: category_ids}}

      assert :ok = GameServer.update_settings(game_state.id, game_state.owner.id, settings)

      # Verify the gate state was persisted
      {:ok, persisted_game_state} = Repository.get_game_state(game_state.id)
      persisted_summary = Core.to_game_summary(persisted_game_state)
      assert persisted_summary.word_options.language == "pt"
      assert persisted_summary.word_options.category_ids == category_ids
    end

    test "returns error when game is not in lobby state", %{game_state: game_state} do
      # Add players and start the game
      player1 = insert(:player)
      GameServer.join_room(game_state.id, player1.id)
      player2 = insert(:player)
      GameServer.join_room(game_state.id, player2.id)
      GameServer.start_game(game_state.id, game_state.owner.id)

      flush_messages()

      # Try to update settings after game started
      settings = %{word_options: %{language: "pt"}}

      assert {:error, :game_not_in_lobby} =
               GameServer.update_settings(game_state.id, game_state.owner.id, settings)

      # Don't receive messages in case of errors
      refute_receive {:game_updated, _game_summary}
    end
  end

  describe "start_game/2" do
    test "starts the game and sends update via PubSub", %{game_state: game_state} do
      # Add players to have at least 2 players
      player1 = insert(:player)
      GameServer.join_room(game_state.id, player1.id)
      player2 = insert(:player)
      GameServer.join_room(game_state.id, player2.id)

      flush_messages()

      assert :ok = GameServer.start_game(game_state.id, game_state.owner.id)

      assert_receive {:game_updated, game_summary}
      assert game_summary.game_status == :playing
    end

    test "persists the game state after starting", %{game_state: game_state} do
      # Add players to have at least 2 players
      player1 = insert(:player)
      GameServer.join_room(game_state.id, player1.id)
      player2 = insert(:player)
      GameServer.join_room(game_state.id, player2.id)

      assert :ok = GameServer.start_game(game_state.id, game_state.owner.id)

      # Verify the game state was persisted
      {:ok, persisted_game_state} = Repository.get_game_state(game_state.id)
      persisted_summary = Core.to_game_summary(persisted_game_state)
      assert persisted_summary.game_status == :playing
    end

    test "filters words by language when starting a game", %{game_state: game_state} do
      # Add players to have at least 2 players
      player1 = insert(:player)
      GameServer.join_room(game_state.id, player1.id)
      player2 = insert(:player)
      GameServer.join_room(game_state.id, player2.id)

      # Insert Portuguese words
      pt_category = insert(:category, language: "pt", name: "animals")

      for text <- ~w(gato pato rato sapo) do
        insert(:word, text: text, category: pt_category)
      end

      # Set language option to Portuguese
      GameServer.update_settings(game_state.id, game_state.owner.id, %{
        word_options: %{language: "pt"}
      })

      flush_messages()

      # Start the game
      assert :ok = GameServer.start_game(game_state.id, game_state.owner.id)

      assert_receive {:game_updated, game_summary}
      assert game_summary.game_status == :playing

      {:ok, persisted} = Repository.get_game_state(game_state.id)
      assert map_size(persisted.game_words) == 4
      assert Enum.all?(Map.values(persisted.game_words), &(&1.word.language == "pt"))

      for idx <- 0..3 do
        current_player_id = GameServer.get_game(game_state.id).current_player_id
        letters = persisted.game_words[idx].word.text |> String.graphemes() |> Enum.uniq()

        Enum.each(letters, fn letter ->
          assert :ok = GameServer.guess(game_state.id, current_player_id, letter)
          assert_receive {:game_updated, _updated_summary}
        end)
      end

      # Get the final game state
      final_summary = GameServer.get_game(game_state.id)
      assert final_summary.game_status == :finished
    end

    test "filters words by categories when starting a game", %{game_state: game_state} do
      # Add players to have at least 2 players
      player1 = insert(:player)
      GameServer.join_room(game_state.id, player1.id)
      player2 = insert(:player)
      GameServer.join_room(game_state.id, player2.id)

      # Insert words across two categories
      category_1 = insert(:category)
      category_2 = insert(:category)

      for text <- ~w(gato pato) do
        insert(:word, text: text, category: category_1)
      end

      for text <- ~w(rato sapo) do
        insert(:word, text: text, category: category_2)
      end

      # Set category filter
      GameServer.update_settings(game_state.id, game_state.owner.id, %{
        word_options: %{category_ids: [category_1.id, category_2.id]}
      })

      flush_messages()

      # Start the game
      assert :ok = GameServer.start_game(game_state.id, game_state.owner.id)

      assert_receive {:game_updated, game_summary}
      assert game_summary.game_status == :playing

      {:ok, persisted} = Repository.get_game_state(game_state.id)
      assert map_size(persisted.game_words) == 4

      assert Enum.all?(
               Map.values(persisted.game_words),
               &(&1.word.category in [category_1.name, category_2.name])
             )

      for idx <- 0..3 do
        current_player_id = GameServer.get_game(game_state.id).current_player_id
        letters = persisted.game_words[idx].word.text |> String.graphemes() |> Enum.uniq()

        Enum.each(letters, fn letter ->
          assert :ok = GameServer.guess(game_state.id, current_player_id, letter)
          assert_receive {:game_updated, _updated_summary}
        end)
      end

      # Get the final game state
      final_summary = GameServer.get_game(game_state.id)
      assert final_summary.game_status == :finished
    end

    test "returns error when trying to start a game with insufficient players", %{
      game_state: game_state
    } do
      player = insert(:player)
      GameServer.join_room(game_state.id, player.id)

      flush_messages()

      # Try to start the game with insufficient players
      assert {:error, :game_not_ready} =
               GameServer.start_game(game_state.id, game_state.owner.id)

      # Verify game is still in lobby state
      game_summary = GameServer.get_game(game_state.id)
      assert game_summary.game_status == :lobby

      # Don't receive messages in case of errors
      refute_receive {:game_updated, _game_summary}
    end

    test "keeps room in lobby with insufficient_words error and no broadcast when pool is too small",
         %{game_state: game_state} do
      player1 = insert(:player)
      player2 = insert(:player)
      {:ok, :joined} = GameServer.join_room(game_state.id, player1.id)
      {:ok, :joined} = GameServer.join_room(game_state.id, player2.id)

      pt_cat = insert(:category, name: "Pequena", language: "pt")
      insert(:word, text: "café", category: pt_cat)
      insert(:word, text: "cafe", category: pt_cat)
      insert(:word, text: "gato", category: pt_cat)
      insert(:word, text: "pato", category: pt_cat)
      insert(:word, text: "straße", category: pt_cat)
      Repo.insert!(%Forka.Words.Word{text: "   ", category_id: pt_cat.id})

      :ok =
        GameServer.update_settings(game_state.id, game_state.owner.id, %{
          word_options: %{language: "pt", category_ids: [pt_cat.id]}
        })

      flush_messages()
      before_state = Repository.get_game_state(game_state.id)

      assert {:error, {:insufficient_words, %{available: 3, required: 4}}} =
               GameServer.start_game(game_state.id, game_state.owner.id)

      summary = GameServer.get_game(game_state.id)
      assert summary.game_status == :lobby
      assert Repository.get_game_state(game_state.id) == before_state
      refute_receive {:game_updated, _}
    end

    test "validates 2-player and 6-player limits and re-validates as roster changes" do
      owner = insert(:player)
      pt_cat = insert(:category, name: "Limite", language: "pt")

      for text <- ~w(alfa bravo charlie delta) do
        insert(:word, text: text, category: pt_cat)
      end

      game =
        insert(:game,
          owner: owner,
          max_players: 6,
          word_options: %WordOptions{language: "pt", category_ids: [pt_cat.id]}
        )

      {:ok, pid} = GameServer.start_link(game.id)
      {:ok, ^pid} = GameServer.await_ready(pid, game.id)

      on_exit(fn ->
        try do
          GameServer.archive_game(game.id, owner.id)
        catch
          :exit, _ -> :ok
        end
      end)

      p1 = insert(:player)
      p2 = insert(:player)
      p3 = insert(:player)

      {:ok, :joined} = GameServer.join_room(game.id, p1.id)
      assert {:error, :game_not_ready} = GameServer.start_game(game.id, owner.id)

      # 2 players with 4 distinct words -> ready; 3rd player joins -> needs 6 -> blocked
      {:ok, :joined} = GameServer.join_room(game.id, p2.id)
      {:ok, :joined} = GameServer.join_room(game.id, p3.id)

      assert {:error, {:insufficient_words, %{available: 4, required: 6}}} =
               GameServer.start_game(game.id, owner.id)

      assert GameServer.get_game(game.id).game_status == :lobby

      # 3rd player leaves -> back to 2 players -> 4 words is enough again
      :ok = GameServer.leave_game(game.id, p3.id)
      assert :ok = GameServer.start_game(game.id, owner.id)

      {:ok, started_state} = Repository.get_game_state(game.id)
      assert started_state.status == :playing
      assert map_size(started_state.game_words) == 4
    end

    test "enforces 12 distinct playable words for 6-player match and blocks 7th player" do
      owner = insert(:player)
      pt_cat = insert(:category, name: "Seis", language: "pt")

      for text <- ~w(um dois tres quatro cinco seis sete oito nove dez onze) do
        insert(:word, text: text, category: pt_cat)
      end

      game =
        insert(:game,
          owner: owner,
          max_players: 6,
          word_options: %WordOptions{language: "pt", category_ids: [pt_cat.id]}
        )

      {:ok, pid} = GameServer.start_link(game.id)
      {:ok, ^pid} = GameServer.await_ready(pid, game.id)

      on_exit(fn ->
        try do
          GameServer.archive_game(game.id, owner.id)
        catch
          :exit, _ -> :ok
        end
      end)

      for _ <- 1..6 do
        p = insert(:player)
        assert {:ok, :joined} = GameServer.join_room(game.id, p.id)
      end

      seventh = insert(:player)
      assert {:error, :maximum_players} = GameServer.join_room(game.id, seventh.id)

      assert {:error, {:insufficient_words, %{available: 11, required: 12}}} =
               GameServer.start_game(game.id, owner.id)

      assert GameServer.get_game(game.id).game_status == :lobby

      insert(:word, text: "doze", category: pt_cat)
      assert :ok = GameServer.start_game(game.id, owner.id)

      {:ok, started_state} = Repository.get_game_state(game.id)
      assert started_state.status == :playing
      assert map_size(started_state.game_words) == 12
    end
  end

  describe "give_up_game/2" do
    test "allows a player to give up and sends update via PubSub", %{game_state: game_state} do
      # Add players to have at least 2 players
      player1 = insert(:player)
      GameServer.join_room(game_state.id, player1.id)
      player2 = insert(:player)
      GameServer.join_room(game_state.id, player2.id)

      # Start the game
      GameServer.start_game(game_state.id, game_state.owner.id)

      # Clear message inbox
      flush_messages()

      assert :ok = GameServer.give_up_game(game_state.id, player2.id)

      assert_receive {:game_updated, game_summary}

      player2 =
        game_summary.players
        |> Map.values()
        |> Enum.find(&(&1.player.id == player2.id))

      assert player2.lives == 0
      assert player2.status == :dead
    end

    test "persists the game state after player gives up", %{game_state: game_state} do
      # Add players to have at least 2 players
      player1 = insert(:player)
      GameServer.join_room(game_state.id, player1.id)
      player2 = insert(:player)
      GameServer.join_room(game_state.id, player2.id)

      # Start the game
      GameServer.start_game(game_state.id, game_state.owner.id)

      assert :ok = GameServer.give_up_game(game_state.id, player2.id)

      # Verify the game state was persisted
      {:ok, persisted_game_state} = Repository.get_game_state(game_state.id)
      persisted_summary = Core.to_game_summary(persisted_game_state)

      player2_state =
        persisted_summary.players
        |> Map.values()
        |> Enum.find(&(&1.player.id == player2.id))

      assert player2_state.lives == 0
      assert player2_state.status == :dead
    end

    test "updates game to game_over when all players give up", %{game_state: game_state} do
      # Add players to the game
      player1 = insert(:player)
      GameServer.join_room(game_state.id, player1.id)
      player2 = insert(:player)
      GameServer.join_room(game_state.id, player2.id)

      # Start the game
      :ok = GameServer.start_game(game_state.id, game_state.owner.id)

      # Clear message inbox
      flush_messages()

      # First player gives up
      assert :ok = GameServer.give_up_game(game_state.id, player1.id)
      assert_receive {:game_updated, _game_summary}

      # Game should still be in playing state
      game_summary = GameServer.get_game(game_state.id)
      assert game_summary.game_status == :playing

      # Second player gives up
      assert :ok = GameServer.give_up_game(game_state.id, player2.id)
      assert_receive {:game_updated, updated_summary}

      # Game should now be in game_over state
      assert updated_summary.game_status == :game_over

      # Verify the game state was persisted with game_over status
      {:ok, persisted_game_state} = Repository.get_game_state(game_state.id)
      persisted_summary = Core.to_game_summary(persisted_game_state)
      assert persisted_summary.game_status == :game_over
    end
  end

  describe "guess/3" do
    test "processes a guess attempt and sends update via PubSub", %{game_state: game_state} do
      # Add players and start the game
      player1 = insert(:player)
      GameServer.join_room(game_state.id, player1.id)
      player2 = insert(:player)
      GameServer.join_room(game_state.id, player2.id)

      :ok = GameServer.start_game(game_state.id, game_state.owner.id)

      # Clear message inbox
      flush_messages()

      # Get the game summary to know which player is active
      game_summary = GameServer.get_game(game_state.id)
      active_player_id = game_summary.current_player_id

      # Make a guess with letter 'a'
      assert :ok = GameServer.guess(game_state.id, active_player_id, "a")

      assert_receive {:game_updated, _game_summary}
    end

    test "persists the game state after a guess", %{game_state: game_state} do
      # Add players and start the game
      player1 = insert(:player)
      GameServer.join_room(game_state.id, player1.id)
      player2 = insert(:player)
      GameServer.join_room(game_state.id, player2.id)

      :ok = GameServer.start_game(game_state.id, game_state.owner.id)

      # Get the game summary to know which player is active
      game_summary = GameServer.get_game(game_state.id)
      active_player_id = game_summary.current_player_id

      # Get the initial state
      {:ok, initial_game} = Repository.get_game_state(game_state.id)
      initial_summary = Core.to_game_summary(initial_game)
      initial_guesses = initial_summary.guesses

      # Make a guess with letter 'a'
      assert :ok = GameServer.guess(game_state.id, active_player_id, "a")

      # Verify the game state was persisted with the new guess
      {:ok, persisted_game_state} = Repository.get_game_state(game_state.id)
      persisted_summary = Core.to_game_summary(persisted_game_state)
      assert persisted_summary.guesses != initial_guesses
      assert "a" in Enum.map(persisted_summary.guesses, & &1.letter)
    end

    test "returns error when it's not the player's turn", %{game_state: game_state} do
      # Add players and start the game
      player1 = insert(:player)
      GameServer.join_room(game_state.id, player1.id)
      player2 = insert(:player)
      GameServer.join_room(game_state.id, player2.id)

      GameServer.start_game(game_state.id, game_state.owner.id)

      # Get the game summary to know which player is NOT active
      game_summary = GameServer.get_game(game_state.id)
      active_player_id = game_summary.current_player_id

      inactive_player_id =
        game_summary.players
        |> Map.values()
        |> Enum.map(& &1.player.id)
        |> Enum.find(&(&1 != active_player_id))

      # Try to guess with the inactive player
      assert {:error, :not_player_turn} = GameServer.guess(game_state.id, inactive_player_id, "a")
    end

    test "persists out_for_word and advances unsolved word" do
      category = insert(:category, name: "Deterministic", language: "en")
      for text <- ["cat", "act", "tac", "at"], do: insert(:word, text: text, category: category)

      owner = insert(:player)
      player1 = insert(:player)
      player2 = insert(:player)

      dedicated_game =
        insert(:game,
          owner: owner,
          word_options: WordOptions.new(%{language: "en", category_ids: [category.id]})
        )

      pid = start_supervised!({GameServer, dedicated_game.id}, id: :sixth_miss_server)
      {:ok, ^pid} = GameServer.await_ready(pid, dedicated_game.id)

      assert {:ok, :joined} = GameServer.join_room(dedicated_game.id, player1.id)
      assert {:ok, :joined} = GameServer.join_room(dedicated_game.id, player2.id)
      assert :ok = GameServer.start_game(dedicated_game.id, owner.id)

      initial_summary = GameServer.get_game(dedicated_game.id)
      first_id = initial_summary.current_player_id

      second_id =
        initial_summary.players
        |> Map.values()
        |> Enum.map(& &1.player.id)
        |> Enum.find(&(&1 != first_id))

      # First player earns 10 points before alternating 11 misses (6 for first, 5 for second)
      assert :ok = GameServer.guess(dedicated_game.id, first_id, "a")

      for {pid_turn, letter} <- [
            {first_id, "z"},
            {second_id, "q"},
            {first_id, "w"},
            {second_id, "j"},
            {first_id, "k"},
            {second_id, "v"},
            {first_id, "p"},
            {second_id, "u"},
            {first_id, "m"},
            {second_id, "n"},
            {first_id, "r"}
          ] do
        assert :ok = GameServer.guess(dedicated_game.id, pid_turn, letter)
      end

      mid_summary = GameServer.get_game(dedicated_game.id)
      assert mid_summary.game_status == :playing
      assert mid_summary.current_player_id == second_id

      first_state =
        mid_summary.players |> Map.values() |> Enum.find(&(&1.player.id == first_id))

      assert %{status: :out_for_word, lives: 0, score: 10} = first_state
      assert {:error, :not_player_turn} = GameServer.guess(dedicated_game.id, first_id, "c")

      # Second player takes 6th miss -> word 0 ends unsolved, advances to word 1 with fresh ropes
      assert :ok = GameServer.guess(dedicated_game.id, second_id, "s")

      next_summary = GameServer.get_game(dedicated_game.id)
      assert next_summary.game_status == :playing
      assert next_summary.current_player_id == second_id
      assert next_summary.remaining_words == 3

      {:ok, persisted} = Repository.get_game_state(dedicated_game.id)
      assert persisted.status == :playing
      assert persisted.current_game_word_index == 1

      persisted_first =
        persisted.game_players |> Map.values() |> Enum.find(&(&1.player.id == first_id))

      persisted_second =
        persisted.game_players |> Map.values() |> Enum.find(&(&1.player.id == second_id))

      assert %{status: :alive, lives: 6, score: 10} = persisted_first
      assert %{status: :alive, lives: 6, score: 0} = persisted_second
    end
  end

  describe "transfer_ownership/3" do
    test "transfers game ownership and sends update via PubSub", %{game_state: game_state} do
      # Add a player to transfer ownership to
      player = insert(:player)
      GameServer.join_room(game_state.id, player.id)

      # Clear message inbox
      flush_messages()

      assert :ok = GameServer.transfer_ownership(game_state.id, game_state.owner.id, player.id)

      assert_receive {:game_updated, game_summary}
      assert game_summary.owner.id == player.id
    end

    test "persists the game state after ownership transfer", %{game_state: game_state} do
      # Add a player to transfer ownership to
      player = insert(:player)
      GameServer.join_room(game_state.id, player.id)

      assert :ok = GameServer.transfer_ownership(game_state.id, game_state.owner.id, player.id)

      # Verify the game state was persisted with new owner
      {:ok, persisted_game_state} = Repository.get_game_state(game_state.id)
      persisted_summary = Core.to_game_summary(persisted_game_state)
      assert persisted_summary.owner.id == player.id
    end
  end

  describe "restart_game/2" do
    test "restarts the game and sends update via PubSub", %{game_state: game_state} do
      # Add players and start the game
      player1 = insert(:player)
      GameServer.join_room(game_state.id, player1.id)

      player2 = insert(:player)
      GameServer.join_room(game_state.id, player2.id)

      GameServer.start_game(game_state.id, game_state.owner.id)

      # Give up players to get a game over
      GameServer.give_up_game(game_state.id, player1.id)
      GameServer.give_up_game(game_state.id, player2.id)

      # Clear message inbox
      flush_messages()

      assert :ok = GameServer.restart_game(game_state.id, game_state.owner.id)

      assert_receive {:game_updated, game_summary}
      assert game_summary.game_status == :lobby
    end

    test "persists the game state after restart", %{game_state: game_state} do
      # Add players and start the game
      player1 = insert(:player)
      GameServer.join_room(game_state.id, player1.id)

      player2 = insert(:player)
      GameServer.join_room(game_state.id, player2.id)

      GameServer.start_game(game_state.id, game_state.owner.id)

      # Give up players to get a game over
      GameServer.give_up_game(game_state.id, player1.id)
      GameServer.give_up_game(game_state.id, player2.id)

      assert :ok = GameServer.restart_game(game_state.id, game_state.owner.id)

      # Verify the game state was persisted with lobby status
      {:ok, persisted_game_state} = Repository.get_game_state(game_state.id)
      persisted_summary = Core.to_game_summary(persisted_game_state)
      assert persisted_summary.game_status == :lobby
      assert persisted_summary.guesses == []
    end

    test "cannot restart an ongoing game", %{game_state: game_state} do
      # Add players and start the game
      player1 = insert(:player)
      GameServer.join_room(game_state.id, player1.id)

      player2 = insert(:player)
      GameServer.join_room(game_state.id, player2.id)

      GameServer.start_game(game_state.id, game_state.owner.id)

      # Clear message inbox
      flush_messages()

      # Try to restart an ongoing game
      assert {:error, :game_in_progress} =
               GameServer.restart_game(game_state.id, game_state.owner.id)

      # Verify no game update was sent
      refute_receive {:game_updated, _}
    end
  end

  describe "archive_game/2" do
    test "archives the game, sends update via PubSub and terminates the server", %{
      game_state: game_state,
      pid: pid
    } do
      ref = Process.monitor(pid)
      assert :ok = GameServer.archive_game(game_state.id, game_state.owner.id)

      assert_receive {:game_updated, game_summary}
      assert game_summary.game_status == :archived

      # Verify the server was terminated
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
      refute GameServer.exists?(game_state.id)
    end

    test "persists the game state after archiving", %{game_state: game_state} do
      assert :ok = GameServer.archive_game(game_state.id, game_state.owner.id)

      # Verify the game state was persisted with archived status
      {:ok, persisted_game_state} = Repository.get_game_state(game_state.id)
      persisted_summary = Core.to_game_summary(persisted_game_state)
      assert persisted_summary.game_status == :archived
    end
  end

  describe "subscribe/1 and unsubscribe/1" do
    test "manages subscriptions for game updates", %{game_state: game_state} do
      # We're already subscribed in setup, so let's unsubscribe
      assert :ok = GameServer.unsubscribe(game_state.id)

      # Add a player, which should generate an update
      player = insert(:player)
      GameServer.join_room(game_state.id, player.id)

      # We shouldn't receive the update after unsubscribing
      refute_receive {:game_updated, _}

      # Subscribe again
      assert :ok = GameServer.subscribe(game_state.id)

      # Make another change
      GameServer.leave_game(game_state.id, player.id)

      # Now we should receive the update
      assert_receive {:game_updated, _}
    end

    test "subscription persists across server restarts", %{game_state: game_state} do
      # We're already subscribed in setup

      # Stop the server
      pid = GameServer.whereis(game_state.id)
      GenServer.stop(pid, :normal)

      # GenServer.stop/2 returns only after the server has terminated
      refute Process.alive?(pid)

      # Start the server again
      {:ok, pid} = GameServer.start_link(game_state.id)
      {:ok, ^pid} = GameServer.await_ready(pid, game_state.id)

      # Make a change to the game
      player = insert(:player)
      GameServer.join_room(game_state.id, player.id)

      # We should still receive updates without having to resubscribe
      assert_receive {:game_updated, _}
    end
  end

  describe "timeout handling" do
    test "archives the game and terminates the server after timeout", %{
      game_state: game_state,
      pid: pid
    } do
      # Send a timeout message directly to the server process
      # This simulates what would happen after 30 minutes of inactivity
      ref = Process.monitor(pid)
      send(pid, :timeout)

      # Verify we receive a game update with archived status
      assert_receive {:game_updated, game_summary}
      assert game_summary.game_status == :archived

      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}

      # Verify the server was terminated
      refute GameServer.exists?(game_state.id)

      # Verify the game state was persisted with archived status
      {:ok, persisted_game_state} = Repository.get_game_state(game_state.id)
      persisted_summary = Core.to_game_summary(persisted_game_state)
      assert persisted_summary.game_status == :archived
    end

    test "archives the game and terminates the server after timeout when in playing state", %{
      game_state: game_state,
      pid: pid
    } do
      # We will put the game in playing state
      player1 = insert(:player)
      player2 = insert(:player)
      {:ok, :joined} = GameServer.join_room(game_state.id, player1.id)
      {:ok, :joined} = GameServer.join_room(game_state.id, player2.id)
      :ok = GameServer.start_game(game_state.id, game_state.owner.id)

      # Clear message inbox from game start
      flush_messages()

      # Send a timeout message directly to the server process
      # This simulates what would happen after 30 minutes of inactivity
      ref = Process.monitor(pid)
      send(pid, :timeout)

      # Verify we receive a game update with archived status
      # We don't receive any message because the game is in playing state
      # and Core.archive_game/1 returns {:error, :game_in_progress}
      refute_receive {:game_updated, _}

      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}

      # Verify the server was terminated
      refute GameServer.exists?(game_state.id)
    end
  end

  describe "a game whose row was deleted" do
    test "a command answers not_found and stops the server", %{
      game_state: game_state,
      pid: pid
    } do
      joiner = insert(:player)
      ref = Process.monitor(pid)
      Repo.delete!(Repo.get!(Game, game_state.id))

      assert Forka.Games.join_room(Forka.Scope.for_player(joiner), game_state.id) ==
               {:error, :not_found}

      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
    end

    test "an idle timeout stops the server normally", %{game_state: game_state, pid: pid} do
      ref = Process.monitor(pid)
      Repo.delete!(Repo.get!(Game, game_state.id))

      send(pid, :timeout)

      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
    end

    test "a reconcile that saves stops the server normally", %{
      game_state: game_state,
      pid: pid
    } do
      member = insert(:player)
      {:ok, :joined} = GameServer.join_room(pid, member.id)
      ref = Process.monitor(pid)
      Repo.delete!(Repo.get!(Game, game_state.id))
      Repo.delete!(member)

      assert {:normal, _call} = catch_exit(GameServer.get_game(pid))
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
    end

    test "removing a player stops the server normally", %{game_state: game_state, pid: pid} do
      member = insert(:player)
      other = insert(:player)
      {:ok, :joined} = GameServer.join_room(pid, member.id)
      {:ok, :joined} = GameServer.join_room(pid, other.id)
      ref = Process.monitor(pid)
      Repo.delete!(Repo.get!(Game, game_state.id))

      assert {:normal, _call} = catch_exit(GameServer.remove_player(pid, member.id))
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
    end
  end

  describe "persistence" do
    test "persists the game as archived when terminated due to timeout", %{
      game_state: game_state,
      pid: pid
    } do
      # Clear message inbox
      flush_messages()

      # Send a timeout message directly to the server process
      # This simulates what would happen after 30 minutes of inactivity
      ref = Process.monitor(pid)
      send(pid, :timeout)

      # Verify we receive a game update with archived status
      assert_receive {:game_updated, game_summary}
      assert game_summary.game_status == :archived

      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}

      # Verify the server was terminated
      refute GameServer.exists?(game_state.id)

      # Verify the game state was persisted with archived status
      {:ok, persisted_game_state} = Repository.get_game_state(game_state.id)
      persisted_summary = Core.to_game_summary(persisted_game_state)
      assert persisted_summary.game_status == :archived
    end

    test "persists the game state when terminated in playing state", %{
      game_state: game_state,
      pid: pid
    } do
      # Add players and start the game
      player1 = insert(:player)
      GameServer.join_room(game_state.id, player1.id)

      player2 = insert(:player)
      GameServer.join_room(game_state.id, player2.id)

      # Start the game to put it in playing state
      :ok = GameServer.start_game(game_state.id, game_state.owner.id)

      # Make a guess to ensure we have some game progress
      game_summary = GameServer.get_game(game_state.id)
      active_player_id = game_summary.current_player_id
      GameServer.guess(game_state.id, active_player_id, "a")

      # Get the current state before termination
      pre_termination_summary = GameServer.get_game(game_state.id)
      assert pre_termination_summary.game_status == :playing

      # Clear message inbox
      flush_messages()

      # Send a timeout message directly to the server process
      ref = Process.monitor(pid)
      send(pid, :timeout)

      # Don't receive nothing when the game halt
      refute_receive {:game_updated, _game_summary}

      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}

      # Verify the server was terminated
      refute GameServer.exists?(game_state.id)

      # Verify the game state was persisted with archived status
      {:ok, persisted_game_state} = Repository.get_game_state(game_state.id)
      persisted_summary = Core.to_game_summary(persisted_game_state)
      assert persisted_summary.game_status == :playing

      # Start a new server for the same game to verify state is loaded correctly
      {:ok, new_pid} = GameServer.start_link(game_state.id)
      {:ok, ^new_pid} = GameServer.await_ready(new_pid, game_state.id)

      # Verify the loaded state matches what was persisted
      loaded_summary = GameServer.get_game(game_state.id)
      assert loaded_summary.game_status == :playing
    end
  end

  describe "command boundary authorization" do
    test "rejects unauthorized owner commands without saving or broadcasting", %{
      game_state: game_state
    } do
      player1 = insert(:player)
      player2 = insert(:player)
      outsider = insert(:player)

      assert {:ok, :joined} = GameServer.join_room(game_state.id, player1.id)
      assert {:ok, :joined} = GameServer.join_room(game_state.id, player2.id)
      flush_messages()

      assert {:error, :unauthorized} = GameServer.start_game(game_state.id, player1.id)
      assert {:error, :unauthorized} = GameServer.start_game(game_state.id, outsider.id)

      assert {:error, :unauthorized} =
               GameServer.transfer_ownership(game_state.id, player1.id, player2.id)

      assert {:error, :unauthorized} = GameServer.restart_game(game_state.id, player1.id)
      assert {:error, :unauthorized} = GameServer.archive_game(game_state.id, player1.id)

      refute_receive {:game_updated, _}
      assert GameServer.exists?(game_state.id)
      assert GameServer.get_game(game_state.id).game_status == :lobby
      assert GameServer.get_game(game_state.id).owner.id == game_state.owner.id
    end

    test "rejects non-member leave, give_up, and guess without saving or broadcasting", %{
      game_state: game_state
    } do
      player1 = insert(:player)
      player2 = insert(:player)
      outsider = insert(:player)

      assert {:ok, :joined} = GameServer.join_room(game_state.id, player1.id)
      assert {:ok, :joined} = GameServer.join_room(game_state.id, player2.id)
      flush_messages()

      assert {:error, :not_a_participant} = GameServer.leave_game(game_state.id, outsider.id)
      assert {:error, :not_a_participant} = GameServer.give_up_game(game_state.id, outsider.id)
      assert {:error, :not_a_participant} = GameServer.guess(game_state.id, outsider.id, "a")
      refute_receive {:game_updated, _}

      assert :ok = GameServer.start_game(game_state.id, game_state.owner.id)
      flush_messages()

      assert {:error, :not_a_participant} = GameServer.leave_game(game_state.id, outsider.id)
      assert {:error, :not_a_participant} = GameServer.give_up_game(game_state.id, outsider.id)
      assert {:error, :not_a_participant} = GameServer.guess(game_state.id, outsider.id, "a")
      refute_receive {:game_updated, _}
    end

    test "rejects stale owner commands immediately after transfer_ownership/3", %{
      game_state: game_state
    } do
      player1 = insert(:player)
      player2 = insert(:player)
      old_owner_id = game_state.owner.id

      assert {:ok, :joined} = GameServer.join_room(game_state.id, player1.id)
      assert {:ok, :joined} = GameServer.join_room(game_state.id, player2.id)

      assert :ok = GameServer.transfer_ownership(game_state.id, old_owner_id, player1.id)
      flush_messages()

      assert {:error, :unauthorized} =
               GameServer.update_settings(game_state.id, old_owner_id, %{name: "Stale"})

      assert {:error, :unauthorized} = GameServer.start_game(game_state.id, old_owner_id)

      assert {:error, :unauthorized} =
               GameServer.transfer_ownership(game_state.id, old_owner_id, player2.id)

      assert {:error, :unauthorized} = GameServer.restart_game(game_state.id, old_owner_id)
      assert {:error, :unauthorized} = GameServer.archive_game(game_state.id, old_owner_id)
      refute_receive {:game_updated, _}

      assert :ok = GameServer.start_game(game_state.id, player1.id)
      assert_receive {:game_updated, %{game_status: :playing}}
    end
  end

  describe "ownerless rooms and deleted players" do
    test "cold room loaded after owner deletion promotes lowest seat and persists subsequent saves" do
      owner = insert(:player, username: "lia")
      p2 = insert(:player, username: "bruno")
      p3 = insert(:player, username: "caio")

      {:ok, game} = Repository.insert_game(owner.id, %{name: "Fria", max_players: 4})
      {:ok, state} = Repository.get_game_state(game.id)
      {:ok, state} = Core.join_game(state, Repository.get_player(p2.id))
      {:ok, _state} = Repository.save_game_state(state)

      # Owner deleted while no GameServer is running -> owner_id is nil in DB
      Repo.delete!(owner)

      # start_link/1 runs in the test process, which owns the sandbox connection
      {:ok, pid} = GameServer.start_link(game.id)
      {:ok, ^pid} = GameServer.await_ready(pid, game.id)

      on_exit(fn ->
        try do
          GenServer.stop(pid, :normal)
        catch
          :exit, _ -> :ok
        end
      end)

      summary = GameServer.get_game(game.id)
      assert summary.game_status == :lobby
      assert summary.owner.id == p2.id

      # Subsequent mutation saves cleanly without Ecto.InvalidChangesetError
      assert {:ok, :joined} = GameServer.join_room(game.id, p3.id)

      {:ok, persisted} = Repository.get_game_state(game.id)
      assert persisted.owner.id == p2.id

      assert Enum.map(persisted.game_players, fn {_, gp} -> gp.player.id end) |> Enum.sort() ==
               Enum.sort([p2.id, p3.id])
    end

    test "cold room loaded after sole owner deletion archives cleanly without starting a server" do
      owner = insert(:player, username: "lia")
      {:ok, game} = Repository.insert_game(owner.id, %{name: "Solo Fria", max_players: 4})

      Repo.delete!(owner)
      :ok = Forka.Games.subscribe_to_game_list()
      flush_messages()

      assert {:ok, pid} = GameServer.start_link(game.id)
      ref = Process.monitor(pid)
      assert {:error, :game_archived} = GameServer.await_ready(pid, game.id)
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
      refute GameServer.exists?(game.id)

      assert_receive {:game_list_updated, %{id: archived_id, status: :archived}}
      assert archived_id == game.id

      {:ok, persisted} = Repository.get_game_state(game.id)
      assert persisted.status == :archived
      assert persisted.owner == nil
      assert persisted.game_players == %{}
    end

    test "running GameServer holding deleted owner promotes lowest seat and broadcasts without crashing",
         %{game_state: game_state} do
      owner = game_state.owner
      p2 = insert(:player, username: "bruno")
      p3 = insert(:player, username: "caio")

      assert {:ok, :joined} = GameServer.join_room(game_state.id, owner.id)
      assert {:ok, :joined} = GameServer.join_room(game_state.id, p2.id)
      :ok = GameServer.subscribe_lobby(game_state.id)
      flush_messages()

      # Delete owner while GameServer is still alive with owner in memory
      Repo.delete!(Repo.get!(Forka.Players.Player, owner.id))

      # Next operation must reconcile instead of raising FK InvalidChangesetError
      assert {:ok, :joined} = GameServer.join_room(game_state.id, p3.id)

      assert_receive {:room_lobby_updated, %{owner_id: promoted_id, owner_username: "bruno"}}
      assert promoted_id == p2.id

      summary = GameServer.get_game(game_state.id)
      assert summary.owner.id == p2.id
      assert summary.players[0].player.id == p2.id
      assert summary.players[1].player.id == p3.id

      assert :ok = GameServer.update_settings(game_state.id, p2.id, %{name: "Do Bruno"})
      assert GameServer.get_game(game_state.id).name == "Do Bruno"
    end

    test "running GameServer holding deleted sole owner archives room, stops server, and returns :game_archived",
         %{game_state: game_state, pid: pid} do
      owner = game_state.owner
      joiner = insert(:player, username: "bruno")

      assert {:ok, :joined} = GameServer.join_room(game_state.id, owner.id)
      :ok = GameServer.subscribe_lobby(game_state.id)
      flush_messages()

      Repo.delete!(Repo.get!(Forka.Players.Player, owner.id))
      ref = Process.monitor(pid)

      assert {:error, :game_archived} = GameServer.join_room(game_state.id, joiner.id)
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
      assert_receive {:room_lobby_updated, %{status: :archived, player_count: 0}}

      {:ok, persisted} = Repository.get_game_state(game_state.id)
      assert persisted.status == :archived
      assert persisted.owner == nil
    end

    test "running GameServer holding deleted non-owner drops deleted player and saves cleanly",
         %{game_state: game_state} do
      owner = game_state.owner
      guest = insert(:player, username: "bruno")

      assert {:ok, :joined} = GameServer.join_room(game_state.id, owner.id)
      assert {:ok, :joined} = GameServer.join_room(game_state.id, guest.id)
      flush_messages()

      Repo.delete!(guest)

      assert :ok = GameServer.update_settings(game_state.id, owner.id, %{name: "Ainda Viva"})

      summary = GameServer.get_game(game_state.id)
      assert summary.name == "Ainda Viva"
      assert summary.owner.id == owner.id
      assert Map.keys(summary.players) == [0]
      assert summary.players[0].player.id == owner.id
    end

    test "cold restart after deleting owner in seat 0 keeps seat 1 as active turn instead of shifting to seat 2" do
      owner = insert(:player, username: "lia")
      p1 = insert(:player, username: "bruno")
      p2 = insert(:player, username: "caio")

      words =
        for text <- ~w(alfa bravo charlie delta echo foxtrot),
            do: Forka.Games.Schemas.Word.new(text, "Geral")

      {:ok, game} = Repository.insert_game(owner.id, %{name: "Turno Frio", max_players: 4})
      {:ok, state} = Repository.get_game_state(game.id)
      {:ok, state} = Core.join_game(state, Repository.get_player(p1.id))
      {:ok, state} = Core.join_game(state, Repository.get_player(p2.id))
      {:ok, state} = state |> Core.set_words(words) |> Core.start_game(owner.id)
      # Seat 0 = owner, Seat 1 = p1 (active turn), Seat 2 = p2
      {:ok, _saved} = Repository.save_game_state(%{state | current_game_player_index: 1})

      # Owner in seat 0 is deleted while the room is cold (no GameServer running)
      Repo.delete!(owner)

      {:ok, pid} = GameServer.start_link(game.id)
      {:ok, ^pid} = GameServer.await_ready(pid, game.id)

      on_exit(fn ->
        try do
          GenServer.stop(pid, :normal)
        catch
          :exit, _ -> :ok
        end
      end)

      summary = GameServer.get_game(game.id)
      assert summary.game_status == :playing
      assert summary.owner.id == p1.id
      assert summary.current_player_id == p1.id

      {:ok, persisted} = Repository.get_game_state(game.id)
      assert persisted.owner.id == p1.id
      assert persisted.current_game_player_index == 0
      assert Core.get_current_player(persisted).id == p1.id
    end

    test "cold restart after deleting a non-owner in an earlier seat preserves the active turn player" do
      p0 = insert(:player, username: "ana")
      owner = insert(:player, username: "bruno")
      p2 = insert(:player, username: "caio")

      words =
        for text <- ~w(alfa bravo charlie delta echo foxtrot),
            do: Forka.Games.Schemas.Word.new(text, "Geral")

      {:ok, game} = Repository.insert_game(owner.id, %{name: "Turno Nao Dono", max_players: 4})
      {:ok, state} = Repository.get_game_state(game.id)
      {:ok, state} = Core.join_game(state, Repository.get_player(p0.id))
      {:ok, state} = Core.join_game(state, Repository.get_player(p2.id))
      {:ok, state} = Repository.save_game_state(state)

      gp_p0 = Enum.find(Map.values(state.game_players), &(&1.player_id == p0.id))
      gp_owner = Enum.find(Map.values(state.game_players), &(&1.player_id == owner.id))
      gp_p2 = Enum.find(Map.values(state.game_players), &(&1.player_id == p2.id))

      {:ok, playing} =
        %{state | game_players: %{0 => gp_p0, 1 => gp_owner, 2 => gp_p2}}
        |> Core.set_words(words)
        |> Core.start_game(owner.id)

      # Seat 0 = p0 (non-owner), Seat 1 = owner (active turn), Seat 2 = p2
      {:ok, _saved} = Repository.save_game_state(%{playing | current_game_player_index: 1})

      Repo.delete!(p0)

      {:ok, pid} = GameServer.start_link(game.id)
      {:ok, ^pid} = GameServer.await_ready(pid, game.id)

      on_exit(fn ->
        try do
          GenServer.stop(pid, :normal)
        catch
          :exit, _ -> :ok
        end
      end)

      summary = GameServer.get_game(game.id)
      assert summary.game_status == :playing
      assert summary.owner.id == owner.id
      assert summary.current_player_id == owner.id
    end
  end

  describe "remove_player/2" do
    test "hands off ownership in a running lobby, broadcasts updates, and stops when last player is removed",
         %{game_state: game_state, pid: pid} do
      owner = game_state.owner
      p2 = insert(:player, username: "bruno")
      outsider = insert(:player, username: "caio")

      assert {:ok, :joined} = GameServer.join_room(game_state.id, owner.id)
      assert {:ok, :joined} = GameServer.join_room(game_state.id, p2.id)
      :ok = GameServer.subscribe_lobby(game_state.id)
      :ok = Forka.Games.subscribe_to_game_list()
      flush_messages()

      # Removing a non-participant is a clean no-op
      assert :ok = GameServer.remove_player(game_state.id, outsider.id)
      refute_receive {:room_lobby_updated, _}
      refute_receive {:game_list_updated, _}

      # Removing the owner promotes p2 and broadcasts to lobby, game, and directory
      assert :ok = GameServer.remove_player(game_state.id, owner.id)
      assert_receive {:room_lobby_updated, %{owner_id: promoted_id, player_count: 1}}
      assert promoted_id == p2.id
      assert_receive {:game_list_updated, %{owner_username: "bruno", player_count: 1}}

      # Removing the last remaining player archives the room, broadcasts, and stops the server
      ref = Process.monitor(pid)
      assert :ok = GameServer.remove_player(game_state.id, p2.id)
      assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
      assert_receive {:room_lobby_updated, %{status: :archived, player_count: 0}}
      assert_receive {:game_list_updated, %{status: :archived, player_count: 0}}

      assert {:ok, %{status: :archived, owner: nil, game_players: %{}}} =
               Repository.get_game_state(game_state.id)
    end

    test "continues a playing match without the removed player and returns error without crashing on save failure",
         %{game_state: game_state, pid: pid} do
      owner = game_state.owner
      p2 = insert(:player, username: "bruno")
      p3 = insert(:player, username: "caio")
      insert_list(6, :word)

      assert {:ok, :joined} = GameServer.join_room(game_state.id, owner.id)
      assert {:ok, :joined} = GameServer.join_room(game_state.id, p2.id)
      assert {:ok, :joined} = GameServer.join_room(game_state.id, p3.id)
      assert :ok = GameServer.start_game(game_state.id, owner.id)
      flush_messages()

      assert :ok = GameServer.remove_player(game_state.id, owner.id)

      summary = GameServer.get_game(game_state.id)
      assert summary.game_status == :playing
      assert summary.owner.id in [p2.id, p3.id]
      assert map_size(summary.players) == 2

      # Simulate an out-of-band DB conflict (row archived in DB while server still running):
      # remove_player returns {:error, changeset} instead of crashing the GameServer.
      import Ecto.Query, only: [from: 2]

      from(g in Forka.Games.Schemas.Game, where: g.id == ^game_state.id)
      |> Repo.update_all(set: [status: :archived])

      assert {:error, %Ecto.Changeset{}} = GameServer.remove_player(game_state.id, p2.id)
      assert Process.alive?(pid)
    end
  end
end
