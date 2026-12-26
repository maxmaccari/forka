defmodule Forka.Games.EventPersistenceTest do
  use Forka.DataCase, async: true

  alias Forka.Games.Core
  alias Forka.Games.Core.Helpers
  alias Forka.Games.Repository
  alias Forka.Games.Schemas.Event
  alias Forka.Games.Schemas.Game
  alias Forka.Games.Schemas.Word

  @now ~U[2026-01-02 03:04:05Z]
  @long_ago ~N[2020-01-01 00:00:00]
  @words ~w(sol mar lua paz)

  test "AC-01: a guess late in a Match rewrites no saved event" do
    state = started_match() |> play(~w(s o l m a r l u a p))
    saved_before = age_saved_events(state.id)

    after_guess = play(state, ~w(a))

    assert rewritten_or_gone(saved_before) == []
    assert new_event_types(after_guess.id, saved_before) == [:player_guessed, :player_scored]
  end

  test "AC-01: a guess in a rematch rewrites no event of either Match" do
    state = started_match() |> play(~w(s o l m a r l u a p a z))
    assert state.status == :finished

    {:ok, lobby} = Core.restart_game(state, state.owner.id, %{}, @now)
    {:ok, lobby} = Repository.save_game_state(lobby)
    rematch = start(lobby)
    saved_before = age_saved_events(rematch.id)

    after_guess = play(rematch, ~w(s))

    assert rewritten_or_gone(saved_before) == []
    assert new_event_types(after_guess.id, saved_before) == [:player_guessed, :player_scored]
  end

  test "AC-02: every new event is saved once, in order, and a reload shows the same history" do
    started = started_match()
    letters = ~w(s o l m x a)
    saved = play(started, letters)
    {:ok, reloaded} = Repository.get_game_state(saved.id)
    ticks = Enum.map(reloaded.events, & &1.tick)

    assert history(reloaded) == started |> play_unsaved(letters) |> history()
    assert history(reloaded) == history(saved)
    assert ticks == Enum.sort(ticks, :desc)
  end

  test "EDGE-01: a save from a stale state deletes no event it does not know" do
    stale = lobby()
    fresh = join(stale, insert(:player))
    saved_before = age_saved_events(fresh.id)

    saved = join(stale, insert(:player))

    assert rewritten_or_gone(saved_before) == []
    assert new_event_types(saved.id, saved_before) == [:player_joined]
    assert length(saved.events) == map_size(saved_before) + 1
  end

  test "EDGE-02: a reconciled room keeps every saved event and adds the new ones" do
    state = started_match() |> play(~w(s o))
    saved_before = age_saved_events(state.id)
    member = state.game_players[1].player

    # The state it returns has forgotten the saved events: they must stay all the same.
    {:ok, :reconciled, _previous, saved} =
      Repository.reconcile_game_state(state.id, fn loaded, _existing_ids ->
        {:changed, Helpers.push_event(%{loaded | events: []}, :player_left, member)}
      end)

    assert rewritten_or_gone(saved_before) == []
    assert new_event_types(saved.id, saved_before) == [:player_left]
  end

  test "EDGE-03: the back office changeset leaves the events alone" do
    state = started_match()
    game = Game |> Repo.get!(state.id) |> Repo.preload([:game_players, :game_words, :events])

    changeset = Game.update_changeset(game, %{"name" => "Outra sala", "events" => []})

    assert changeset.changes == %{name: "Outra sala"}
  end

  defp lobby do
    {:ok, game} = Repository.insert_game(insert(:player).id, %{name: "Sala", max_players: 4})
    {:ok, state} = Repository.get_game_state(game.id)
    state
  end

  defp join(state, player) do
    {:ok, state} = Core.join_game(state, Repository.get_player(player.id))
    {:ok, saved} = Repository.save_game_state(state)
    saved
  end

  defp started_match, do: lobby() |> join(insert(:player)) |> start()

  defp start(lobby) do
    words = for text <- @words, do: Word.new(text, "Clima", nil, "pt")
    {:ok, state} = lobby |> Core.set_words(words) |> Core.start_game(lobby.owner.id)
    {:ok, saved} = Repository.save_game_state(state)
    saved
  end

  # Whoever has the turn guesses each letter; every guess is saved, as the room process does.
  defp play(state, letters) do
    Enum.reduce(letters, state, fn letter, state ->
      {:ok, state} = Core.guess(state, Core.get_current_player(state).id, letter, @now)
      {:ok, saved} = Repository.save_game_state(state)
      saved
    end)
  end

  defp play_unsaved(state, letters) do
    Enum.reduce(letters, state, fn letter, state ->
      {:ok, state} = Core.guess(state, Core.get_current_player(state).id, letter, @now)
      state
    end)
  end

  # Dates every saved row in the past, so a rewrite shows even within the same second.
  defp age_saved_events(game_id) do
    Repo.update_all(from(e in Event, where: e.game_id == ^game_id), set: [updated_at: @long_ago])
    Map.new(saved_events(game_id), &{&1.id, &1})
  end

  defp saved_events(game_id), do: Repo.all(from(e in Event, where: e.game_id == ^game_id))

  # The tick and type of every saved event whose row is no longer exactly what it was.
  defp rewritten_or_gone(saved_before) do
    for {id, event} <- saved_before, Repo.get(Event, id) != event, do: {event.tick, event.type}
  end

  defp new_event_types(game_id, saved_before) do
    for(e <- saved_events(game_id), not is_map_key(saved_before, e.id), do: e.type) |> Enum.sort()
  end

  # Events of one tick share their second, so their order inside it is not defined. A payload
  # has atom keys until it is loaded: JSON makes both sides the same.
  defp history(state) do
    state.events
    |> Enum.map(&{&1.tick, &1.type, &1.payload |> Jason.encode!() |> Jason.decode!()})
    |> Enum.sort()
  end
end
