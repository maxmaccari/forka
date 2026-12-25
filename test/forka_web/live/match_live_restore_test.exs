defmodule ForkaWeb.MatchLiveRestoreTest do
  use ForkaWeb.ConnCase

  import Phoenix.LiveViewTest
  import Forka.TestHelpers, only: [fix_match_draw: 1]

  alias Forka.Games
  alias Forka.Games.GameServer
  alias Forka.Scope

  @words ~w(casa vento nuvem trovão sol mar)

  # "casa" with only "s" missing, on bruno's turn. Everyone missed three times (3 of 6);
  # lia also found "a" and "c", caio found no letter.
  defp one_letter_from_complete do
    [lia, bruno, caio] = for name <- ~w(lia bruno caio), do: insert(:player, username: name)
    cat = insert(:category, name: "Lugares", language: "pt")
    for text <- @words, do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(lia.id, %{
        name: "Sala Volta",
        max_players: 3,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    for player <- [bruno, caio],
        do: {:ok, :joined} = Games.join_room(Scope.for_player(player), game.id)

    fix_match_draw(player_order: [bruno.id, lia.id, caio.id], word_order: @words)
    :ok = Games.start_game(Scope.for_player(lia), game.id)

    guesses =
      [{bruno, "z"}, {lia, "x"}, {caio, "w"}, {bruno, "k"}, {lia, "y"}, {caio, "j"}] ++
        [{bruno, "v"}, {lia, "a"}, {lia, "c"}, {lia, "q"}, {caio, "u"}]

    for {player, letter} <- guesses,
        do: :ok = Games.guess(Scope.for_player(player), game.id, letter)

    %{game: game, lia: lia, bruno: bruno, caio: caio}
  end

  defp open_match(player, game) do
    {:ok, lv, _html} =
      build_conn() |> log_in_player(player) |> live_loaded(~p"/rooms/#{game.id}/match")

    lv
  end

  defp stop_room(game) do
    pid = GameServer.whereis(game.id)
    ref = Process.monitor(pid)
    :ok = DynamicSupervisor.terminate_child(Forka.GamesSupervisor, pid)
    assert_receive {:DOWN, ^ref, :process, ^pid, _reason}
  end

  test "only the player who got tries back is told, and every screen shows the new ropes" do
    %{game: game, lia: lia, bruno: bruno, caio: caio} = one_letter_from_complete()
    screens = Map.new([lia, bruno, caio], &{&1.username, open_match(&1, game)})

    screens["bruno"] |> element(~s|#match-keyboard button[data-letter="S"]|) |> render_click()

    for {_name, lv} <- screens do
      _ = render(lv)
      assert has_element?(lv, "#match-word-complete-stage")
      assert has_element?(lv, ~s|#match-player-rope-md-#{lia.id}[data-tries="5"]|)
      assert has_element?(lv, ~s|#match-player-rope-md-#{bruno.id}[data-tries="6"]|)
      assert has_element?(lv, ~s|#match-player-rope-md-#{caio.id}[data-tries="3"]|)
    end

    sentence = "Você recuperou 2 tentativas."
    assert has_element?(screens["lia"], "#word-complete-tries-restored", sentence)
    assert has_element?(screens["lia"], "#match-word-complete-status", sentence)

    for name <- ["bruno", "caio"] do
      refute has_element?(screens[name], "#word-complete-tries-restored")
      refute render(screens[name]) =~ "recuperou"
    end
  end

  test "a reload or a restarted room does not give the tries again" do
    %{game: game, lia: lia, bruno: bruno} = one_letter_from_complete()
    :ok = Games.guess(Scope.for_player(bruno), game.id, "s")

    reloaded = open_match(lia, game)
    refute has_element?(reloaded, "#match-word-complete-stage")
    assert has_element?(reloaded, "#match-viewer-rope", "5 de 6")

    # lia opens word 2 and misses, so a second restore would show on that rope
    :ok = Games.guess(Scope.for_player(lia), game.id, "z")
    stop_room(game)

    after_restart = open_match(lia, game)
    refute has_element?(after_restart, "#match-word-complete-stage")
    assert has_element?(after_restart, "#match-word-progress", "Palavra 2 de 6")
    assert has_element?(after_restart, "#match-viewer-rope", "4 de 6")
  end
end
