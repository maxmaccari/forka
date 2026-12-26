defmodule ForkaWeb.E2E.MatchStartDrawLateCookieTest do
  # Forces the order seen in the CI traces: the browser stores __phoenix_flash__ only after
  # the fallback GET /match has left. `pagehide` fires when the next page commits, so its
  # request is always already sent. No timing involved.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]

  alias Forka.Games
  alias Forka.Scope

  @late_cookie """
  () => {
    const d = Object.getOwnPropertyDescriptor(Document.prototype, "cookie");
    Object.defineProperty(document, "cookie", {
      configurable: true,
      get() { return d.get.call(document); },
      set(v) {
        if (v.startsWith("__phoenix_flash__=")) {
          window.addEventListener("pagehide", () => d.set.call(document, v));
        } else { d.set.call(document, v); }
      }
    });
  }
  """

  test "guest sees draw when flash cookie is delayed", %{conn: conn} = context do
    owner = insert(:player, username: "lia")
    guest = insert(:player, username: "bruno")
    cat = insert(:category, name: "Clima", language: "pt")
    words = ~w(vento nuvem sol mar)
    for text <- words, do: insert(:word, text: text, category: cat)

    {:ok, game} =
      Games.create_game(owner.id, %{
        name: "Sala",
        max_players: 4,
        word_options: %{language: "pt", category_ids: [cat.id]}
      })

    {:ok, :joined} = Games.join_room(Scope.for_player(guest), game.id)
    fix_match_draw(player_order: [guest.id, owner.id], word_order: words)

    open = fn session, player ->
      session
      |> log_in(player)
      |> visit(~p"/rooms/#{game.id}")
      |> assert_has("[data-phx-main].phx-connected")
    end

    owner_session = open.(conn, owner)
    guest_session = context |> second_session() |> open.(guest)

    evaluate(guest_session, @late_cookie, [is_function: true], & &1)

    owner_session
    |> click_button("#start-match-button", "Começar partida")
    |> assert_has("#match-draw-stage")

    guest_session
    |> assert_path(~p"/rooms/#{game.id}/match", query_params: %{draw: "1"})
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#match-draw-stage")
  end
end
