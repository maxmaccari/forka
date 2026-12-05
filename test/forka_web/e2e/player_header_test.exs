defmodule ForkaWeb.E2E.PlayerHeaderTest do
  # Runs in Chromium (`mix test.e2e`). Uses `async: true` because these tests
  # never create a room, start a `GameServer`, or depend on `"game_list"` broadcasts.
  use ForkaWeb.E2ECase, async: true

  @measure_header_js """
  async () => {
    await document.fonts.ready;

    const box = (el) => {
      if (!el) return null;
      const rect = el.getBoundingClientRect();
      const style = getComputedStyle(el);
      const range = document.createRange();
      range.selectNodeContents(el);
      return {
        left: Number(rect.left.toFixed(2)),
        right: Number(rect.right.toFixed(2)),
        width: Number(rect.width.toFixed(2)),
        height: Number(rect.height.toFixed(2)),
        pl: style.paddingLeft,
        pr: style.paddingRight,
        lineHeight: style.lineHeight,
        textAlign: style.textAlign,
        lines: range.getClientRects().length
      };
    };

    const header = document.querySelector("header[data-player-header]");
    const inner = header.querySelector(":scope > div");
    const leftGroup = inner.children[0];
    const rightGroup = inner.children[1];
    const nav = leftGroup.querySelector("nav");

    return {
      innerWidth: window.innerWidth,
      docClientWidth: document.documentElement.clientWidth,
      docScrollWidth: document.documentElement.scrollWidth,
      headerScrollWidth: header.scrollWidth,
      headerHeight: Math.round(header.getBoundingClientRect().height),
      innerGap: getComputedStyle(inner).columnGap,
      rightGap: getComputedStyle(rightGroup).columnGap,
      navVisible: Boolean(nav && nav.getBoundingClientRect().width > 0),
      logo: box(leftGroup.querySelector("a")),
      theme: box(rightGroup.querySelector("[data-theme-toggle]")),
      register: box(rightGroup.querySelector('a[href="/players/register"]')),
      login: box(rightGroup.querySelector('a[href="/players/log_in"]')),
      account: box(rightGroup.querySelector('summary[aria-label="Conta"]'))
    };
  }
  """

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "signed-out header fits and aligns at 320px", %{conn: conn} do
    conn
    |> visit(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#rooms-live-status", text: "Ao vivo")
    |> assert_signed_out_320()
    |> click_link("header[data-player-header] a", "Criar conta")
    |> assert_path(~p"/players/register")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("h1", text: "Criar conta")
    |> assert_signed_out_320()
    |> click_link("header[data-player-header] a", "Entrar")
    |> assert_path(~p"/players/log_in")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("h1", text: "Entrar na sua conta")
    |> assert_signed_out_320()
  end

  @tag browser_context_opts: [viewport: %{width: 375, height: 812}, is_mobile: true]
  test "signed-out header fits and aligns at 375px", %{conn: conn} do
    conn
    |> visit(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#rooms-live-status", text: "Ao vivo")
    |> evaluate(
      @measure_header_js,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == 375
        assert m["docScrollWidth"] <= 375
        assert m["headerScrollWidth"] <= 375
        assert m["headerHeight"] == 64
        assert m["innerGap"] == "16px"
        assert m["rightGap"] == "8px"
        assert m["register"]["pl"] == "12px"
        assert m["login"]["pl"] == "16px"
        assert m["login"]["right"] <= 360
        assert m["register"]["lineHeight"] == "20px"
        assert m["register"]["textAlign"] == "start"
        # Squeezed below 44px, as before MAX-59. Text metrics move it by platform
        # (42.375 on macOS, 42.48 on Linux).
        assert_in_delta m["theme"]["width"], 42.375, 0.5
        assert m["theme"]["height"] == 44
        assert m["theme"]["left"] >= m["logo"]["right"] - 0.5
        assert m["register"]["left"] >= m["theme"]["right"] - 0.5
        assert m["login"]["left"] >= m["register"]["right"] - 0.5
      end
    )
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 720}]
  test "signed-out header fits with nav shown at 1280px", %{conn: conn} do
    conn
    |> visit(~p"/")
    |> assert_has("[data-phx-main].phx-connected")
    |> assert_has("#rooms-live-status", text: "Ao vivo")
    |> evaluate(
      @measure_header_js,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == 1280
        assert m["docScrollWidth"] <= 1280
        assert m["headerHeight"] == 64
        assert m["navVisible"]
        assert m["innerGap"] == "16px"
        assert m["rightGap"] == "8px"
        assert m["register"]["pl"] == "12px"
        assert m["register"]["lines"] == 1
        assert m["register"]["lineHeight"] == "20px"
        assert m["login"]["pl"] == "16px"
        assert m["theme"]["width"] == 44
        assert m["theme"]["height"] == 44
      end
    )
  end

  @tag browser_context_opts: [viewport: %{width: 320, height: 568}, is_mobile: true]
  test "signed-in header fits with account menu at 320px", %{conn: conn} do
    player = insert(:player, username: "lia")

    conn
    |> log_in(player)
    |> evaluate(
      @measure_header_js,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == 320
        assert m["docScrollWidth"] <= 320
        assert m["headerHeight"] == 64
        assert m["rightGap"] == "8px"
        assert m["theme"]["width"] == 44
        assert m["theme"]["height"] == 44
        assert m["account"]["width"] == 44
        assert m["account"]["height"] == 44
        assert m["account"]["right"] <= 305
        assert m["register"] == nil
        assert m["login"] == nil
      end
    )
    |> click(~s|summary[aria-label="Conta"]|)
    |> assert_has("header details[open]")
    |> assert_has("header details", text: "Minha conta")
    |> assert_has("header details", text: "Sair")
  end

  @tag browser_context_opts: [viewport: %{width: 1280, height: 720}]
  test "signed-in header fits with account menu at 1280px", %{conn: conn} do
    player = insert(:player, username: "lia")

    conn
    |> log_in(player)
    |> evaluate(
      @measure_header_js,
      [is_function: true],
      fn m ->
        assert m["innerWidth"] == 1280
        assert m["docScrollWidth"] <= 1280
        assert m["headerHeight"] == 64
        assert m["navVisible"]
        assert m["rightGap"] == "8px"
        assert m["theme"]["width"] == 44
        assert m["account"]["width"] == 44
        assert m["register"] == nil
        assert m["login"] == nil
      end
    )
    |> click(~s|summary[aria-label="Conta"]|)
    |> assert_has("header details[open]")
    |> assert_has("header details", text: "Minha conta")
    |> assert_has("header details", text: "Sair")
  end

  defp assert_signed_out_320(session) do
    evaluate(
      session,
      @measure_header_js,
      [is_function: true],
      fn m ->
        assert m["docScrollWidth"] <= 320,
               "expected no horizontal scroll at 320px, got: #{inspect(m)}"

        assert m["innerWidth"] == 320,
               "expected viewport width 320px, got: #{inspect(m)}"

        assert m["headerScrollWidth"] <= 320,
               "expected header scrollWidth <= 320px, got: #{inspect(m)}"

        assert m["headerHeight"] == 64,
               "expected header height 64px, got: #{inspect(m)}"

        assert m["login"]["right"] <= 308,
               "expected Entrar to clear right edge by >= 12px at 320px, got: #{inspect(m)}"

        assert m["login"]["left"] >= m["register"]["right"] - 0.5,
               "expected Criar conta and Entrar not to overlap, got: #{inspect(m)}"

        assert m["register"]["left"] >= m["theme"]["right"] - 0.5,
               "expected theme toggle and Criar conta not to overlap, got: #{inspect(m)}"

        assert m["theme"]["left"] >= m["logo"]["right"] - 0.5,
               "expected logo and theme toggle not to overlap, got: #{inspect(m)}"

        assert m["theme"]["width"] >= 44 and m["theme"]["height"] >= 44,
               "expected theme toggle >= 44x44px, got: #{inspect(m)}"

        assert m["register"]["width"] >= 44 and m["register"]["height"] >= 44,
               "expected Criar conta >= 44x44px, got: #{inspect(m)}"

        assert m["login"]["width"] >= 44 and m["login"]["height"] >= 44,
               "expected Entrar >= 44x44px, got: #{inspect(m)}"
      end
    )
  end
end
