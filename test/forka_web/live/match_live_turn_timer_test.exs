defmodule ForkaWeb.MatchLiveTurnTimerTest do
  use ForkaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  import Forka.TestHelpers,
    only: [
      fix_match_draw: 1,
      set_games_clock: 1,
      advance_games_clock: 1,
      expire_turn!: 1,
      track_seated!: 2
    ]

  alias Forka.Games
  alias Forka.Games.GameServer
  alias Forka.Scope

  @warning "Sua vez acaba em 10 segundos ou menos."

  setup do
    set_games_clock(~U[2030-01-01 12:00:00Z])
    :ok
  end

  # guarda-chuva first, bruno (the guest) on turn first. "Z" misses.
  defp start_room(turn_seconds) do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Clima", language: "pt")

    for text <- ~w(guarda-chuva vento nuvem trovão),
        do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        turn_seconds: turn_seconds,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    _screens = track_seated!(game.id, [guest.id, owner.id])

    fix_match_draw(
      player_order: [guest.id, owner.id],
      word_order: ["guarda-chuva", "vento", "nuvem", "trovão"]
    )

    :ok = Games.start_game(Scope.for_player(owner), game.id)

    on_exit(fn ->
      if pid = GameServer.whereis(game.id),
        do: DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
    end)

    %{game: game, owner: owner, guest: guest}
  end

  defp open_match(conn, player, game) do
    {:ok, lv, _html} = conn |> log_in_player(player) |> live(~p"/rooms/#{game.id}/match")
    _ = render_async(lv)
    lv
  end

  # The countdown ticks once a second; a test delivers the tick itself after moving the clock.
  defp tick(lv) do
    send(lv.pid, :countdown_tick)
    render(lv)
  end

  defp status(lv) do
    lv
    |> element("#match-turn-timer-status")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.trim()
  end

  test "both players see the same countdown from the room's deadline", %{conn: conn} do
    %{game: game, owner: owner, guest: guest} = start_room(30)
    guest_lv = open_match(conn, guest, game)
    owner_lv = open_match(conn, owner, game)

    for lv <- [guest_lv, owner_lv] do
      assert has_element?(
               lv,
               ~s|#match-turn-timer[role="timer"][aria-label="Tempo da jogada: 30 segundos"][data-warning="false"]|,
               "0:30"
             )
    end
  end

  test "the warning is announced once, from ten seconds, to the player on turn only", %{
    conn: conn
  } do
    %{game: game, owner: owner, guest: guest} = start_room(30)
    guest_lv = open_match(conn, guest, game)
    owner_lv = open_match(conn, owner, game)

    advance_games_clock(19)
    tick(guest_lv)
    tick(owner_lv)
    assert has_element?(guest_lv, ~s|#match-turn-timer[data-warning="false"]|, "0:11")
    assert status(guest_lv) == ""

    advance_games_clock(1)
    tick(guest_lv)
    tick(owner_lv)
    assert has_element?(guest_lv, ~s|#match-turn-timer[data-warning="true"]|, "0:10")
    assert has_element?(owner_lv, ~s|#match-turn-timer[data-warning="true"]|, "0:10")
    assert status(guest_lv) == @warning
    assert status(owner_lv) == ""

    advance_games_clock(1)
    tick(guest_lv)
    assert has_element?(guest_lv, "#match-turn-timer", "0:09")
    assert status(guest_lv) == @warning
  end

  test "a screen opened inside the warning window announces it on its first tick", %{conn: conn} do
    %{game: game, guest: guest} = start_room(30)
    advance_games_clock(21)

    guest_lv = open_match(conn, guest, game)
    assert has_element?(guest_lv, "#match-turn-timer", "0:09")
    assert status(guest_lv) == ""

    tick(guest_lv)
    assert status(guest_lv) == @warning
  end

  test "a guess in time starts a new countdown for the next turn", %{conn: conn} do
    %{game: game, owner: owner, guest: guest} = start_room(30)
    guest_lv = open_match(conn, guest, game)
    owner_lv = open_match(conn, owner, game)

    advance_games_clock(20)
    guest_lv |> element(~s|#match-keyboard button[data-letter="Z"]|) |> render_click()

    assert has_element?(owner_lv, "#match-turn-heading", "Sua vez, lia!")
    assert has_element?(owner_lv, ~s|#match-turn-timer[data-warning="false"]|, "0:30")
    assert has_element?(guest_lv, "#match-turn-timer", "0:30")
  end

  test "a letter clicked after the deadline is refused and the turn passes", %{conn: conn} do
    %{game: game, guest: guest} = start_room(30)
    guest_lv = open_match(conn, guest, game)

    set_games_clock(~U[2030-01-01 12:00:31Z])
    guest_lv |> element(~s|#match-keyboard button[data-letter="A"]|) |> render_click()

    assert has_element?(guest_lv, "#match-turn-heading", "Vez de lia")
    assert has_element?(guest_lv, "#match-turn-timer", "0:30")
  end

  test "opening the match again gives no extra time", %{conn: conn} do
    %{game: game, owner: owner, guest: guest} = start_room(30)
    _guest_lv = open_match(conn, guest, game)

    advance_games_clock(20)
    owner_lv = open_match(conn, owner, game)

    assert has_element?(owner_lv, "#match-turn-timer", "0:10")
  end

  test "a room with no limit shows no countdown", %{conn: conn} do
    %{game: game, guest: guest} = start_room(nil)
    guest_lv = open_match(conn, guest, game)

    assert has_element?(guest_lv, "#match-turn-heading", "Sua vez, bruno!")
    refute has_element?(guest_lv, "#match-turn-timer")
  end

  test "a screen whose room stopped catches up when its countdown reaches zero", %{conn: conn} do
    %{game: game, owner: owner, guest: guest} = start_room(30)
    guest_lv = open_match(conn, guest, game)
    owner_lv = open_match(conn, owner, game)

    pid = GameServer.whereis(game.id)
    ref = Process.monitor(pid)
    :ok = DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}

    set_games_clock(~U[2030-01-01 12:00:31Z])
    tick(guest_lv)
    assert has_element?(guest_lv, "#match-turn-timer", "0:00")

    _ = render_async(guest_lv)
    assert has_element?(guest_lv, "#match-turn-heading", "Vez de lia")
    assert has_element?(guest_lv, "#match-turn-timer", "0:30")
    assert has_element?(owner_lv, "#match-turn-heading", "Sua vez, lia!")
  end

  test "a paused room clears every countdown and an open screen does not restart it", %{
    conn: conn
  } do
    %{game: game, guest: guest} = start_room(90)
    guest_lv = open_match(conn, guest, game)
    for _miss <- 1..19, do: expire_turn!(game.id)

    pid = GameServer.whereis(game.id)
    ref = Process.monitor(pid)
    deadline = :sys.get_state(pid).turn_deadline_at
    set_games_clock(deadline)
    send(pid, {:turn_deadline, deadline})
    assert_receive {:DOWN, ^ref, :process, ^pid, :normal}

    refute has_element?(guest_lv, "#match-turn-timer")
    advance_games_clock(120)
    tick(guest_lv)
    refute has_element?(guest_lv, "#match-turn-timer")
    assert GameServer.whereis(game.id) == nil
  end

  test "when time runs out both players see the turn pass with no rope lost", %{conn: conn} do
    %{game: game, owner: owner, guest: guest} = start_room(30)
    guest_lv = open_match(conn, guest, game)
    owner_lv = open_match(conn, owner, game)

    expire_turn!(game.id)

    assert has_element?(owner_lv, "#match-turn-heading", "Sua vez, lia!")
    assert has_element?(guest_lv, "#match-turn-heading", "Vez de lia")

    assert has_element?(
             guest_lv,
             "#match-turn-timeout-notice",
             "Você ficou sem tempo e perdeu a vez."
           )

    assert has_element?(
             owner_lv,
             "#match-turn-timeout-notice",
             "bruno ficou sem tempo e perdeu a vez."
           )

    assert has_element?(guest_lv, "#match-viewer-rope", "6 de 6")
    assert has_element?(owner_lv, "#match-turn-timer", "0:30")

    owner_lv |> element(~s|#match-keyboard button[data-letter="Z"]|) |> render_click()
    refute has_element?(owner_lv, "#match-turn-timeout-notice")
    refute has_element?(guest_lv, "#match-turn-timeout-notice")
  end

  test "a screen opened after a missed turn shows the notice until the next move", %{conn: conn} do
    %{game: game, owner: owner, guest: guest} = start_room(30)
    expire_turn!(game.id)

    guest_lv = open_match(conn, guest, game)
    owner_lv = open_match(conn, owner, game)

    assert has_element?(
             guest_lv,
             "#match-turn-timeout-notice",
             "Você ficou sem tempo e perdeu a vez."
           )

    assert has_element?(
             owner_lv,
             "#match-turn-timeout-notice",
             "bruno ficou sem tempo e perdeu a vez."
           )

    owner_lv |> element(~s|#match-keyboard button[data-letter="Z"]|) |> render_click()

    refute has_element?(owner_lv, "#match-turn-timeout-notice")
    refute has_element?(guest_lv, "#match-turn-timeout-notice")
    refute has_element?(open_match(conn, guest, game), "#match-turn-timeout-notice")
  end
end
