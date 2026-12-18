defmodule ForkaWeb.MatchLivePresenceTest do
  # async: false: the room's GameServer runs under the application supervisor, and
  # fix_match_draw/1 sets application env. Kept apart from match_live_test.exs, whose
  # two-view tests sync with render/1 alone; these wait on await_presence_diff/2.
  use ForkaWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Forka.TestHelpers, only: [await_presence_diff: 2, fix_match_draw: 1]

  alias Forka.Games
  alias Forka.Scope

  @words ~w(guarda-chuva vento nuvem trovão)

  # A started match between an account (lia) and a guest (Éva 7) who joined through the
  # guest form, so the guest has a real cookie conn. The test process subscribes to the
  # match's presence to wait for joins and leaves.
  defp guest_match_fixture do
    owner = insert(:player, username: "lia")
    category = insert(:category, name: "Clima", language: "pt")
    for text <- @words, do: insert(:word, text: text, category: category)
    scope = Scope.for_player(owner)

    {:ok, game} =
      Games.create_room(scope, %{
        name: "Noite de palavras",
        max_players: 4,
        turn_seconds: nil,
        word_options: %{language: "pt", category_ids: [category.id]}
      })

    url = ~p"/rooms/#{game.id}/join/guest"

    joined =
      build_conn() |> get(url) |> recycle() |> post(url, %{"guest" => %{"name" => "Éva 7"}})

    assert redirected_to(joined) == ~p"/rooms/#{game.id}"
    {:ok, %{players: players}} = Games.get_room_lobby(scope, game.id)
    %{id: guest_id} = Enum.find(players, &(&1.username == "Éva 7"))
    fix_match_draw(player_order: [guest_id, owner.id], word_order: @words)
    :ok = Games.start_game(scope, game.id)
    :ok = Games.subscribe_to_match_presence(scope, game.id)

    %{
      game_id: game.id,
      owner: owner,
      guest_id: guest_id,
      guest_conn: recycle(joined),
      path: ~p"/rooms/#{game.id}/match"
    }
  end

  defp close_screen(view) do
    pid = view.pid
    ref = Process.monitor(pid)
    :ok = GenServer.stop(pid, :normal)
    assert_receive {:DOWN, ^ref, :process, ^pid, :normal}
  end

  test "DONE-1: a guest who drops shows offline; DONE-2: back, the mark goes and play goes on",
       %{conn: conn} do
    %{game_id: game_id, owner: owner, guest_id: guest_id, guest_conn: guest_conn, path: path} =
      guest_match_fixture()

    mark = "#match-player-offline-#{guest_id}"
    score = "#match-player-score-#{guest_id}"
    right_u = ~s|#match-keyboard button[data-letter="U"][aria-label*="certa"]|
    {:ok, owner_lv, _} = conn |> log_in_player(owner) |> live_loaded(path)
    assert has_element?(owner_lv, mark, "sem conexão")

    {:ok, guest_lv, _} = live_loaded(guest_conn, path)
    :ok = await_presence_diff(:joins, guest_id)
    refute has_element?(owner_lv, mark)

    # A state the reconnect must not reset: the guest hits U (two in guarda-chuva).
    :ok = Games.guess(Scope.for_room_guest(game_id, guest_id), game_id, "u")
    assert has_element?(guest_lv, score, "20 pts")
    assert has_element?(guest_lv, right_u)

    close_screen(guest_lv)
    :ok = await_presence_diff(:leaves, guest_id)
    assert has_element?(owner_lv, mark, "sem conexão")

    # EDGE-1 at the LiveView level: a leave then a join, with no timer in between.
    {:ok, back_lv, _} = live_loaded(guest_conn, path)
    :ok = await_presence_diff(:joins, guest_id)
    refute has_element?(owner_lv, mark)
    assert has_element?(back_lv, "#match-turn-heading", "Sua vez, Éva 7!")
    assert has_element?(back_lv, score, "20 pts")
    assert has_element?(back_lv, right_u)
    assert has_element?(owner_lv, score, "20 pts")
    refute has_element?(back_lv, "#match-player-offline-#{owner.id}")
  end

  test "DONE-3: an account who drops shows offline to the guest; nobody sees it on themselves",
       %{conn: conn} do
    %{owner: owner, guest_id: guest_id, guest_conn: guest_conn, path: path} =
      guest_match_fixture()

    owner_mark = "#match-player-offline-#{owner.id}"
    guest_mark = "#match-player-offline-#{guest_id}"
    {:ok, guest_lv, _} = live_loaded(guest_conn, path)
    {:ok, owner_lv, _} = conn |> log_in_player(owner) |> live_loaded(path)
    :ok = await_presence_diff(:joins, owner.id)

    refute has_element?(guest_lv, owner_mark)
    refute has_element?(guest_lv, guest_mark)
    refute has_element?(owner_lv, owner_mark)
    refute has_element?(owner_lv, guest_mark)

    close_screen(owner_lv)
    :ok = await_presence_diff(:leaves, owner.id)
    assert has_element?(guest_lv, owner_mark, "sem conexão")
    refute has_element?(guest_lv, guest_mark)
  end
end
