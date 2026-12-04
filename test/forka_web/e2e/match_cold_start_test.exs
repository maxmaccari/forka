defmodule ForkaWeb.E2E.MatchColdStartTest do
  # Runs in Chromium (`mix test.e2e`). `async: false`: it swaps a room's `GameServer` and
  # overrides the app-wide readiness timeout.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [override_game_server_timeouts: 1]

  alias Forka.Games
  alias Forka.Games.GameServer
  alias Forka.Scope

  # Longer than the Phoenix client's default 10 s join timeout.
  @ready_ms 13_000

  test "a stalled cold start rejoin ends in the timeout flash", %{conn: conn} do
    override_game_server_timeouts(ready_timeout_ms: @ready_ms)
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

    session =
      conn
      |> log_in(guest)
      |> click("#seat-card-return")
      |> assert_has("#match-stage-card")
      |> assert_has("[data-phx-main].phx-connected")

    # The server restarts: the room is cold, its load stalls, and the page rejoins.
    stall_cold_start(game.id)

    session
    |> evaluate("window.liveSocket.disconnect(() => window.liveSocket.connect())")
    |> assert_has("#flash-error", text: "A sala demorou demais", timeout: 17_000)
    |> assert_has("#rooms-live-status", text: "Ao vivo")
  end

  # Replaces the room's process with one that registers as still loading and never answers,
  # so the next open waits out the readiness timeout. It exits once that wait is over.
  defp stall_cold_start(game_id) do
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

        receive do
          {:"$gen_call", _from, :ensure_ready} ->
            Process.send_after(self(), :stop, @ready_ms + 500)

            receive do
              :stop -> :ok
            end
        end
      end)

    assert_receive :stalled
    on_exit(fn -> Process.exit(staller, :kill) end)
  end
end
