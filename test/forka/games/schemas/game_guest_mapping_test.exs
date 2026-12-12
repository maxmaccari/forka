defmodule Forka.Games.Schemas.GameGuestMappingTest do
  use Forka.DataCase, async: false

  alias Forka.Games
  alias Forka.Games.Repository
  alias Forka.Games.Schemas.Game
  alias Forka.Games.Schemas.GamePlayer
  alias Forka.Games.Schemas.GameWord
  alias Forka.Games.Schemas.Word
  alias Forka.Scope

  @moduletag :capture_log

  test "a guest owner and a guest word finisher survive save and reload" do
    account = insert(:player, username: "lia")

    {:ok, room} =
      Games.create_room(Scope.for_player(account), %{name: "Palavras", max_players: 4})

    {:ok, guest_id} =
      Games.join_room_as_guest(nil, room.id, :crypto.strong_rand_bytes(32), "Éva 7")

    {:ok, state} = Repository.get_game_state(room.id)
    guest = Enum.find_value(state.game_players, fn {_, gp} -> gp.player.guest? && gp.player end)
    assert guest.id == guest_id

    finished = %{GameWord.new(Word.new("bolo", "comida")) | finished_by_id: guest_id}
    open = GameWord.new(Word.new("suco", "bebida"))

    assert {:ok, _saved} =
             Repository.save_game_state(%{
               state
               | owner: guest,
                 game_words: %{0 => finished, 1 => open}
             })

    stored = Repo.get!(Game, room.id)
    assert stored.owner_id == nil
    assert stored.owner_guest_id == guest_id

    words = Repo.all(from w in GameWord, where: w.game_id == ^room.id, order_by: w.position)
    assert [%{finished_by_id: nil, finished_by_guest_id: ^guest_id}, other] = words
    assert other.finished_by_id == nil and other.finished_by_guest_id == nil

    assert {:ok, reloaded} = Repository.get_game_state(room.id)
    assert %{id: ^guest_id, username: "Éva 7", guest?: true} = reloaded.owner
    assert %{finished_by_id: ^guest_id, finished_by_guest_id: nil} = reloaded.game_words[0]
    assert %{finished_by_id: nil} = reloaded.game_words[1]

    guest_seat = Enum.find_value(reloaded.game_players, fn {_, gp} -> gp.guest_id && gp end)
    assert %GamePlayer{player_id: nil, guest_id: ^guest_id, guest_name: "Éva 7"} = guest_seat
  end
end
