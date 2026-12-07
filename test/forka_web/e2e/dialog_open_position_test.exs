defmodule ForkaWeb.E2E.DialogOpenPositionTest do
  # Runs in Chromium (`mix test.e2e`). `async: false`: rooms run under
  # `Forka.GamesSupervisor` and the tests fix `:match_draw`.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]

  alias Forka.Games
  alias Forka.Scope

  @sizes [{1280, 640}, {320, 568}]

  @open_state """
  async (args) => {
    const finite = document.getAnimations().filter(
      (a) => a.effect.getComputedTiming().endTime !== Infinity
    );
    await Promise.all(finite.map((a) => a.finished.catch(() => {})));
    const container = document.querySelector(args.container);
    const heading = document.querySelector(args.heading);
    const rect = heading.getBoundingClientRect();
    return {
      scrollTop: container.scrollTop,
      headingTop: Math.round(rect.top),
      headingBottom: Math.round(rect.bottom),
      viewportHeight: window.innerHeight,
      active: document.activeElement && document.activeElement.id,
      scrollable: container.scrollHeight > container.clientHeight
    };
  }
  """

  for {w, h} <- @sizes do
    @tag browser_context_opts: [viewport: %{width: w, height: h}, is_mobile: w < 400]
    test "word dialog opens at its top with focus, #{w}x#{h}", %{conn: conn} do
      {game, guest} = stage_word_complete()

      conn
      |> log_in(guest)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> click(~s|#match-keyboard button[data-letter="A"]|)
      |> assert_has("#match-word-complete-stage")
      |> assert_has("#match-word-complete-stage-container")
      |> evaluate(
        @open_state,
        [
          is_function: true,
          arg: %{
            container: "#match-word-complete-stage-content",
            heading: "#word-complete-gain"
          }
        ],
        &assert_opens_at_top(&1, "word-complete-continue-button")
      )
      |> press("body", "Enter")
      |> refute_has("#match-word-complete-stage")
    end

    @tag browser_context_opts: [viewport: %{width: w, height: h}, is_mobile: w < 400]
    test "eliminated sheet opens at its top with focus, #{w}x#{h}", %{conn: conn} do
      {game, p2} = stage_elimination()

      conn
      |> log_in(p2)
      |> visit(~p"/rooms/#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_has("#match-viewer-rope", text: "1 de 6")
      |> click(~s|#match-keyboard button[data-letter="N"]|)
      |> assert_has("#match-eliminated-stage")
      |> evaluate(
        @open_state,
        [
          is_function: true,
          arg: %{
            container: "#match-eliminated-stage-content",
            heading: "#eliminated-heading"
          }
        ],
        &assert_opens_at_top(&1, "eliminated-watch-button")
      )
      |> press("body", "Enter")
      |> refute_has("#match-eliminated-stage")
    end
  end

  defp assert_opens_at_top(state, button_id) do
    assert state["scrollTop"] == 0, "dialog opened scrolled down: #{inspect(state)}"
    assert state["headingTop"] >= 0, "top of dialog is above the fold: #{inspect(state)}"
    assert state["headingBottom"] <= state["viewportHeight"], "not in view: #{inspect(state)}"
    assert state["active"] == button_id, "focus is off the button: #{inspect(state)}"
  end

  defp stage_word_complete do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno_da_silva_santos")
    cat = insert(:category, name: "Ciência e tecnologia avançada", language: "pt")

    for text <- ["desenvolvimentista", "vento", "nuvem", "trovão"],
        do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Supercalifragilisticoespialidosoincrivelsala",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    owner_scope = Scope.for_player(owner)
    guest_scope = Scope.for_player(guest)
    {:ok, :joined} = Games.join_room(guest_scope, game.id)

    fix_match_draw(
      player_order: [guest.id, owner.id],
      word_order: ["desenvolvimentista", "vento", "nuvem", "trovão"]
    )

    :ok = Games.start_game(owner_scope, game.id)
    for l <- ~w(d e s n v o l i m t), do: :ok = Games.guess(guest_scope, game.id, l)
    {game, guest}
  end

  defp stage_elimination do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno_da_silva_santos")
    cat = insert(:category, name: "Escola", language: "pt")

    for text <- ["lição", "vento", "nuvem", "trovão"],
        do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Noite de palavras",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    owner_scope = Scope.for_player(owner)
    guest_scope = Scope.for_player(guest)
    {:ok, :joined} = Games.join_room(guest_scope, game.id)

    fix_match_draw(
      player_order: [owner.id, guest.id],
      word_order: ["lição", "vento", "nuvem", "trovão"]
    )

    :ok = Games.start_game(owner_scope, game.id)
    :ok = Games.guess(owner_scope, game.id, "c")
    :ok = Games.guess(owner_scope, game.id, "a")

    ~w(z x b d f g h j k m)
    |> Enum.with_index()
    |> Enum.each(fn {letter, idx} ->
      scope = if rem(idx, 2) == 0, do: owner_scope, else: guest_scope
      :ok = Games.guess(scope, game.id, letter)
    end)

    {game, owner}
  end
end
