defmodule Forka.Games.MatchPresenceTest do
  # async: false: create_room starts a GameServer under the application supervisor.
  use Forka.DataCase, async: false

  import Forka.Factory

  alias Forka.Games
  alias Forka.Games.MatchView
  alias Forka.Games.Presence
  alias Forka.Scope

  setup do
    owner = insert(:player, username: "lia")
    account = Scope.for_player(owner)
    {:ok, game} = Games.create_room(account, %{name: "Palavras", max_players: 4})

    {:ok, guest_id} =
      Games.join_room_as_guest(nil, game.id, :crypto.strong_rand_bytes(32), "Éva 7")

    view = %MatchView{id: game.id, players: [seat(owner.id, "lia"), seat(guest_id, "Éva 7")]}

    %{
      game_id: game.id,
      view: view,
      account_id: owner.id,
      guest_id: guest_id,
      account: account,
      guest: Scope.for_room_guest(game.id, guest_id)
    }
  end

  defp seat(id, name),
    do: %{id: id, username: name, score: 0, lives: 6, status: :alive, offline?: false}

  # Tracks from its own process, as a LiveView does, and stays until told to leave.
  defp track_elsewhere(scope, game_id) do
    test = self()

    pid =
      start_supervised!(
        Supervisor.child_spec(
          {Task,
           fn ->
             send(test, {:tracked, self(), Games.track_match_presence(scope, game_id)})

             receive do
               :leave -> :ok
             end
           end},
          id: make_ref()
        )
      )

    assert_receive {:tracked, ^pid, :ok}
    pid
  end

  test "D-2: the room's presence topic is one per room, shared with the room process", ctx do
    assert Presence.topic(ctx.game_id) == "match_presence:" <> ctx.game_id
  end

  test "DONE-3: a seated guest and a seated account can mark their screen open", ctx do
    assert is_pid(track_elsewhere(ctx.guest, ctx.game_id))
    assert is_pid(track_elsewhere(ctx.account, ctx.game_id))
  end

  test "DR-03: tracking is refused without a seat in the room", ctx do
    outsider = Scope.for_player(insert(:player, username: "caio"))
    other_room = Scope.for_room_guest(Ecto.UUID.generate(), ctx.guest_id)

    assert Games.track_match_presence(outsider, ctx.game_id) == {:error, :not_a_participant}
    assert Games.track_match_presence(other_room, ctx.game_id) == {:error, :unauthorized}
    assert Games.track_match_presence(nil, ctx.game_id) == {:error, :unauthorized}
    assert Games.track_match_presence(ctx.account, "nope") == {:error, :not_found}
  end

  test "tracking the same process twice is accepted", ctx do
    assert Games.track_match_presence(ctx.guest, ctx.game_id) == :ok
    assert Games.track_match_presence(ctx.guest, ctx.game_id) == :ok
  end

  test "DONE-3: a tracked viewer sees the other seat offline until it is tracked too", ctx do
    _guest_screen = track_elsewhere(ctx.guest, ctx.game_id)
    assert Games.offline_players(ctx.guest, ctx.view) == {:ok, MapSet.new([ctx.account_id])}

    _account_screen = track_elsewhere(ctx.account, ctx.game_id)
    assert Games.offline_players(ctx.guest, ctx.view) == {:ok, MapSet.new()}
    assert Games.offline_players(ctx.account, ctx.view) == {:ok, MapSet.new()}
  end

  test "DR-03: a view that lists an outsider does not let the outsider read presence", ctx do
    caio = insert(:player, username: "caio")
    outsider = Scope.for_player(caio)
    forged = %{ctx.view | players: ctx.view.players ++ [seat(caio.id, "caio")]}
    _guest_screen = track_elsewhere(ctx.guest, ctx.game_id)

    assert Games.track_match_presence(outsider, ctx.game_id) == {:error, :not_a_participant}
    assert Games.offline_players(outsider, forged) == {:error, :not_tracked}
    assert Games.offline_players(ctx.account, ctx.view) == {:error, :not_tracked}

    assert Games.offline_players(
             Scope.for_room_guest(Ecto.UUID.generate(), ctx.guest_id),
             ctx.view
           ) ==
             {:error, :unauthorized}

    assert Games.offline_players(nil, ctx.view) == {:error, :unauthorized}
  end

  test "DONE-1: a guest whose screen process ends goes offline, and subscribers hear it",
       ctx do
    guest_id = ctx.guest_id
    assert Games.subscribe_to_match_presence(ctx.account, ctx.game_id) == :ok
    _account_screen = track_elsewhere(ctx.account, ctx.game_id)
    screen = track_elsewhere(ctx.guest, ctx.game_id)

    assert_receive %Phoenix.Socket.Broadcast{
      event: "presence_diff",
      payload: %{joins: %{^guest_id => %{metas: [%{online_at: %DateTime{}}]}}}
    }

    assert Games.offline_players(ctx.account, ctx.view) == {:ok, MapSet.new()}

    ref = Process.monitor(screen)
    send(screen, :leave)
    assert_receive {:DOWN, ^ref, :process, ^screen, :normal}

    assert_receive %Phoenix.Socket.Broadcast{
      event: "presence_diff",
      payload: %{leaves: %{^guest_id => _}}
    }

    assert Games.offline_players(ctx.account, ctx.view) == {:ok, MapSet.new([guest_id])}
  end

  test "DONE-1: an account whose screen process ends goes offline to the guest", ctx do
    account_id = ctx.account_id
    assert Games.subscribe_to_match_presence(ctx.guest, ctx.game_id) == :ok
    _guest_screen = track_elsewhere(ctx.guest, ctx.game_id)
    screen = track_elsewhere(ctx.account, ctx.game_id)
    assert_receive %Phoenix.Socket.Broadcast{payload: %{joins: %{^account_id => _}}}

    ref = Process.monitor(screen)
    send(screen, :leave)
    assert_receive {:DOWN, ^ref, :process, ^screen, :normal}
    assert_receive %Phoenix.Socket.Broadcast{payload: %{leaves: %{^account_id => _}}}

    assert Games.offline_players(ctx.guest, ctx.view) == {:ok, MapSet.new([account_id])}
  end

  test "DR-03: subscribing is refused without a seat in the room", ctx do
    outsider = Scope.for_player(insert(:player, username: "caio"))

    assert Games.subscribe_to_match_presence(outsider, ctx.game_id) ==
             {:error, :not_a_participant}

    assert Games.subscribe_to_match_presence(nil, ctx.game_id) == {:error, :unauthorized}
  end
end
