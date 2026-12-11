defmodule Forka.Games.GuestRoomsTest do
  use Forka.DataCase, async: false
  use ExUnitProperties

  import Forka.Factory

  alias Forka.{Games, Repo, Scope}
  alias Forka.Games.{GameServer, Repository}
  alias Forka.Games.GuestName

  @moduletag :capture_log

  defp room(attrs \\ %{}) do
    {username, attrs} = Map.pop(attrs, :owner_name, "lia")
    player = insert(:player, username: username)

    {:ok, game} =
      Games.create_room(
        Scope.for_player(player),
        Map.merge(%{name: "Palavras", max_players: 4}, attrs)
      )

    {Scope.for_player(player), game}
  end

  defp key, do: :crypto.strong_rand_bytes(32)

  defp guest!(game, name, browser_key \\ key()) do
    {:ok, guest_id} = Games.join_room_as_guest(nil, game.id, browser_key, name)
    {guest_id, browser_key}
  end

  test "invite admission persists one guest and no account" do
    {%Scope{player: owner}, game} = room(%{max_players: 2})
    players = Repo.aggregate(Forka.Players.Player, :count)
    tokens = Repo.aggregate(Forka.Players.PlayerToken, :count)
    {id, browser_key} = guest!(game, "  Éva 7  ")
    assert {:ok, ^id} = Games.join_room_as_guest(nil, game.id, browser_key, "New Name")
    assert {:error, :maximum_players} = Games.join_room_as_guest(nil, game.id, key(), "João")
    assert {:ok, state} = Repository.get_game_state(game.id)

    assert [{^id, "Éva 7", 0}] =
             for(
               {_, %{player: %{guest?: true} = player} = gp} <- state.game_players,
               do: {player.id, player.username, gp.score}
             )

    assert state.owner.id == owner.id
    assert Repo.aggregate(Forka.Players.Player, :count) == players
    assert Repo.aggregate(Forka.Players.PlayerToken, :count) == tokens
  end

  test "a guest name must be available in that room" do
    {_, game} = room()
    {id, _} = guest!(game, "Éva 7")
    another_key = key()

    assert {:error, :guest_name_taken} =
             Games.join_room_as_guest(nil, game.id, another_key, "e\u0301VA 7")

    assert {:error, :guest_name_taken} =
             Games.join_room_as_guest(nil, game.id, another_key, "LIA")

    for bad <- ["a b!", "ab", String.duplicate("á", 21), "Eva\tSilva", %{}] do
      assert {:error, :invalid_guest_name} =
               Games.join_room_as_guest(nil, game.id, another_key, bad)
    end

    assert {:ok, other} =
             Games.join_room_as_guest(nil, game.id, another_key, String.duplicate("ã", 20))

    assert id != other
    {_, second} = room(%{owner_name: "bia"})
    assert {:ok, second_id} = Games.join_room_as_guest(nil, second.id, key(), "éva 7")
    assert id != second_id
  end

  property "case and canonical encoding preserve the room key" do
    check all pieces <-
                list_of(member_of(["Á", "é", "Ç", "z", "2", " "]), min_length: 3, max_length: 20) do
      original = Enum.join(["Eva" | pieces])

      assert GuestName.key(original) ==
               GuestName.key(String.normalize(String.upcase(original), :nfd))
    end
  end

  test "simultaneous claims for the same name get one seat" do
    {_, game} = room()

    children =
      for name <- ["Eva", "eVA"] do
        browser_key = key()

        Task.async(fn ->
          receive do
            :join -> Games.join_room_as_guest(nil, game.id, browser_key, name)
          end
        end)
      end

    for child <- children, do: send(child.pid, :join)

    assert [{:error, :guest_name_taken}, {:ok, _}] =
             children |> Enum.map(&Task.await/1) |> Enum.sort()

    assert {:ok, state} = Repository.get_game_state(game.id)
    assert map_size(state.game_players) == 2
  end

  test "owner leave ignores the lower guest seat while an account remains" do
    {owner_scope, game} = room()
    {guest_id, _} = guest!(game, "Éva 7")
    account = insert(:player, username: "bia")
    account_id = account.id
    assert {:ok, :joined} = Games.join_room(Scope.for_player(account), game.id)
    assert {:error, :ineligible_owner} = Games.transfer_ownership(owner_scope, game.id, guest_id)

    assert {:error, {:confirmation_required, _}} =
             Games.leave_game(owner_scope, game.id, confirm: {:handoff, guest_id})

    assert :ok = Games.leave_game(owner_scope, game.id, confirm: {:handoff, account_id})
    assert {:ok, %{owner: %{id: ^account_id}}} = Repository.get_game_state(game.id)

    assert :ok =
             Games.leave_game(Scope.for_player(account), game.id, confirm: {:handoff, guest_id})

    assert {:ok, %{owner: %{id: ^guest_id, username: "Éva 7"}}} =
             Repository.get_game_state(game.id)

    assert {:ok, %{owner_username: "Éva 7", player_count: 1}} = Games.get_room_invite(game.id)
  end

  test "account deletion and cold reload promote the guest" do
    {%Scope{player: owner}, game} = room()
    {id, _} = guest!(game, "Éva 7")
    pid = GameServer.whereis(game.id)
    monitor = Process.monitor(pid)
    assert :ok = DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
    assert_receive {:DOWN, ^monitor, :process, ^pid, _}
    Repo.delete!(owner)
    assert {:ok, %{owner_username: "Éva 7", player_count: 1}} = Games.get_room_invite(game.id)

    assert {:ok, %{owner: %{id: ^id, username: "Éva 7", guest?: true}}} =
             Repository.get_game_state(game.id)
  end

  property "owner leave selects the first account or the first guest" do
    alias Forka.Games.Core
    alias Forka.Games.Schemas.Player

    check all guest_flags <- list_of(boolean(), min_length: 1, max_length: 5) do
      owner = %Player{id: Ecto.UUID.generate(), username: "lia"}
      assert {:ok, state} = Core.join_game(Core.new(owner, "Palavras", 6), owner)

      indexed = Enum.with_index(guest_flags, 1)

      {roster, survivors} =
        Enum.reduce(indexed, {state, []}, fn {guest?, pos}, {current, survivors} ->
          id = Ecto.UUID.generate()
          name = "Pessoa #{pos}"

          next =
            if guest? do
              assert {:ok, ^id, updated} =
                       Core.join_guest(current, <<pos::256>>, id, {:ok, name})

              updated
            else
              assert {:ok, updated} = Core.join_game(current, %Player{id: id, username: name})
              updated
            end

          {next, survivors ++ [{guest?, id}]}
        end)

      {_, expected} = Enum.find(survivors, hd(survivors), fn {guest?, _} -> guest? == false end)

      assert {:ok, %{owner: %{id: ^expected}}} =
               Core.leave_game(roster, owner.id, confirm: {:handoff, expected})
    end
  end

  test "the room grant lets a live guest leave and frees their seat" do
    {_owner, game} = room(%{max_players: 2})
    {id, browser_key} = guest!(game, "Éva 7")
    {_, other} = room(%{owner_name: "bia"})
    assert {:error, :not_a_participant} = Games.resolve_room_guest(other.id, browser_key)
    assert {:ok, scope} = Games.resolve_room_guest(game.id, browser_key)
    assert Scope.actor_id(scope) == id
    assert {:ok, %{participant?: true, player_count: 2}} = Games.get_room_lobby(scope, game.id)
    assert {:error, :unauthorized} = Games.get_room_lobby(scope, other.id)
    assert {:error, :unauthorized} = Games.start_game(scope, other.id)
    assert {:error, :unauthorized} = Games.start_game(scope, game.id)
    assert {:error, :unauthorized} = Games.create_room(scope, %{name: "Outra"})
    assert {:error, :unauthorized} = Games.join_room(scope, other.id)
    assert :ok = Games.leave_game(scope, game.id)
    assert {:error, :not_a_participant} = Games.resolve_room_guest(game.id, browser_key)
    assert {:error, :not_a_participant} = Games.get_room_lobby(scope, game.id)
    assert {:error, :not_a_participant} = Games.leave_game(scope, game.id)
    assert {:ok, _new_id} = Games.join_room_as_guest(nil, game.id, key(), "Éva 7")
  end

  test "a promoted guest can change settings and transfer to an account" do
    {owner, game} = room()
    {id, browser_key} = guest!(game, "Éva 7")
    assert {:ok, scope} = Games.resolve_room_guest(game.id, browser_key)
    assert {:error, :unauthorized} = Games.get_room_settings_for_edit(scope, game.id)
    assert :ok = Games.leave_game(owner, game.id)

    assert {:ok, %{settings: %Forka.Games.RoomSettings{}}} =
             Games.get_room_settings_for_edit(scope, game.id)

    assert :ok =
             Games.update_room_settings(scope, game.id, %{name: "Noite"})

    assert {:ok, %{owner_id: ^id, name: "Noite", can_edit_settings?: true}} =
             Games.get_room_lobby(scope, game.id)

    account = insert(:player, username: "bia")
    account_id = account.id
    assert {:ok, :joined} = Games.join_room(Scope.for_player(account), game.id)
    assert :ok = Games.transfer_ownership(scope, game.id, account_id, lobby_only: true)
    assert {:ok, %{owner_id: ^account_id}} = Games.get_room_lobby(scope, game.id)
  end

  test "an archived or deleted room refuses a previously valid browser grant" do
    {_, game} = room()
    {id, browser_key} = guest!(game, "Éva 7")
    assert {:ok, guest} = Games.resolve_room_guest(game.id, browser_key)
    assert Scope.actor_id(guest) == id

    assert :ok = Forka.TestHelpers.archive_idle_room!(game.id)
    assert {:ok, :archived} = Repository.get_game_status(game.id)
    assert {:error, :not_a_participant} = Games.resolve_room_guest(game.id, browser_key)
    assert {:error, :not_a_participant} = Games.get_room_lobby(guest, game.id)

    Repo.delete!(Repo.get!(Forka.Games.Schemas.Game, game.id))
    assert {:error, :not_found} = Repository.get_game_status(game.id)
    assert {:error, :not_a_participant} = Games.resolve_room_guest(game.id, browser_key)
  end
end
