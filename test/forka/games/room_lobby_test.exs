defmodule Forka.Games.RoomLobbyTest do
  use ExUnit.Case, async: true

  alias Forka.Games.Core
  alias Forka.Games.RoomLobby
  alias Forka.Games.Schemas.Word
  alias Forka.Players.Player, as: AuthPlayer
  alias Forka.Scope

  import Forka.TestHelpers

  defp scope_for(games_player) do
    Scope.for_player(%AuthPlayer{id: games_player.id, username: games_player.username})
  end

  describe "from_game_summary/5 and from_payload/2" do
    test "projects a lobby without an owner as ownerless and empty of permissions" do
      viewer = build_games_player("lia")
      {:ok, state} = Core.new(viewer, "Sala", 4) |> Core.join_game(viewer)
      state = %{state | owner: nil}

      lobby =
        RoomLobby.from_game_summary(scope_for(viewer), state.id, Core.to_game_summary(state), [])

      assert lobby.owner_id == nil
      assert lobby.owner_username == ""
      assert lobby.is_owner? == false
      assert lobby.can_edit_settings? == false
      assert lobby.can_transfer_ownership? == false
      assert lobby.participant? == true
      assert lobby.can_leave? == true
    end

    test "projects owner_id, is_owner?, participant?, can_leave?, and empty_seats for owner, player, and outsider" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")
      outsider = build_games_player("caio")

      {:ok, state} =
        Core.new(owner, "Noite de palavras", 6, word_options: [language: "pt", category_ids: []])
        |> Core.join_game(owner)

      {:ok, state} = Core.join_game(state, guest)
      summary = Core.to_game_summary(state)
      payload = RoomLobby.payload(state, ["Música"], 10)

      # Keep payload.players exact shape (no extra keys leaked)
      assert payload.players == [
               %{id: owner.id, username: "lia", guest?: false},
               %{id: guest.id, username: "bruno", guest?: false}
             ]

      for lobby <- [
            RoomLobby.from_game_summary(scope_for(owner), state.id, summary, ["Música"], 10),
            RoomLobby.from_payload(scope_for(owner), payload)
          ] do
        assert lobby.owner_id == owner.id
        assert lobby.is_owner? == true
        assert lobby.participant? == true
        assert lobby.can_edit_settings? == true
        assert lobby.can_leave? == true
        assert lobby.empty_seats == 4
      end

      for lobby <- [
            RoomLobby.from_game_summary(scope_for(guest), state.id, summary, ["Música"], 10),
            RoomLobby.from_payload(scope_for(guest), payload)
          ] do
        assert lobby.owner_id == owner.id
        assert lobby.is_owner? == false
        assert lobby.participant? == true
        assert lobby.can_edit_settings? == false
        assert lobby.can_leave? == true
        assert lobby.empty_seats == 4
      end

      for lobby <- [
            RoomLobby.from_game_summary(scope_for(outsider), state.id, summary, ["Música"], 10),
            RoomLobby.from_payload(scope_for(outsider), payload)
          ] do
        assert lobby.owner_id == owner.id
        assert lobby.is_owner? == false
        assert lobby.participant? == false
        assert lobby.can_edit_settings? == false
        assert lobby.can_leave? == false
        assert lobby.empty_seats == 4
      end
    end

    test "reports zero empty_seats when full and disables leave/edit once playing" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")

      {:ok, state} =
        Core.new(owner, "Sala Cheia", 2, word_options: [language: "pt", category_ids: []])
        |> Core.join_game(owner)

      {:ok, full_state} = Core.join_game(state, guest)
      full_lobby = RoomLobby.from_payload(scope_for(owner), RoomLobby.payload(full_state, [], 4))
      assert full_lobby.empty_seats == 0
      assert full_lobby.can_leave? == true

      words =
        for word <- ~w(samba bossa frevo choro),
            do: Word.new(word, "Música", "Ritmo")

      {:ok, playing_state} =
        full_state
        |> Core.set_words(words)
        |> Core.start_game(owner.id)

      playing_payload = RoomLobby.payload(playing_state, [], nil)
      playing_summary = Core.to_game_summary(playing_state)

      for lobby <- [
            RoomLobby.from_game_summary(scope_for(owner), state.id, playing_summary, [], nil),
            RoomLobby.from_payload(scope_for(owner), playing_payload)
          ] do
        assert lobby.participant? == true
        assert lobby.is_owner? == true
        assert lobby.can_edit_settings? == false
        assert lobby.can_leave? == false
        assert lobby.empty_seats == 0
      end
    end

    test "projects can_transfer_ownership? only for the owner while in lobby" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")
      words = for word <- ~w(samba bossa frevo choro), do: Word.new(word, "Música", "Ritmo")

      {:ok, state} =
        Core.new(owner, "Sala Posse", 4, word_options: [language: "pt", category_ids: []])
        |> Core.join_game(owner)

      {:ok, state} = Core.join_game(state, guest)
      summary = Core.to_game_summary(state)
      payload = RoomLobby.payload(state, [], 4)

      for lobby <- [
            RoomLobby.from_game_summary(scope_for(owner), state.id, summary, [], 4),
            RoomLobby.from_payload(scope_for(owner), payload)
          ] do
        assert lobby.can_transfer_ownership? == true
      end

      for lobby <- [
            RoomLobby.from_game_summary(scope_for(guest), state.id, summary, [], 4),
            RoomLobby.from_payload(scope_for(guest), payload)
          ] do
        assert lobby.can_transfer_ownership? == false
      end

      {:ok, playing} = state |> Core.set_words(words) |> Core.start_game(owner.id)
      playing_summary = Core.to_game_summary(playing)
      playing_payload = RoomLobby.payload(playing, [], nil)

      for lobby <- [
            RoomLobby.from_game_summary(scope_for(owner), state.id, playing_summary, [], nil),
            RoomLobby.from_payload(scope_for(owner), playing_payload)
          ] do
        assert lobby.can_transfer_ownership? == false
      end
    end

    test "tracks has_moves? per match, resetting on rematch" do
      owner = build_games_player("lia")
      guest = build_games_player("bruno")
      words = for word <- ~w(samba bossa frevo choro), do: Word.new(word, "Música", "Ritmo")
      now = DateTime.utc_now()

      {:ok, state} =
        Core.new(owner, "Sala Rematch", 4, word_options: [language: "pt", category_ids: []])
        |> Core.join_game(owner)

      {:ok, state} = Core.join_game(state, guest)

      assert RoomLobby.from_payload(scope_for(owner), RoomLobby.payload(state, [], 4)).has_moves? ==
               false

      {:ok, m1} = state |> Core.set_words(words) |> Core.start_game(owner.id)
      refute has_moves_in_both?(m1, owner)

      {:ok, m1_moved} = Core.guess(m1, owner.id, "s", 1, now)
      assert has_moves_in_both?(m1_moved, owner)

      {:ok, m1_ended} = Core.give_up_game(m1_moved, owner.id)
      {:ok, m1_ended} = Core.give_up_game(m1_ended, guest.id)
      {:ok, lobby2} = Core.restart_game(m1_ended, owner.id, %{}, now)
      {:ok, m2} = lobby2 |> Core.set_words(words) |> Core.start_game(owner.id)
      refute has_moves_in_both?(m2, owner)

      {:ok, m2_moved} = Core.guess(m2, owner.id, "s", 1, now)
      assert has_moves_in_both?(m2_moved, owner)
    end
  end

  defp has_moves_in_both?(state, viewer) do
    from_summary =
      RoomLobby.from_game_summary(scope_for(viewer), state.id, Core.to_game_summary(state), [])

    from_payload = RoomLobby.from_payload(scope_for(viewer), RoomLobby.payload(state, []))
    assert from_summary.has_moves? == from_payload.has_moves?
    from_summary.has_moves?
  end

  describe "code" do
    test "both projections carry the room code" do
      owner = build_games_player("lia")

      {:ok, state} =
        Core.new(owner, "Noite de palavras", 4, word_options: [language: "pt", category_ids: []])
        |> Core.join_game(owner)

      state = %{state | code: "KX742Q"}
      summary = Core.to_game_summary(state)
      payload = RoomLobby.payload(state, [], 10)

      assert payload.code == "KX742Q"
      assert summary.code == "KX742Q"
      assert RoomLobby.from_payload(scope_for(owner), payload).code == "KX742Q"

      assert RoomLobby.from_game_summary(scope_for(owner), state.id, summary, [], 10).code ==
               "KX742Q"
    end
  end

  describe "next_owner/2" do
    test "the owner's next owner is the first other player by seat; members get nil" do
      lia_id = Ecto.UUID.generate()
      bruno = %{id: Ecto.UUID.generate(), username: "bruno", position: 1}
      lia = %{id: lia_id, username: "lia", position: 0}

      owner_view = %RoomLobby{is_owner?: true, players: [lia, bruno]}
      assert RoomLobby.next_owner(owner_view, lia_id) == bruno
      assert RoomLobby.next_owner(%RoomLobby{is_owner?: true, players: [lia]}, lia_id) == nil

      assert RoomLobby.next_owner(%RoomLobby{is_owner?: false, players: [lia, bruno]}, bruno.id) ==
               nil
    end
  end
end
