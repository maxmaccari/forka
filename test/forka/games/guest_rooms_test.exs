defmodule Forka.Games.GuestRoomsTest do
  use Forka.DataCase, async: false
  use ExUnitProperties

  import Forka.Factory

  alias Forka.{Games, Repo, Scope}
  alias Forka.Games.GuestName
  alias Forka.Games.Repository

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

  test "a name that differs only by runs of spaces is taken, and the shown name has single spaces" do
    {_, game} = room()
    {id, _} = guest!(game, "Ana Paula")
    other_key = key()

    assert {:error, :guest_name_taken} =
             Games.join_room_as_guest(nil, game.id, other_key, "Ana  Paula")

    assert {:ok, second} = Games.join_room_as_guest(nil, game.id, other_key, "João   Pedro")
    assert {:ok, state} = Repository.get_game_state(game.id)

    names =
      for {_, %{player: %{guest?: true} = p}} <- state.game_players,
          into: %{},
          do: {p.id, p.username}

    assert names == %{id => "Ana Paula", second => "João Pedro"}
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
end
