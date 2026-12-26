defmodule ForkaWeb.E2E.RoomGuestTest do
  # Runs in Chromium (`mix test.e2e`). `async: false` (shared sandbox): it creates a room, which
  # starts a `Forka.Games.GameServer` outside the test's process tree.
  use ForkaWeb.E2ECase, async: false

  import Forka.TestHelpers, only: [fix_match_draw: 1]

  alias Forka.{Games, Scope}

  @guest String.duplicate("W", 20)
  @room_name String.duplicate("W", 60)
  @words ~w(bolo suco pão mel)
  @connected "[data-phx-main].phx-connected"

  test "guest plays, reloads, and rejoins the rematch", %{conn: conn} = context do
    owner = insert(:player, username: "lia")
    category = insert(:category, name: "Escola", language: "pt")
    for word <- @words, do: insert(:word, text: word, category: category)
    scope = Scope.for_player(owner)

    {:ok, game} =
      Games.create_room(scope, %{
        name: @room_name,
        max_players: 2,
        turn_seconds: nil,
        word_options: %{language: "pt", category_ids: [category.id]}
      })

    invite = ~p"/rooms/#{game.id}/join"
    room = ~p"/rooms/#{game.id}"
    match = ~p"/rooms/#{game.id}/match"
    desktop = conn |> log_in(owner) |> visit(room) |> assert_has(@connected)

    phone =
      context
      |> second_session(%{
        browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
      })
      |> visit(invite)
      |> assert_has(@connected)
      |> click("#invite-guest-link")
      |> assert_has("#guest-name:focus")
      |> fill_in("Como a turma vai te chamar?", with: "LIA")
      |> click_button("#guest-join-submit", "Entrar na sala")
      |> assert_has("#guest-name-feedback", text: "Esse nome já está em uso nesta sala.")
      |> assert_has("#guest-name:focus")
      |> fill_in("Como a turma vai te chamar?", with: @guest)
      |> assert_phone_fit("guest-join", "#guest-join-form")
      |> click_button("#guest-join-submit", "Entrar na sala")
      |> assert_path(room)
      |> assert_has(@connected)

    {:ok, %{players: players}} = Games.get_room_lobby(scope, game.id)
    %{id: guest_id} = Enum.find(players, &(&1.username == @guest))
    row = "#room-lobby-player-#{guest_id}"
    desktop = assert_has(desktop, row, text: @guest)
    phone = phone |> assert_has(row, text: @guest) |> assert_phone_fit("lobby-guest", row)
    :ok = fix_match_draw(player_order: [guest_id, owner.id], word_order: @words)
    desktop = click_button(desktop, "#start-match-button", "Começar partida")
    desktop = enter_match(desktop, match)
    phone = enter_match(phone, match)

    score = "#match-player-score-#{guest_id}"
    phone = phone |> play_letters(~w(O)) |> assert_has(score, text: "20 pts")
    desktop = assert_has(desktop, score, text: "20 pts")

    phone =
      phone
      |> visit(match)
      |> assert_has(@connected)
      |> assert_has("#match-player-#{guest_id}[aria-current='true']", text: @guest)
      |> assert_has(score, text: "20 pts")
      |> assert_phone_fit("guest-match", "#match-stage")
      |> change_choices_and_reload(match)

    phone =
      phone
      |> play_letters(~w(B L))
      |> assert_phone_fit("guest-completion", "#match-word-complete-stage")

    {phone, desktop} = continue_word(phone, desktop, 2)
    {desktop, phone} = close_word(desktop, phone, ~w(S U C O), 3)
    {phone, desktop} = close_word(phone, desktop, ~w(P A O), 4)
    desktop = play_letters(desktop, ~w(M E L))

    desktop =
      desktop
      |> assert_has("#word-complete-continue-button", text: "Ver placar final")
      |> click_button("#word-complete-continue-button", "Ver placar final")

    standing = "#results-standing-#{guest_id}"
    desktop = desktop |> assert_has("#match-results") |> assert_has(standing, text: @guest)

    phone =
      phone
      |> assert_has("#match-results")
      |> assert_has(standing, text: @guest)
      |> assert_has(standing, text: "140")
      |> assert_phone_fit("guest-results", "#match-results")

    desktop = click_button(desktop, "#results-rematch-button", "Jogar de novo")

    for session <- [desktop, phone] do
      session
      |> assert_path(room)
      |> assert_has(@connected)
      |> assert_has(row, text: @guest)
    end
  end

  defp enter_match(session, path) do
    session
    |> assert_path(path)
    |> assert_has(@connected)
    |> assert_has("#match-draw-stage")
    |> click_button("#draw-continue-button", "Bora jogar!")
    |> assert_has("#match-word-progress", text: "Palavra 1 de 4")
  end

  # MAX-37, MAX-108: a guest's choices live in the browser and survive a reload.
  defp change_choices_and_reload(session, match) do
    session
    |> click("#match-menu-button")
    |> click("#match-animations-switch")
    |> assert_has("#match-animations-switch[aria-checked='false']")
    |> click("#match-sound-switch")
    |> assert_has("#match-sound-switch[aria-checked='true']")
    |> visit(match)
    |> assert_has(@connected)
    |> click("#match-menu-button")
    |> assert_has("#match-animations-switch[aria-checked='false']")
    |> assert_has("#match-sound-switch[aria-checked='true']")
    |> click("#match-menu-sheet-close")
    |> refute_has("#match-menu-sheet")
  end

  defp play_letters(session, letters) do
    Enum.reduce(letters, session, fn letter, current ->
      selector = ~s|#match-keyboard button[data-letter="#{letter}"]|

      current
      |> assert_has(~s|section#match-keyboard[data-disabled="false"]|)
      |> click(selector)
      |> assert_has("#{selector}[aria-label*='certa'], #match-word-complete-stage")
    end)
  end

  defp close_word(actor, other, letters, next_number) do
    actor |> play_letters(letters) |> continue_word(other, next_number)
  end

  # Both players see the completion sheet; each closes their own.
  defp continue_word(actor, other, next_number) do
    {next_word(actor, next_number), next_word(other, next_number)}
  end

  defp next_word(session, number) do
    session
    |> assert_has("#match-word-complete-stage")
    |> click_button("#word-complete-continue-button", "Próxima palavra")
    |> assert_has("#match-word-progress", text: "Palavra #{number} de 4")
  end

  defp assert_phone_fit(session, screen, anchor) do
    session = assert_has(session, anchor)

    try do
      for theme <- ["light", "dark"], width <- [320, 375] do
        resize_phone(session, width)
        theme_script = "() => document.documentElement.dataset.theme = '#{theme}'"

        evaluate(session, theme_script, [is_function: true], fn updated ->
          assert updated == theme
        end)

        evaluate(session, overflow_probe(), [is_function: true], fn report ->
          assert report["width"] == width
          assert report["count"] > 0
          assert report["scroll"] <= width, "#{screen} #{theme} scrolls at #{width}px"

          assert report["clipped"] == [],
                 "#{screen} #{theme} clips at #{width}px: #{inspect(report["clipped"])}"
        end)

        if width == 375 and screen in ["guest-join", "lobby-guest"] do
          capture_guest_phone(session, screen, theme)
        end
      end
    after
      resize_phone(session, 375)

      evaluate(
        session,
        "() => delete document.documentElement.dataset.theme",
        [is_function: true],
        fn _ -> :ok end
      )
    end

    session
  end

  defp resize_phone(session, width) do
    unwrap(session, fn %{page_id: page_id} ->
      response =
        PlaywrightEx.send(
          %{
            guid: page_id,
            method: :set_viewport_size,
            params: %{viewportSize: %{width: width, height: 812}}
          },
          timeout: 5_000
        )

      refute match?(%{error: _}, response)
    end)
  end

  defp overflow_probe do
    """
    async () => {
      await document.fonts.ready;
      await new Promise(requestAnimationFrame);
      const root = document.documentElement;
      const candidates = document.querySelectorAll("main *, #match-shell *, [aria-modal=true] *, [aria-modal=true]");
      const clipped = Array.from(candidates).filter((el) => {
        if (!(el instanceof HTMLElement) || !el.checkVisibility({checkVisibilityCSS: true}) ||
            el.clientWidth <= 1 || el.matches("input, textarea") ||
            el.closest("[aria-hidden=true], [inert], .sr-only")) return false;
        const clips = ["hidden", "clip"].includes(getComputedStyle(el).overflowX);
        const sheetPanel = el.id.endsWith("-container") && el.closest("[aria-modal=true]");
        return (clips || sheetPanel) && el.scrollWidth > el.clientWidth;
      }).map((el) => `${el.id || el.tagName.toLowerCase()} ${el.scrollWidth}>${el.clientWidth}`);
      return {width: screen.width, scroll: root.scrollWidth, count: candidates.length, clipped};
    }
    """
  end

  defp capture_guest_phone(session, screen, theme) do
    if System.get_env("MAX26_SCREENSHOTS") == "1" do
      dir = Path.expand("docs/tmp/screens")
      File.mkdir_p!(dir)
      path = Path.join(dir, "max26-#{screen}-375-#{theme}.png")

      unwrap(session, fn %{page_id: page_id} ->
        {:ok, png} = PlaywrightEx.Page.screenshot(page_id, full_page: true, timeout: 10_000)
        File.write!(path, Base.decode64!(png))
      end)
    end
  end
end
