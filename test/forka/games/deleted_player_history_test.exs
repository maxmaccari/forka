defmodule Forka.Games.DeletedPlayerHistoryTest do
  use Forka.DataCase, async: false

  alias Forka.Backoffice.Admin
  alias Forka.Games
  alias Forka.Games.GameServer
  alias Forka.Games.Repository
  alias Forka.Games.RoomCode
  alias Forka.Games.Schemas.GamePlayer
  alias Forka.Games.Schemas.GameWord
  alias Forka.Games.Schemas.Word
  alias Forka.Players
  alias Forka.Scope

  @restrict_keys_version 20_261_214_164_907

  # What the back office does: remove the player from the rooms in play, then soft delete.
  defp delete_like_admin!(player) do
    :ok = Games.remove_player_from_games(player.id)

    {:ok, {deleted, _tokens}} =
      Players.delete_player(Forka.Scope.for_admin(Forka.Factory.insert(:admin)), player)

    deleted
  end

  defp stop_server_on_exit(game_id) do
    on_exit(fn ->
      if pid = GameServer.whereis(game_id) do
        DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
      end
    end)
  end

  defp seat(player, position, score) do
    %GamePlayer{player_id: player.id, position: position, score: score, lives: 6, status: :alive}
  end

  test "CASE-2 game_players.player_id: a finished Match keeps a deleted player's seat, score and name" do
    lia = insert(:player, username: "lia")
    bruno = insert(:player, username: "bruno")

    game =
      insert(:game,
        owner: lia,
        status: :finished,
        game_player: [seat(lia, 0, 20), seat(bruno, 1, 40)]
      )

    stop_server_on_exit(game.id)

    delete_like_admin!(bruno)

    assert {:ok, lobby} = Games.get_room_lobby(Scope.for_player(lia), game.id)
    assert Enum.map(lobby.players, & &1.username) == ["lia", "bruno"]

    assert {:ok, state} = Repository.get_game_state(game.id)
    assert %{score: 40, player: %{id: bruno_id, username: "bruno"}} = state.game_players[1]
    assert bruno_id == bruno.id
  end

  test "CASE-3 game_words.finished_by_id: a word a deleted player closed keeps its closer" do
    lia = insert(:player, username: "lia")
    bruno = insert(:player, username: "bruno")
    word = %GameWord{word: Word.new("sol", "Clima"), position: 0, finished_by_id: bruno.id}

    game =
      insert(:game,
        owner: lia,
        status: :game_over,
        game_player: [seat(lia, 0, 0), seat(bruno, 1, 30)],
        game_words: [word]
      )

    stop_server_on_exit(game.id)

    delete_like_admin!(bruno)

    assert {:ok, _lobby} = Games.get_room_lobby(Scope.for_player(lia), game.id)
    assert {:ok, state} = Repository.get_game_state(game.id)
    assert state.game_words[0].finished_by_id == bruno.id
    assert state.game_players[1].player.username == "bruno"
  end

  test "EDGE-G3: restarting a finished room leaves out a deleted player's seat" do
    lia = insert(:player, username: "lia")
    bruno = insert(:player, username: "bruno")

    game =
      insert(:game,
        owner: lia,
        status: :finished,
        game_player: [seat(lia, 0, 20), seat(bruno, 1, 40)]
      )

    stop_server_on_exit(game.id)
    delete_like_admin!(bruno)

    # Load the room first, so the only lobby broadcast heard is the restart's.
    assert {:ok, _lobby} = Games.get_room_lobby(Scope.for_player(lia), game.id)
    Phoenix.PubSub.subscribe(Forka.PubSub, "room_lobby:#{game.id}")

    assert :ok = Games.restart_game(Scope.for_player(lia), game.id)

    assert_receive {:room_lobby_updated, %{players: players}}
    assert Enum.map(players, & &1.id) == [lia.id]
  end

  test "CASE-1 games.owner_id: an archived room keeps its deleted owner and their name" do
    lia = insert(:player, username: "lia")
    game = insert(:game, owner: lia, status: :archived)

    delete_like_admin!(lia)

    assert {:ok, %{status: :archived, owner: owner}} = Repository.get_game_state(game.id)
    assert {owner.id, owner.username} == {lia.id, "lia"}

    assert_raise Ecto.ConstraintError, ~r/games_owner_id_fkey/, fn ->
      Repo.delete!(Repo.get!(Forka.Players.Player, lia.id))
    end
  end

  @tag sandbox: :auto
  test "CASE-4 pre-migration rooms keep history and restrict keys" do
    migrations_path = Ecto.Migrator.migrations_path(Repo)
    now = ~U[2030-01-01 12:00:00Z]
    raw_player_id = Ecto.UUID.bingenerate()
    raw_game_id = Ecto.UUID.bingenerate()
    raw_seat_id = Ecto.UUID.bingenerate()
    raw_word_id = Ecto.UUID.bingenerate()
    player_id = Ecto.UUID.cast!(raw_player_id)
    game_id = Ecto.UUID.cast!(raw_game_id)
    suffix = System.unique_integer([:positive])
    username = "lia_#{suffix}"

    try do
      migrated_down = Ecto.Migrator.run(Repo, migrations_path, :down, to: @restrict_keys_version)
      assert @restrict_keys_version in migrated_down

      Repo.query!(
        """
        INSERT INTO players (id, email, username, hashed_password, inserted_at, updated_at)
        VALUES ($1, $2, $3, $4, $5, $5)
        """,
        [raw_player_id, "case4_#{suffix}@example.com", username, "hash", now]
      )

      Repo.query!(
        """
        INSERT INTO games (id, name, code, status, owner_id, max_players, tick, inserted_at, updated_at)
        VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $8)
        """,
        [raw_game_id, "Sala Legada", RoomCode.generate(), "archived", raw_player_id, 4, 0, now]
      )

      Repo.query!(
        """
        INSERT INTO game_players (id, game_id, player_id, status, lives, score, position, inserted_at, updated_at)
        VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $8)
        """,
        [raw_seat_id, raw_game_id, raw_player_id, "alive", 6, 30, 0, now]
      )

      Repo.query!(
        """
        INSERT INTO game_words (id, game_id, word, finished_by_id, position, inserted_at, updated_at)
        VALUES ($1, $2, $3, $4, $5, $6, $6)
        """,
        [
          raw_word_id,
          raw_game_id,
          %{"text" => "mar", "category" => "Clima", "hint" => nil, "language" => "pt"},
          raw_player_id,
          0,
          now
        ]
      )

      assert [@restrict_keys_version] =
               Ecto.Migrator.run(Repo, migrations_path, :up, to: @restrict_keys_version)

      assert constraint_delete_types() == [
               ["game_players_player_id_fkey", "r"],
               ["game_words_finished_by_id_fkey", "r"],
               ["games_owner_id_fkey", "r"]
             ]

      assert {:ok, state} = Repository.get_game_state(game_id)
      assert state.owner.id == player_id
      assert state.owner.username == username
      assert %{score: 30, player: %{id: ^player_id, username: ^username}} = state.game_players[0]
      assert state.game_words[0].finished_by_id == player_id

      Ecto.Migrator.run(Repo, migrations_path, :up, all: true)

      admin_scope = Scope.for_admin(%Admin{id: Ecto.UUID.generate()})
      :ok = Games.remove_player_from_games(player_id)

      assert {:ok, _deleted} =
               Players.delete_player(admin_scope, Repo.get!(Forka.Players.Player, player_id))

      assert {:ok, after_delete} = Repository.get_game_state(game_id)
      assert after_delete.owner.id == player_id
      assert after_delete.owner.username == username

      assert %{score: 30, player: %{id: ^player_id, username: ^username}} =
               after_delete.game_players[0]

      assert after_delete.game_words[0].finished_by_id == player_id

      assert_raise Ecto.ConstraintError, fn ->
        Repo.delete!(Repo.get!(Forka.Players.Player, player_id))
      end
    after
      Repo.query!("DELETE FROM game_words WHERE game_id = $1", [raw_game_id])
      Repo.query!("DELETE FROM game_players WHERE game_id = $1", [raw_game_id])
      Repo.query!("DELETE FROM games WHERE id = $1", [raw_game_id])
      Repo.query!("DELETE FROM players WHERE id = $1", [raw_player_id])
      Ecto.Migrator.run(Repo, migrations_path, :up, all: true)
    end
  end

  defp constraint_delete_types do
    %{rows: rows} =
      Repo.query!("""
      SELECT conname::text, confdeltype::text FROM pg_constraint
      WHERE conname IN ('games_owner_id_fkey', 'game_players_player_id_fkey', 'game_words_finished_by_id_fkey')
      ORDER BY conname COLLATE "C"
      """)

    rows
  end
end
