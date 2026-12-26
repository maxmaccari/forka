defmodule ForkaWeb.E2E.MatchColdStartTest do
  # Runs in Chromium (`mix test.e2e`). `async: false`: it swaps a room's `GameServer` and
  # overrides the app-wide readiness and call timeouts.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [override_game_server_timeouts: 1]

  alias Forka.Games
  alias Forka.Games.GameServer
  alias Forka.Scope

  # Longer than the Phoenix client's default 10 s join timeout.
  @ready_ms 13_000
  # Readiness answers late, then the next read stalls: together longer than the 20 s join.
  @slow_ready_ms 11_000
  @call_ms 10_000

  test "a stalled cold start ends in the timeout message on the match", %{conn: conn} do
    override_game_server_timeouts(ready_timeout_ms: @ready_ms)
    %{game: game, guest: guest} = started_match()

    session = open_match(conn, guest)
    staller = stall_cold_start(game.id, :silent)
    reconnect(session)

    session
    |> assert_has("#flash-error", text: "A sala demorou demais", timeout: 17_000)
    |> assert_has("#match-load-failed")
    |> refute_has("#client-error:not([hidden])")

    recover(staller)
    click_retry(session, "#match-retry")
    assert_has(session, "#match-stage-card")
  end

  test "partial readiness ends in the timeout message on the match", %{conn: conn} do
    override_game_server_timeouts(ready_timeout_ms: @ready_ms, call_timeout_ms: @call_ms)
    %{game: game, guest: guest} = started_match()

    session = open_match(conn, guest)
    staller = stall_cold_start(game.id, :answers_readiness)
    reconnect(session)

    session
    |> assert_has("#match-loading")
    |> assert_has("#flash-error", text: "A sala demorou demais", timeout: 30_000)
    |> assert_has("#match-load-failed")
    |> refute_has("#client-error:not([hidden])")

    recover(staller)
    click_retry(session, "#match-retry")
    assert_has(session, "#match-stage-card")
  end

  test "a stalled seat read ends in the timeout message on the directory", %{conn: conn} do
    override_game_server_timeouts(ready_timeout_ms: @ready_ms)
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")

    {:ok, game} = Games.create_room(Scope.for_player(owner), %{name: "Sala fria", max_players: 4})
    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)

    session = conn |> log_in(guest) |> assert_has("#seat-card-room", text: "Sala fria")
    session = assert_has(session, "[data-phx-main].phx-connected")
    staller = stall_cold_start(game.id, :silent)
    reconnect(session)

    session
    |> assert_has("#rooms-live-status", text: "Ao vivo")
    |> assert_has("#seat-loading")
    |> assert_has("#flash-error", text: "A sala demorou demais", timeout: 17_000)
    |> assert_has("#seat-read-failed")
    |> assert_has("#create-room-desktop")
    |> refute_has("#client-error:not([hidden])")

    recover(staller)
    click_retry(session, "#seat-retry")
    assert_has(session, "#seat-card-room", text: "Sala fria")
  end

  defp started_match do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Clima", language: "pt")
    for text <- ~w(vento nuvem trovão chuva), do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_room(Scope.for_player(owner), %{
        name: "Sala fria",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    :ok = Games.start_game(Scope.for_player(owner), game.id)
    %{game: game, guest: guest}
  end

  defp open_match(conn, guest) do
    conn
    |> log_in(guest)
    |> click("#seat-card-return")
    |> assert_has("#match-draw-stage")
    |> click_button("#draw-continue-button", "Bora jogar!")
    |> assert_has("#match-stage-card")
    |> assert_has("[data-phx-main].phx-connected")
  end

  defp reconnect(session),
    do: evaluate(session, "window.liveSocket.disconnect(() => window.liveSocket.connect())")

  defp click_retry(session, selector) do
    session
    |> assert_has(selector)
    |> click(selector)
  end

  # The stalled process goes away, so a retry cold-starts the real room.
  defp recover(staller) do
    ref = Process.monitor(staller)
    Process.exit(staller, :kill)
    assert_receive {:DOWN, ^ref, :process, ^staller, _reason}

    for {_, partition, :worker, _} <- Supervisor.which_children(Forka.Games.Registry),
        do: :sys.get_state(partition)
  end

  # Replaces the room's process with one that registers as still loading, so the next open
  # waits on it. `:silent` never answers readiness; `:answers_readiness` answers it late and
  # then never answers a read.
  defp stall_cold_start(game_id, mode) do
    pid = GameServer.whereis(game_id)
    ref = Process.monitor(pid)
    :ok = DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}

    for {_, partition, :worker, _} <- Supervisor.which_children(Forka.Games.Registry),
        do: :sys.get_state(partition)

    test = self()

    staller =
      spawn(fn ->
        {:ok, _} = Registry.register(Forka.Games.Registry, game_id, :loading)
        send(test, :stalled)
        stall(mode)
      end)

    assert_receive :stalled
    on_exit(fn -> Process.exit(staller, :kill) end)
    staller
  end

  defp stall(mode) do
    receive do
      {:"$gen_call", from, :ensure_ready} when mode == :answers_readiness ->
        Process.send_after(self(), {:ready, from}, @slow_ready_ms)
        stall(mode)

      {:ready, from} ->
        GenServer.reply(from, :ok)
        stall(mode)

      {:"$gen_call", _from, _request} ->
        stall(mode)
    end
  end
end
