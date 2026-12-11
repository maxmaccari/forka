defmodule ForkaWeb.E2E.RoomCodeTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: false` (shared sandbox) because it
  # creates rooms, which start `Forka.Games.GameServer` children under
  # `Forka.GamesSupervisor` and broadcast on "game_list".
  use ForkaWeb.E2ECase, async: false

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
end
