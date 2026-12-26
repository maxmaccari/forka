defmodule ForkaWeb.MatchLiveOfflineTurnTest do
  # async: false: the room's GameServer runs under the application supervisor, and the tests
  # fix :match_draw and the Games clock.
  use ForkaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  import Forka.TestHelpers,
    only: [
      fix_match_draw: 1,
      set_games_clock: 1,
      advance_games_clock: 1,
      expire_turn!: 1,
      track_seated!: 2,
      await_presence_diff: 2,
      sync_room_presence!: 1
    ]

  alias Forka.Games
  alias Forka.Games.GameServer
  alias Forka.Scope

  @long "bernardinoalberto"
  @words ~w(guarda-chuva vento nuvem trovão chuva neblina)

  setup do
    set_games_clock(~U[2030-01-01 12:00:00Z])
    :ok
  end

  # A "Sem limite" room: bernardinoalberto on turn first, then lia, then caio. Lia and caio
  # count as online from the start. The test process listens to the room's presence.
  defp start_room do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: @long)
    caio = insert(:player, username: "caio")
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- @words, do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        turn_seconds: nil,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    {:ok, :joined} = Games.join_room(Scope.for_player(caio), game.id)
    _screens = track_seated!(game.id, [owner.id, caio.id])
    fix_match_draw(player_order: [guest.id, owner.id, caio.id], word_order: @words)

    :ok = Games.start_game(Scope.for_player(owner), game.id)
    :ok = Games.subscribe_to_match_presence(Scope.for_player(owner), game.id)

    on_exit(fn ->
      if pid = GameServer.whereis(game.id),
        do: DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
    end)

    %{game: game, owner: owner, guest: guest, caio: caio}
  end

  # Opens the match screen and waits until the room server handled its presence change,
  # so every later assertion sees what the server decided and broadcast.
  defp open_match(conn, player, game) do
    {:ok, lv, _html} = conn |> log_in_player(player) |> live(~p"/rooms/#{game.id}/match")
    _ = render_async(lv)
    :ok = await_presence_diff(:joins, player.id)
    :ok = sync_room_presence!(game.id)
    lv
  end

  defp tick(lv) do
    send(lv.pid, :countdown_tick)
    render(lv)
  end

  test "DONE-1: lia and caio see the offline player's countdown and who plays next; at zero lia takes the turn",
       %{conn: conn} do
    %{game: game, owner: owner, guest: guest, caio: caio} = start_room()
    lv = open_match(conn, owner, game)
    caio_lv = open_match(conn, caio, game)

    for screen <- [lv, caio_lv] do
      assert has_element?(screen, ~s|#match-turn-timer[role="timer"]|, "0:30")

      assert has_element?(
               screen,
               "#match-offline-turn-notice",
               "#{@long} caiu da conexão. Se não voltar em 0:30, a vez passa para lia."
             )
    end

    assert has_element?(lv, "#match-turn-heading", "Vez de #{@long}")

    advance_games_clock(12)
    tick(lv)
    assert has_element?(lv, "#match-turn-timer", "0:18")
    assert has_element?(lv, "#match-offline-turn-notice", "Se não voltar em 0:18")

    # expire_turn!/1 returns after the server handled the deadline and broadcast it, so the
    # update is in each screen's mailbox before the next render.
    expire_turn!(game.id)
    assert has_element?(lv, "#match-turn-heading", "Sua vez, lia!")
    assert has_element?(caio_lv, "#match-turn-heading", "Vez de lia")

    for screen <- [lv, caio_lv] do
      assert has_element?(
               screen,
               "#match-turn-timeout-notice",
               "#{@long} estava sem conexão e perdeu a vez."
             )

      refute has_element?(screen, "#match-offline-turn-notice")
      refute has_element?(screen, "#match-turn-timer")
    end

    back_lv = open_match(conn, guest, game)

    assert has_element?(
             back_lv,
             "#match-turn-timeout-notice",
             "Você estava sem conexão e perdeu a vez."
           )
  end

  test "DONE-3: the offline player comes back in time and takes the turn", %{conn: conn} do
    %{game: game, owner: owner, guest: guest} = start_room()
    lv = open_match(conn, owner, game)
    assert has_element?(lv, "#match-offline-turn-notice")

    guest_lv = open_match(conn, guest, game)

    refute has_element?(lv, "#match-offline-turn-notice")
    refute has_element?(lv, "#match-turn-timer")
    assert has_element?(guest_lv, "#match-turn-heading", "Sua vez, #{@long}!")
    refute has_element?(guest_lv, "#match-turn-timer")
  end

  test "draw screen shows the offline countdown chip and notice when the first player drops",
       %{conn: conn} do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: @long)
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- @words, do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        turn_seconds: nil,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    fix_match_draw(player_order: [guest.id, owner.id], word_order: @words)
    :ok = Games.subscribe_to_match_presence(Scope.for_player(owner), game.id)

    on_exit(fn ->
      if pid = GameServer.whereis(game.id),
        do: DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
    end)

    owner_conn = log_in_player(conn, owner)
    guest_conn = log_in_player(build_conn(), guest)
    {:ok, owner_lobby, _} = live(owner_conn, ~p"/rooms/#{game.id}")
    {:ok, guest_lobby, _} = live(guest_conn, ~p"/rooms/#{game.id}")

    {:ok, owner_match, _} =
      owner_lobby
      |> element("#start-match-button")
      |> render_click()
      |> follow_redirect(owner_conn, ~p"/rooms/#{game.id}/match?draw=1")

    {:ok, guest_match, _} =
      follow_redirect(
        {:error,
         {:live_redirect,
          %{
            to: ~p"/rooms/#{game.id}/match?draw=1",
            flash: assert_redirect(guest_lobby, ~p"/rooms/#{game.id}/match?draw=1")
          }}},
        guest_conn
      )

    _ = render_async(owner_match)
    _ = render_async(guest_match)
    :ok = await_presence_diff(:joins, owner.id)
    :ok = await_presence_diff(:joins, guest.id)
    :ok = sync_room_presence!(game.id)

    assert has_element?(owner_match, "#match-draw-stage")
    refute has_element?(owner_match, "#match-turn-timer")
    refute has_element?(owner_match, "#match-offline-turn-notice")

    ref = Process.monitor(guest_match.pid)
    :ok = GenServer.stop(guest_match.pid, :normal)
    assert_receive {:DOWN, ^ref, :process, _, :normal}
    :ok = await_presence_diff(:leaves, guest.id)
    :ok = sync_room_presence!(game.id)

    assert has_element?(owner_match, "#match-draw-stage")
    assert has_element?(owner_match, ~s|#match-turn-timer[role="timer"]|, "0:30")

    assert has_element?(
             owner_match,
             "#match-offline-turn-notice",
             "#{@long} caiu da conexão. Se não voltar em 0:30, a vez passa para lia."
           )

    advance_games_clock(12)
    tick(owner_match)
    assert has_element?(owner_match, "#match-turn-timer", "0:18")
    assert has_element?(owner_match, "#match-offline-turn-notice", "Se não voltar em 0:18")

    expire_turn!(game.id)
    assert has_element?(owner_match, "#match-draw-stage")
    refute has_element?(owner_match, "#match-turn-timer")
    refute has_element?(owner_match, "#match-offline-turn-notice")

    owner_match |> element("#draw-continue-button") |> render_click()
    refute has_element?(owner_match, "#match-draw-stage")
    assert has_element?(owner_match, "#match-turn-heading", "Sua vez, lia!")

    assert has_element?(
             owner_match,
             "#match-turn-timeout-notice",
             "#{@long} estava sem conexão e perdeu a vez."
           )
  end
end
