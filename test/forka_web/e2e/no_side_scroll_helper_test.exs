defmodule ForkaWeb.E2E.NoSideScrollHelperTest do
  # The helper itself: pages are built in the browser (no app route needed).
  use ForkaWeb.E2ECase, async: true

  import ForkaWeb.E2E.NoSideScroll

  @phone [viewport: %{width: 375, height: 812}, is_mobile: true]

  defp load(conn, html) do
    conn
    |> visit(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> evaluate(
      "() => { document.body.insertAdjacentHTML('beforeend', #{Jason.encode!(html)}) }",
      [is_function: true],
      fn _ -> :ok end
    )
  end

  defp fail_message(session, opts) do
    error = assert_raise(ExUnit.AssertionError, fn -> assert_no_side_scroll(session, opts) end)
    error.message
  end

  @tag browser_context_opts: @phone
  test "fails at both widths for a page wider than the phone", %{conn: conn} do
    html = """
    <style>@media (max-height: 900px) { #wide { width: 540px; height: 20px } }</style>
    <div id="wide">wide</div>
    """

    session = load(conn, html)
    message = fail_message(session, screen: "wide page", widths: [320, 375])

    assert message =~ "at 320px"
    assert message =~ "div#wide"

    # a 375px run alone must fail too, and nothing may restore the inflated size
    assert fail_message(session, screen: "wide page", widths: [375]) =~ "at 375px"

    session
    |> evaluate("() => document.getElementById('wide').remove()", [is_function: true], fn _ ->
      :ok
    end)
    |> evaluate(
      "() => [innerWidth, innerHeight]",
      [is_function: true],
      fn size -> assert size == [375, 812] end
    )
  end

  @tag browser_context_opts: @phone
  test "names the box that holds an unbroken overflowing label", %{conn: conn} do
    html = """
    <div id="label-box" style="width: 100%; font-family: monospace">#{String.duplicate("W", 60)}</div>
    """

    message = conn |> load(html) |> fail_message(screen: "long label", widths: [320])

    assert message =~ "div#label-box"
    refute message =~ "no single element"
  end

  @tag browser_context_opts: @phone
  test "passes a page that fits and keeps the viewport", %{conn: conn} do
    conn
    |> load(~s|<p id="ok">hello</p>|)
    |> assert_no_side_scroll(screen: "fits")
    |> evaluate("() => [innerWidth, innerHeight]", [is_function: true], fn size ->
      assert size == [375, 812]
    end)
  end
end
