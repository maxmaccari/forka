defmodule Forka.Games.DeletedPlayerHistoryTest do
  use Forka.DataCase, async: false

  alias Forka.Games
  alias Forka.Games.GameServer
  alias Forka.Games.Repository
  alias Forka.Games.Schemas.GamePlayer
  alias Forka.Games.Schemas.GameWord
  alias Forka.Games.Schemas.Word
  alias Forka.Players
  alias Forka.Scope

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

  test "CASE-4 rows from before the change: the three keys restrict and an old room keeps its history" do
    %{rows: rows} =
      Repo.query!("""
      SELECT conname::text, confdeltype::text FROM pg_constraint
      WHERE conname IN ('games_owner_id_fkey', 'game_players_player_id_fkey', 'game_words_finished_by_id_fkey')
      ORDER BY conname COLLATE "C"
      """)

    assert rows == [
             ["game_players_player_id_fkey", "r"],
             ["game_words_finished_by_id_fkey", "r"],
             ["games_owner_id_fkey", "r"]
           ]

    lia = insert(:player, username: "lia")
    word = %GameWord{word: Word.new("mar", "Clima"), position: 0, finished_by_id: lia.id}

    game =
      insert(:game,
        owner: lia,
        status: :archived,
        game_player: [seat(lia, 0, 30)],
        game_words: [word]
      )

    delete_like_admin!(lia)

    assert {:ok, state} = Repository.get_game_state(game.id)
    assert state.owner.username == "lia"
    assert state.game_players[0].player.username == "lia"
    assert state.game_players[0].score == 30
    assert state.game_words[0].finished_by_id == lia.id

    assert_raise Ecto.ConstraintError, fn ->
      Repo.delete!(Repo.get!(Forka.Players.Player, lia.id))
    end
  end
end
