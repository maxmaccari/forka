defmodule ForkaWeb.E2E.MatchBoard do
  @moduledoc """
  Browser checks for a match: what each player's browser shows (the board), compared across
  every open browser, and closing a player's page so the room sees them go offline.

  A board is a map: `"progress"`, `"word"` (the spoken word), `"turn"` (id of the player on
  turn), `"keys"` (used keys' labels), `"players"` (`[id, score, tries | "out" | "gave_up"]`
  in seat order), `"timer"` (turn clock text or `nil`), `"timed_out"` (the missed-turn notice
  is on screen) and `"offline"` (ids of cards marked "sem conexão").
  """

  import ExUnit.Assertions
  import PhoenixTest, only: [assert_has: 3]
  import PhoenixTest.Playwright, only: [evaluate: 3]

  alias PhoenixTest.Playwright.Config
  alias PlaywrightEx.Page

  @board_js """
  (() => {
    const text = (el) => (el ? el.textContent.replace(/\\s+/g, " ").trim() : null);
    const cards = [
      ...document.querySelectorAll("#match-players-order > li[id^='match-player-']")
    ];
    const current = cards.find((card) => card.getAttribute("aria-current") === "true");
    return {
      progress: text(document.querySelector("#match-word-progress")),
      word: text(document.querySelector("#match-word-tiles p.sr-only")),
      turn: current ? current.id.replace("match-player-", "") : null,
      keys: [...document.querySelectorAll("#match-keyboard button[aria-label*=',']")].map(
        (key) => key.getAttribute("aria-label")
      ),
      players: cards.map((card) => {
        const id = card.id.replace("match-player-", "");
        const scoreText = text(card.querySelector("[id^='match-player-score-']"));
        const score = Number(scoreText.match(/(\\d+) pts/)[1]);
        const rope = card.querySelector("[data-tries]");
        const away = text(card).includes("Fora desta palavra") ? "out" : "gave_up";
        return [id, score, rope ? Number(rope.dataset.tries) : away];
      }),
      timer: text(document.querySelector("#match-turn-timer")),
      timed_out: document.querySelector("#match-turn-timeout-notice") !== null,
      offline: [...document.querySelectorAll("[id^='match-player-offline-']")].map((el) =>
        el.id.replace("match-player-offline-", "")
      )
    };
  })()
  """

  @doc "Returns the board `session` shows now."
  def read(session) do
    evaluate(session, @board_js, &send(self(), {:match_board, &1}))
    assert_receive {:match_board, board}
    board
  end

  @doc """
  Waits for `selector` (with `assert_has/3` options) in `session`, then asserts its board
  holds every key of `expected`. Returns the session.
  """
  def assert_board(session, {{selector, opts}, expected}) do
    session
    |> assert_has(selector, opts)
    |> evaluate(@board_js, &assert(Map.take(&1, Map.keys(expected)) == expected))
  end

  @doc """
  Waits for `{selector, opts}` in every session of `sessions` (player name => session), then
  asserts every browser shows the same board, and that it holds every key of `expected`.
  Returns the sessions.
  """
  def assert_same(sessions, {selector, opts}, expected \\ %{}) when is_map(sessions) do
    shown =
      Map.new(sessions, fn {name, session} ->
        session = assert_has(session, selector, opts)
        {name, {session, read(session)}}
      end)

    [{first, {_session, board}} | _rest] = Enum.sort_by(shown, &elem(&1, 0))

    for {name, {_session, other}} <- shown do
      assert other == board, "#{name} sees #{inspect(other)}\n#{first} sees #{inspect(board)}"
    end

    assert Map.take(board, Map.keys(expected)) == expected
    Map.new(shown, fn {name, {session, _board}} -> {name, session} end)
  end

  @doc """
  Builds the written part of a board from `{progress, word, turn, players}`, where `players`
  is `[{name, {score, tries | :out | :gave_up}}]` in seat order (names as atoms or strings)
  and `ids` maps each name to its player id.
  """
  def expected({progress, word, turn, players}, ids) do
    %{
      "progress" => progress,
      "word" => "Palavra: " <> word,
      "turn" => ids[turn],
      "players" =>
        Enum.map(players, fn {name, {score, rope}} ->
          [ids[to_string(name)], score, rope_state(rope)]
        end)
    }
  end

  defp rope_state(:out), do: "out"
  defp rope_state(:gave_up), do: "gave_up"
  defp rope_state(tries) when is_integer(tries), do: tries

  @doc """
  Closes the session's page: its LiveView socket ends, so the room sees the player go
  offline. The browser context stays open so Playwright tracing stops cleanly under
  `PW_TRACE=true`.
  """
  def close_browser(session) do
    assert {:ok, _} = Page.close(session.page_id, timeout: Config.global(:timeout))
    :ok
  end
end
