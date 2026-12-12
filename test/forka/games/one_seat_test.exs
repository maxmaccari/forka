defmodule Forka.Games.OneSeatTest do
  use Forka.DataCase
  use ExUnitProperties

  import Forka.TestHelpers, only: [fix_match_draw: 1]

  alias Forka.Games
  alias Forka.Games.Repository
  alias Forka.Games.RoomLobby
  alias Forka.Games.Schemas.GamePlayer
  alias Forka.Scope

  describe "current_seat/1" do
    test "returns the seated room's projection for owner and member" do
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

    test "finished, game over and archived rooms are not a seat" do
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

    test "another player and a missing scope see no seat" do
      lia = insert(:player)
      {:ok, _room} = Games.create_room(Scope.for_player(lia), %{name: "Sala", max_players: 4})

      assert Games.current_seat(Scope.for_player(insert(:player))) == {:error, :not_seated}
      assert Games.current_seat(nil) == {:error, :unauthorized}
    end
  end

  describe "join_room/2 and create_room/2 while seated" do
    test "a lobby seat refuses joining and creating; rejoining your own room works" do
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

    test "a Match seat refuses joining and creating; returning to the Match works" do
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

    test "a finished or archived room frees the seat for joining and creating" do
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
    property "seated if and only if a game is in the lobby or playing" do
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
    test "a member leaves room A and joins room B" do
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

    test "the owner must confirm, then ownership passes and the owner joins B" do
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

      bruno_id = bruno.id
      assert {:ok, %RoomLobby{owner_id: ^bruno_id}} = Games.get_room_lobby(lia_scope, a.id)
      assert seated_ids(b.id) == [caio.id, lia.id]
      b_id = b.id
      assert {:ok, %RoomLobby{id: ^b_id}} = Games.current_seat(lia_scope)
    end

    test "an owner alone archives room A and joins B" do
      lia = insert(:player)
      caio = insert(:player)
      {:ok, a} = Games.create_room(Scope.for_player(lia), %{name: "Sala A", max_players: 4})
      {:ok, b} = Games.create_room(Scope.for_player(caio), %{name: "Sala B", max_players: 4})

      assert {:ok, :joined} =
               Games.leave_and_join_room(Scope.for_player(lia), a.id, b.id, confirm: :archive)

      assert Repository.get_game_status(a.id) == {:ok, :archived}
      assert seated_ids(b.id) == [caio.id, lia.id]
    end

    test "a Match seat cannot switch; a seatless player just joins; no scope is refused" do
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

    test "an ended source keeps its participant row; the leave error stays the source's" do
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
    test "a full target is refused and the owner keeps the room and ownership" do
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

    test "a playing target is refused and a solo owner's room is not archived" do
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

    test "a finished, archived or missing target is refused and the seat stays" do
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

  describe "restart_game/2 one-room check and second match" do
    defp finish_two_player_match(owner, guest) do
      cat = insert(:category, name: "Clima", language: "pt")

      for text <- ~w(mar casa lata sala),
          do: insert(:word, text: text, category: cat)

      {:ok, room} =
        Games.create_room(Scope.for_player(owner), %{
          name: "Sala Revanche",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      {:ok, :joined} = Games.join_room(Scope.for_player(guest), room.id)
      :ok = Games.start_game(Scope.for_player(owner), room.id)

      {:ok, %{current_player_id: first_id}} =
        Games.get_match_view(Scope.for_player(owner), room.id)

      second_id = Enum.find([owner.id, guest.id], &(&1 != first_id))
      first_scope = Scope.for_player(if(first_id == owner.id, do: owner, else: guest))
      second_scope = Scope.for_player(if(second_id == owner.id, do: owner, else: guest))

      # Score points ("a" is in all 4 words) and wear rope ("z" is in none), then both give up
      :ok = Games.guess(first_scope, room.id, "a")
      :ok = Games.guess(first_scope, room.id, "z")
      :ok = Games.give_up_game(first_scope, room.id)
      :ok = Games.give_up_game(second_scope, room.id)

      room
    end

    test "the room keeps its code through a rematch" do
      owner = insert(:player)
      guest = insert(:player)
      room = finish_two_player_match(owner, guest)
      owner_scope = Scope.for_player(owner)

      assert {:ok, %RoomLobby{code: code_before}} = Games.get_room_lobby(owner_scope, room.id)
      assert code_before == room.code

      assert :ok = Games.restart_game(owner_scope, room.id)

      assert {:ok, %RoomLobby{status: :lobby, code: ^code_before}} =
               Games.get_room_lobby(owner_scope, room.id)

      assert Repo.get!(Forka.Games.Schemas.Game, room.id).code == code_before
      assert Games.find_room_by_code(code_before) == {:ok, room.id}
    end

    test "refuses restart when the owner holds another active room and emits no broadcast" do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      room_a = finish_two_player_match(lia, bruno)
      lia_scope = Scope.for_player(lia)

      {:ok, room_b} = Games.create_room(lia_scope, %{name: "Sala B", max_players: 4})
      :ok = Games.subscribe_to_room_lobby(lia_scope, room_a.id)

      room_b_id = room_b.id
      assert {:error, {:already_seated, ^room_b_id}} = Games.restart_game(lia_scope, room_a.id)
      refute_receive {:room_lobby_updated, _}, 50

      assert {:ok, %RoomLobby{status: :game_over}} = Games.get_room_lobby(lia_scope, room_a.id)
      assert {:ok, %RoomLobby{id: ^room_b_id}} = Games.current_seat(lia_scope)

      # Non-owner still gets :unauthorized (does not leak owner's other room)
      assert {:error, :unauthorized} = Games.restart_game(Scope.for_player(bruno), room_a.id)
    end

    test "drops a non-owner seated in another active room and returns the rest to lobby with reset state" do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      caio = insert(:player, username: "caio")
      cat = insert(:category, name: "Clima", language: "pt")

      for text <- ~w(sol mar lua céu paz luz), do: insert(:word, text: text, category: cat)

      {:ok, room_a} =
        Games.create_room(Scope.for_player(lia), %{
          name: "Sala A",
          max_players: 4,
          word_options: %{language: "pt", category_ids: [cat.id]}
        })

      {:ok, :joined} = Games.join_room(Scope.for_player(bruno), room_a.id)
      {:ok, :joined} = Games.join_room(Scope.for_player(caio), room_a.id)
      fix_match_draw(player_order: [lia.id, bruno.id, caio.id])
      :ok = Games.start_game(Scope.for_player(lia), room_a.id)

      for p <- [lia, bruno, caio], do: :ok = Games.give_up_game(Scope.for_player(p), room_a.id)

      # Bruno joins another active room before Lia restarts room_a
      {:ok, room_b} =
        Games.create_room(Scope.for_player(bruno), %{name: "Sala B", max_players: 4})

      room_a_id = room_a.id
      room_b_id = room_b.id

      assert :ok = Games.restart_game(Scope.for_player(lia), room_a.id)

      assert {:ok, %RoomLobby{status: :lobby}} =
               Games.get_room_lobby(Scope.for_player(lia), room_a.id)

      assert seated_ids(room_a.id) == [lia.id, caio.id]

      # Persisted DB state has scores and ropes reset
      {:ok, persisted} = Repository.get_game_state(room_a.id)
      assert persisted.status == :lobby
      assert map_size(persisted.game_players) == 2
      assert persisted.game_words == %{}

      Enum.each(persisted.game_players, fn {_pos, gp} ->
        assert gp.score == 0
        assert gp.lives == 6
        assert gp.status == :alive
      end)

      # One-seat invariant holds for all three players
      assert {:ok, %RoomLobby{id: ^room_a_id, status: :lobby}} =
               Games.current_seat(Scope.for_player(lia))

      assert {:ok, %RoomLobby{id: ^room_a_id, status: :lobby}} =
               Games.current_seat(Scope.for_player(caio))

      assert {:ok, %RoomLobby{id: ^room_b_id, status: :lobby}} =
               Games.current_seat(Scope.for_player(bruno))
    end

    test "a second Match in the same Room starts, plays guesses, and ends normally with clean state" do
      lia = insert(:player, username: "lia")
      bruno = insert(:player, username: "bruno")
      room = finish_two_player_match(lia, bruno)
      lia_scope = Scope.for_player(lia)
      bruno_scope = Scope.for_player(bruno)

      assert :ok = Games.restart_game(lia_scope, room.id)

      # Start Match 2
      assert :ok = Games.start_game(lia_scope, room.id)
      {:ok, view2} = Games.get_match_view(lia_scope, room.id)
      assert view2.status == :playing
      assert view2.moves == []
      assert view2.total_words == 4

      Enum.each(view2.players, fn player ->
        assert player.score == 0
        assert player.lives == 6
        assert player.status == :alive
      end)

      # Play a guess in Match 2, then finish via give-up
      current_id = view2.current_player_id
      current_scope = if current_id == lia.id, do: lia_scope, else: bruno_scope
      other_scope = if current_id == lia.id, do: bruno_scope, else: lia_scope

      assert :ok = Games.guess(current_scope, room.id, "a")
      assert :ok = Games.give_up_game(current_scope, room.id)
      assert :ok = Games.give_up_game(other_scope, room.id)

      {:ok, ended2} = Games.get_match_view(lia_scope, room.id)
      assert ended2.status == :game_over
      assert ended2.moves != []
    end
  end

  defp assert_seat_kept(owner, room_id, player_ids) do
    assert seated_ids(room_id) == player_ids
    owner_id = owner.id

    assert {:ok, %RoomLobby{owner_id: ^owner_id}} =
             Games.get_room_lobby(Scope.for_player(owner), room_id)

    assert Repository.get_game_status(room_id) == {:ok, :lobby}
    assert {:ok, %RoomLobby{id: ^room_id}} = Games.current_seat(Scope.for_player(owner))
  end

  # Seats in position order, as any signed-in visitor of the room sees them.
  defp seated_ids(game_id) do
    {:ok, %RoomLobby{players: players}} =
      Games.get_room_lobby(Scope.for_player(insert(:player)), game_id)

    Enum.map(players, & &1.id)
  end
end
