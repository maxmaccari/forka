defmodule ForkaWeb.E2E.NoSideScroll do
  @moduledoc """
  Browser check: a screen never scrolls sideways on a phone.

  Written for Phoenix + `phoenix_test_playwright`. This module names nothing from
  the app it lives in, so it can be copied as is into another app (rename the
  module). Content builders for a given app belong in a separate module.

  ## Usage

      import ForkaWeb.E2E.NoSideScroll

      conn
      |> log_in(player)
      |> visit(~p"/rooms/\#{game.id}/match")
      |> assert_has("[data-phx-main].phx-connected")
      |> assert_no_side_scroll(screen: "match board", widths: [320, 375])

  One call checks one screen state. For each width it resizes the viewport,
  waits for the LiveView to be connected and for finite CSS animations to end,
  then checks that `document.documentElement.scrollWidth` does not exceed the
  viewport. It restores the original viewport afterwards and returns the
  session, so it can sit in the middle of a pipeline.

  ## Options

    * `:screen` (required) - what is on screen, used in the failure message.
    * `:widths` - viewport widths in CSS pixels. Default `[320, 375]`.
    * `:height` - viewport height. Default: the height of the screen the driver
      configured (`screen.height`), which page overflow cannot inflate.
    * `:viewport` - `{width, height}` to restore afterwards. Default: the
      configured screen size.

  ## Failure message

      Screen "match board" scrolls sideways at 320px: scrollWidth 412 > viewport 320.
      Elements past the right edge (widest first):
        span#match-room-name.truncate.font-display: right edge 412px > viewport 320px

  Elements are listed as `tag#id.class` (first two classes), or with the nearest
  ancestor id when they have none. An element is named when its box or the text
  it holds ends past the viewport. Only the deepest such elements are named,
  and elements clipped by an ancestor with its own `overflow` are skipped,
  because they cannot widen the page.

  ## Notes

    * Tests that need real phone layout (touch, `meta viewport`) should still tag
      the browser context: `@tag browser_context_opts: [viewport: %{width: 375,
      height: 812}, is_mobile: true]`. The helper then resizes from there.
    * Needs `playwright_ex` (a dependency of `phoenix_test_playwright`).
  """

  import PhoenixTest.Playwright, only: [evaluate: 4, unwrap: 2]

  @default_widths [320, 375]
  @max_listed 5

  @doc """
  Fails when the current page scrolls sideways at any of the given widths.

  See the module doc for options and the failure message.
  """
  @spec assert_no_side_scroll(term(), keyword()) :: term()
  def assert_no_side_scroll(session, opts) do
    screen = Keyword.fetch!(opts, :screen)
    widths = Keyword.get(opts, :widths, @default_widths)

    # `screen` is the size the driver set; `innerWidth` and `innerHeight` grow with
    # overflow on phone emulation, so they are never used for sizes.
    original = measure(session, nil)

    {restore_width, restore_height} =
      Keyword.get(opts, :viewport, {original["screenWidth"], original["screenHeight"]})

    height = Keyword.get(opts, :height, restore_height)

    try do
      Enum.each(widths, fn width ->
        resize(session, width, height)
        check_width(session, screen, width)
      end)
    after
      resize(session, restore_width, restore_height)
    end

    session
  end

  defp check_width(session, screen, width) do
    report = measure(session, width)

    if report["overflow"] do
      raise ExUnit.AssertionError, message: failure_message(screen, width, report)
    end
  end

  defp failure_message(screen, width, report) do
    elements =
      case report["offenders"] do
        [] ->
          "  (no element ends past the viewport; check margins, transforms and fixed elements. " <>
            "Widest element: #{report["widest"]})"

        offenders ->
          Enum.map_join(offenders, "\n", fn o ->
            "  #{o["selector"]}: right edge #{o["right"]}px > viewport #{width}px"
          end)
      end

    """
    Screen #{inspect(screen)} scrolls sideways at #{width}px: \
    scrollWidth #{report["scrollWidth"]} > viewport #{width}.
    Elements past the right edge (widest first):
    #{elements}
    """
  end

  # PlaywrightEx.send/2's published type has no `params` key, though the call needs it.
  @dialyzer {:nowarn_function, resize: 3}
  defp resize(session, width, height) do
    unwrap(session, fn %{page_id: page_id} ->
      message = %{
        guid: page_id,
        method: :set_viewport_size,
        params: %{viewportSize: %{width: width, height: height}}
      }

      result = PlaywrightEx.send(message, timeout: 5_000)

      with %{error: error} <- result do
        raise "could not resize the viewport to #{width}x#{height}: #{inspect(error)}"
      end
    end)
  end

  # `width` nil only reads the current viewport size.
  defp measure(session, width) do
    ref = make_ref()
    parent = self()

    evaluate(session, measure_script(width), [is_function: true], fn report ->
      send(parent, {ref, report})
    end)

    receive do
      {^ref, report} -> report
    after
      0 -> raise "no viewport measurement received"
    end
  end

  defp measure_script(width) do
    """
    async () => {
      const expected = #{width || "null"};
      const doc = document.documentElement;
      const nextFrame = () => new Promise((r) => requestAnimationFrame(() => r()));
      const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

      if (expected !== null) {
        // LiveView connected (or no LiveView on this page), then layout and finite animations done.
        const deadline = Date.now() + 5000;
        while (Date.now() < deadline) {
          const main = document.querySelector('[data-phx-main]');
          if (!main || main.classList.contains('phx-connected')) break;
          await sleep(50);
        }
        await nextFrame();
        await nextFrame();
        const finite = document.getAnimations().filter((a) =>
          a.effect && a.effect.getComputedTiming().iterations !== Infinity &&
          !a.effect.target?.closest?.("#results-confetti")
        );
        await Promise.race([
          Promise.all(finite.map((a) => a.finished.catch(() => {}))),
          sleep(3000)
        ]);
        await nextFrame();
      }

      // On phone emulation the layout viewport widens to fit overflowing content, so the
      // requested width is the limit, not innerWidth.
      const limit = expected === null ? window.innerWidth : expected;
      const report = {
        screenWidth: window.screen.width,
        screenHeight: window.screen.height,
        scrollWidth: doc.scrollWidth,
        limit,
        overflow: false,
        offenders: []
      };
      if (expected === null) return report;

      report.overflow = doc.scrollWidth > limit;
      if (!report.overflow) return report;

      const clipped = (el) => {
        for (let p = el.parentElement; p && p !== document.body && p !== doc; p = p.parentElement) {
          const s = getComputedStyle(p);
          if (s.position === 'fixed') return true;
          if (s.overflowX !== 'visible' && p.getBoundingClientRect().right <= limit + 0.5) return true;
        }
        return false;
      };
      const label = (el) => {
        const classes = Array.from(el.classList).slice(0, 2).map((c) => '.' + c).join('');
        let text = el.tagName.toLowerCase() + (el.id ? '#' + el.id : '') + classes;
        if (!el.id) {
          const owner = el.closest('[id]');
          if (owner) text += ' in #' + owner.id;
        }
        return text;
      };

      // Right edge of the box or of the visible text it holds (text can spill out of a box that fits).
      const extent = (el) => {
        const r = el.getBoundingClientRect();
        let right = r.width > 1 && r.height > 1 ? r.right : 0;
        if (getComputedStyle(el).overflowX !== 'visible') return right;
        for (const node of el.childNodes) {
          if (node.nodeType !== Node.TEXT_NODE || !node.textContent.trim()) continue;
          const range = document.createRange();
          range.selectNodeContents(node);
          for (const t of range.getClientRects()) if (t.width > 1) right = Math.max(right, t.right);
        }
        return right;
      };
      const visible = (el) => {
        const s = getComputedStyle(el);
        return s.display !== 'none' && s.visibility !== 'hidden' && s.position !== 'fixed' && !clipped(el);
      };

      const all = Array.from(document.body.querySelectorAll('*'));
      const over = all.filter((el) => extent(el) > limit + 0.5 && visible(el));
      const set = new Set(over);
      report.offenders = over
        .filter((el) => !Array.from(el.children).some((c) => set.has(c)))
        .sort((a, b) => extent(b) - extent(a))
        .slice(0, #{@max_listed})
        .map((el) => ({ selector: label(el), right: Math.round(extent(el)) }));
      const widest = all.reduce((w, el) => (extent(el) > extent(w) ? el : w), document.body);
      report.widest = label(widest) + ' (right edge ' + Math.round(extent(widest)) + 'px)';
      return report;
    }
    """
  end
end
