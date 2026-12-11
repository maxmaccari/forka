defmodule ForkaWeb.E2E.RoomCodeTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox) because it
  # creates rooms, which start `Forka.Games.GameServer` children under
  # `Forka.GamesSupervisor` and broadcast on "game_list".
  use ForkaWeb.E2ECase, async: false

  import ForkaWeb.E2E.NoSideScroll

  alias Forka.Games
  alias Forka.Scope
  alias PhoenixTest.Playwright.Config

  test "lobby shows the room code and copies it", %{conn: conn} do
    owner = insert(:player, username: "lia")

    {:ok, room} =
      Games.create_room(Scope.for_player(owner), %{name: "Noite de palavras", max_players: 4})

    conn
    |> grant_clipboard_permissions()
    |> log_in(owner)
    |> visit(~p"/rooms/#{room.id}")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#room-code", text: room.code, exact: true)
    |> click_button("#copy-room-code", "Copiar código")
    |> assert_has("#copy-invite-status", text: "Código copiado! Passe para a turma.")
    |> evaluate(
      "() => navigator.clipboard.readText()",
      [is_function: true],
      &assert(&1 == room.code)
    )
  end

  test "a failed code copy shows the danger tone", %{conn: conn} do
    owner = insert(:player, username: "lia")

    {:ok, room} =
      Games.create_room(Scope.for_player(owner), %{name: "Noite de palavras", max_players: 4})

    failed = "Não foi possível copiar o código."

    conn
    |> grant_clipboard_permissions()
    |> log_in(owner)
    |> visit(~p"/rooms/#{room.id}")
    |> assert_has("[data-phx-main].phx-connected")
    |> evaluate("navigator.clipboard.writeText = () => Promise.reject(new Error('denied'))")
    |> click_button("#copy-room-code", "Copiar código")
    |> assert_has("#copy-invite-status.text-danger-ink", text: failed)
    |> refute_has("#copy-invite-status.text-success-ink")
    |> evaluate("delete navigator.clipboard.writeText")
    |> click_button("#copy-room-code", "Copiar código")
    |> assert_has("#copy-invite-status.text-success-ink", text: "Código copiado!")
    |> refute_has("#copy-invite-status.text-danger-ink")
    |> evaluate("Object.defineProperty(navigator, 'clipboard', {value: undefined})")
    |> click_button("#copy-room-code", "Copiar código")
    |> assert_has("#copy-invite-status.text-danger-ink", text: failed)
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "lobby code stacks over its copy button on phones", %{conn: conn} do
    owner = insert(:player, username: "lia")

    {:ok, room} =
      Games.create_room(Scope.for_player(owner), %{
        name: Forka.WorstCaseContent.long_room_name(),
        max_players: 6
      })

    conn
    |> log_in(owner)
    |> visit(~p"/rooms/#{room.id}")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#room-code", text: room.code, exact: true)
    |> assert_code_stacks_at([320, 375])
    |> assert_fits_at("#room-invite-card", [320, 375])
    |> assert_no_side_scroll(screen: "lobby with room code", widths: [320, 375])
  end

  defp grant_clipboard_permissions(conn) do
    unwrap(conn, fn %{context_id: context_id} ->
      # grantPermissions is a void protocol method: success replies `%{id: _}`
      # with no `:result` key; failure replies with an `:error` key.
      response =
        PlaywrightEx.send(
          %{
            guid: context_id,
            method: :grant_permissions,
            params: %{permissions: ["clipboard-read", "clipboard-write"]}
          },
          timeout: Config.global(:timeout)
        )

      refute Map.has_key?(response, :error),
             "grantPermissions failed: #{inspect(response)}"
    end)
  end

  # The copy button starts below the code, and both lie inside the invite card, at each
  # width; then restores the 375x812 phone viewport the test is tagged with.
  defp assert_code_stacks_at(conn, widths) do
    for width <- widths do
      set_viewport(conn, width, 812)

      evaluate(
        conn,
        """
        () => {
          const box = (selector) => document.querySelector(selector).getBoundingClientRect();
          const card = box('#room-invite-card');
          const code = box('#room-code');
          const copy = box('#copy-room-code');
          const inside = (r) =>
            r.left >= card.left && r.right <= card.right && r.top >= card.top && r.bottom <= card.bottom;
          return {below: copy.top >= code.bottom, codeInside: inside(code), copyInside: inside(copy)};
        }
        """,
        [is_function: true],
        fn result ->
          assert result == %{"below" => true, "codeInside" => true, "copyInside" => true},
                 "at #{width}px: #{inspect(result)}"
        end
      )
    end

    set_viewport(conn, 375, 812)
  end

  # Fails when an element clips its own content sideways (scrollWidth > clientWidth) at any of
  # the widths, then restores the 375x812 phone viewport the test is tagged with.
  defp assert_fits_at(conn, selector, widths) do
    for width <- widths do
      set_viewport(conn, width, 812)

      evaluate(
        conn,
        "() => { const el = document.querySelector(#{Jason.encode!(selector)}); " <>
          "return el ? [el.scrollWidth, el.clientWidth] : null }",
        [is_function: true],
        fn
          [scroll_width, client_width] ->
            assert scroll_width <= client_width,
                   "#{selector} clips its content at #{width}px: " <>
                     "scrollWidth #{scroll_width} > clientWidth #{client_width}"

          nil ->
            flunk("#{selector} is not on the page at #{width}px")
        end
      )
    end

    set_viewport(conn, 375, 812)
  end

  defp set_viewport(conn, width, height) do
    unwrap(conn, fn %{page_id: page_id} ->
      response =
        PlaywrightEx.send(
          %{
            guid: page_id,
            method: :set_viewport_size,
            params: %{viewportSize: %{width: width, height: height}}
          },
          timeout: Config.global(:timeout)
        )

      refute Map.has_key?(response, :error),
             "setViewportSize failed: #{inspect(response)}"
    end)
  end
end
