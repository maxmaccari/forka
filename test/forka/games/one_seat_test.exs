defmodule Forka.Games.OneSeatTest do
  use Forka.DataCase
  use ExUnitProperties

  alias Forka.Games
  alias Forka.Games.Repository
  alias Forka.Games.RoomLobby
  alias Forka.Games.Schemas.GamePlayer
  alias Forka.Scope

  describe "current_seat/1" do
    test "AC-03: returns the seated room's projection for owner and member" do
      lia = insert(:player)
      bruno = insert(:player)

      {:ok, room} =
        Games.create_room(Scope.for_player(lia), %{name: "Sala da Lia", max_players: 4})

      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room.id)
      room_id = room.id

      assert {:ok,
              %RoomLobby{
                id: ^room_id,
                name: "Sala da Lia",
                status: :lobby,
                player_count: 2,
                max_players: 4,
                is_owner?: true
              }} = Games.current_seat(Scope.for_player(lia))

      assert {:ok, %RoomLobby{id: ^room_id, is_owner?: false}} =
               Games.current_seat(Scope.for_player(bruno))
    end

    test "EDGE-01: finished, game over and archived rooms are not a seat" do
      lia = insert(:player)

      for status <- [:finished, :game_over, :archived] do
        insert(:game,
          owner: lia,
          status: status,
          game_player: [%GamePlayer{player_id: lia.id, position: 0}]
        )
      end

      assert Games.current_seat(Scope.for_player(lia)) == {:error, :not_seated}
      assert Repository.seated_game_id(lia.id) == nil
    end

    test "EDGE-02: another player and a missing scope see no seat" do
      lia = insert(:player)
      {:ok, _room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})

      assert Games.current_seat(Scope.for_player(insert(:player))) == {:error, :not_seated}
      assert Games.current_seat(nil) == {:error, :unauthorized}
    end
  end

  describe "join_room/2 and create_room/2 while seated" do
    test "AC-01: a lobby seat refuses joining and creating; rejoining your own room works" do
      lia = insert(:player)
      bruno = insert(:player)
      {:ok, room_a} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})

      {:ok, room_b} =
        Games.create_room(Scope.for_player(bruno), %{name: "Sala B", max_players: 4})

      assert Games.join_room(Scope.for_player(lia), room_b.id) ==
               {:error, {:already_seated, room_a.id}}

      assert Games.create_room(Scope.for_player(lia), %{name: "Sala C", max_players: 4}) ==
               {:error, {:already_seated, room_a.id}}

      assert seated_ids(room_b.id) == [bruno.id]
      assert {:ok, :already_joined} = Games.join_room(Scope.for_player(lia), room_a.id)
    end

    test "AC-01: a Match seat refuses joining and creating; returning to the Match works" do
      lia = insert(:player)
      bruno = insert(:player)
      caio = insert(:player)
      insert_list(6, :word)
      {:ok, match} = Games.create_room(Scope.for_player(lia), %{name: "Partida", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), match.id)
      :ok = Games.start_game(Scope.for_player(lia), match.id)
      {:ok, other} = Games.create_room(Scope.for_player(caio), %{name: "Outra", max_players: 4})

      assert Games.join_room(Scope.for_player(bruno), other.id) ==
               {:error, {:already_seated, match.id}}

      assert Games.create_room(Scope.for_player(bruno), %{name: "Nova", max_players: 4}) ==
               {:error, {:already_seated, match.id}}

      assert {:ok, :returning_participant} = Games.join_room(Scope.for_player(bruno), match.id)
      assert {:ok, %RoomLobby{status: :playing}} = Games.current_seat(Scope.for_player(bruno))
    end

    test "EDGE-01: a finished or archived room frees the seat for joining and creating" do
      lia = insert(:player)
      caio = insert(:player)
      bruno = insert(:player)

      for player <- [lia, caio], status <- [:finished, :game_over, :archived] do
        insert(:game,
          owner: player,
          status: status,
          game_player: [%GamePlayer{player_id: player.id, position: 0}]
        )
      end

      {:ok, room_b} =
        Games.create_room(Scope.for_player(bruno), %{name: "Sala B", max_players: 4})

      assert {:ok, :joined} = Games.join_room(Scope.for_player(lia), room_b.id)
      caio_id = caio.id

      assert {:ok, %{owner_id: ^caio_id}} =
               Games.create_room(Scope.for_player(caio), %{name: "Sala C", max_players: 4})
    end
  end

  describe "seat invariant" do
    property "AC-01 & EDGE-01: seated if and only if a game is in the lobby or playing" do
      statuses = [:lobby, :playing, :finished, :game_over, :archived]

      check all history <- list_of(member_of(statuses), min_length: 1, max_length: 6),
                max_runs: 25 do
        player = insert(:player)
        host = insert(:player)

        games =
          for status <- history do
            insert(:game,
              owner: player,
              status: status,
              game_player: [%GamePlayer{player_id: player.id, position: 0}]
            )
          end

        active_ids = for game <- games, game.status in [:lobby, :playing], do: game.id
        {:ok, target} = Games.create_room(Scope.for_player(host), %{name: "Alvo", max_players: 4})

        seated = Repository.seated_game_id(player.id)
        result = Games.join_room(Scope.for_player(player), target.id)

        if active_ids == [] do
          assert seated == nil
          assert result == {:ok, :joined}
        else
          assert seated in active_ids
          assert {:error, {:already_seated, ^seated}} = result
        end
      end
    end
  end

  describe "leave_and_join_room/4" do
    test "AC-06: a member leaves room A and joins room B" do
      lia = insert(:player)
      bruno = insert(:player)
      caio = insert(:player)
      {:ok, a} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), a.id)
      {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})

      assert {:ok, :joined} =
               Games.leave_and_join_room(Scope.for_player(bruno), a.id, b.id, confirm: false)

      assert seated_ids(a.id) == [lia.id]
      assert seated_ids(b.id) == [caio.id, bruno.id]
    end

    test "AC-06: the owner must confirm, then ownership passes and the owner joins B" do
      lia = insert(:player)
      bruno = insert(:player)
      caio = insert(:player)
      lia_scope = Scope.for_player(lia)
      {:ok, a} = Games.create_room(lia_scope, %{name: "Sala A", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), a.id)
      {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})

      assert {:error, {:confirmation_required, %RoomLobby{name: "Sala A", is_owner?: true}}} =
               Games.leave_and_join_room(lia_scope, a.id, b.id, confirm: false)

      assert seated_ids(a.id) == [lia.id, bruno.id]

      # An empty options list is not a confirmation either.
      assert {:error, {:confirmation_required, %RoomLobby{name: "Sala A"}}} =
               Games.leave_and_join_room(lia_scope, a.id, b.id, [])

      assert seated_ids(a.id) == [lia.id, bruno.id]
      assert seated_ids(b.id) == [caio.id]

      assert {:ok, :joined} =
               Games.leave_and_join_room(lia_scope, a.id, b.id, confirm: {:handoff, bruno.id})

      assert Games.get_game_summary(a.id).owner.id == bruno.id
      assert seated_ids(b.id) == [caio.id, lia.id]
      b_id = b.id
      assert {:ok, %RoomLobby{id: ^b_id}} = Games.current_seat(lia_scope)
    end

    test "AC-06: an owner alone archives room A and joins B" do
      lia = insert(:player)
      caio = insert(:player)
      {:ok, a} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
      {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})

      assert {:ok, :joined} =
               Games.leave_and_join_room(Scope.for_player(lia), a.id, b.id, confirm: :archive)

      assert Repository.get_game_status(a.id) == {:ok, :archived}
      assert seated_ids(b.id) == [caio.id, lia.id]
    end

    test "EDGE-03: a Match seat cannot switch; a seatless player just joins; no scope is refused" do
      lia = insert(:player)
      bruno = insert(:player)
      caio = insert(:player)
      dora = insert(:player)
      insert_list(6, :word)
      {:ok, match} = Games.create_room(Scope.for_player(lia), %{name: "Partida", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), match.id)
      :ok = Games.start_game(Scope.for_player(lia), match.id)
      {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})

      assert Games.leave_and_join_room(Scope.for_player(bruno), match.id, b.id, confirm: false) ==
               {:error, {:leave_failed, :game_already_started}}

      assert seated_ids(b.id) == [caio.id]

      assert {:ok, :joined} =
               Games.leave_and_join_room(Scope.for_player(dora), match.id, b.id, confirm: false)

      assert length(seated_ids(match.id)) == 2
      assert Games.leave_and_join_room(nil, match.id, b.id, []) == {:error, :unauthorized}
    end

    test "EDGE-03: an ended source keeps its participant row; the leave error stays the source's" do
      lia = insert(:player)
      caio = insert(:player)

      ended =
        insert(:game,
          owner: lia,
          status: :finished,
          game_player: [%GamePlayer{player_id: lia.id, position: 0}]
        )

      {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})

      assert Games.leave_and_join_room(Scope.for_player(lia), ended.id, b.id, confirm: false) ==
               {:error, {:leave_failed, :game_already_started}}

      assert seated_ids(b.id) == [caio.id]
      assert Games.current_seat(Scope.for_player(lia)) == {:error, :not_seated}
    end
  end

  describe "leave_and_join_room/4 when the target cannot be joined" do
    test "EDGE-04: a full target is refused and the owner keeps the room and ownership" do
      lia = insert(:player)
      bruno = insert(:player)
      lia_scope = Scope.for_player(lia)
      {:ok, a} = Games.create_room(lia_scope, %{name: "Sala A", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), a.id)

      {:ok, b} =
        Games.create_room(Scope.for_player(insert(:player)), %{name: "Cheia", max_players: 2})

      {:ok, :joined} = Games.join_room(Scope.for_player(insert(:player)), b.id)

      assert Games.leave_and_join_room(lia_scope, a.id, b.id, confirm: {:handoff, bruno.id}) ==
               {:error, :maximum_players}

      assert_seat_kept(lia, a.id, [lia.id, bruno.id])
    end

    test "EDGE-04: a playing target is refused and a solo owner's room is not archived" do
      insert_list(6, :word)
      lia = insert(:player)
      owner = Scope.for_player(insert(:player))
      {:ok, a} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
      {:ok, b} = Games.create_room(owner, %{name: "Sala B", max_players: 4})
      {:ok, :joined} = Games.join_room(Scope.for_player(insert(:player)), b.id)
      :ok = Games.start_game(owner, b.id)

      assert Games.leave_and_join_room(Scope.for_player(lia), a.id, b.id, confirm: :archive) ==
               {:error, :game_already_started}

      assert_seat_kept(lia, a.id, [lia.id])
    end

    test "EDGE-04: a finished, archived or missing target is refused and the seat stays" do
      lia = insert(:player)
      scope = Scope.for_player(lia)
      {:ok, a} = Games.create_room(scope, %{name: "Sala A", max_players: 4})

      targets = [
        {insert(:game, status: :finished).id, :game_ended},
        {insert(:game, status: :archived).id, :game_archived},
        {Ecto.UUID.generate(), :not_found}
      ]

      for {target_id, reason} <- targets do
        assert Games.leave_and_join_room(scope, a.id, target_id, confirm: :archive) ==
                 {:error, reason}

        assert_seat_kept(lia, a.id, [lia.id])
      end
    end
  end

  defp assert_seat_kept(owner, room_id, player_ids) do
    assert seated_ids(room_id) == player_ids
    assert Games.get_game_summary(room_id).owner.id == owner.id
    assert Repository.get_game_status(room_id) == {:ok, :lobby}
    assert {:ok, %RoomLobby{id: ^room_id}} = Games.current_seat(Scope.for_player(owner))
  end

  defp seated_ids(game_id) do
    game_id
    |> Games.get_game_summary()
    |> Map.fetch!(:players)
    |> Enum.sort_by(fn {pos, _gp} -> pos end)
    |> Enum.map(fn {_pos, gp} -> gp.player.id end)
  end
end
