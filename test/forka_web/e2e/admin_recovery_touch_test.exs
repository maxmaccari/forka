defmodule ForkaWeb.E2E.AdminRecoveryTouchTest do
  # Runs in Chromium (`mix test.e2e`). Creates no room, so it can run async.
  use ForkaWeb.E2ECase, async: true

  import Forka.TestHelpers

  alias Forka.Backoffice

  @controls ~s|main input:not([type="hidden"]):not([type="checkbox"]), main button, main a|

  for width <- [320, 375] do
    @tag browser_context_opts: [viewport: %{width: width, height: 700}, is_mobile: true]
    test "admin recovery controls are at least 44px tall and wide at #{width}px", %{conn: conn} do
      admin = insert(:admin)

      token =
        extract_token_from_email(fn url ->
          Backoffice.deliver_admin_reset_password_instructions(admin, url)
        end)

      conn
      |> visit(~p"/admin/log_in")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_touch_targets(~s|a[href="/admin/reset_password"]|, 1)
      |> visit(~p"/admin/reset_password")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_touch_targets(@controls, 3)
      |> visit(~p"/admin/reset_password/#{token}")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_touch_targets(@controls, 3)
    end
  end

  defp assert_touch_targets(session, selector, count) do
    evaluate(
      session,
      """
      (selector) => Array.from(document.querySelectorAll(selector)).map((el) => {
        const box = el.getBoundingClientRect();
        return {name: el.id || el.textContent.trim(), width: box.width, height: box.height};
      })
      """,
      [is_function: true, arg: selector],
      fn boxes ->
        assert length(boxes) == count, inspect(boxes)

        for box <- boxes do
          assert box["height"] >= 44 and box["width"] >= 44, "too small: #{inspect(box)}"
        end
      end
    )
  end
end
