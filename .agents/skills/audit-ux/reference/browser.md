# Browser pass

How to run the app, the two scripts, and the walk that no script replaces.

## Set up

- **Playwright:** in the app's `assets/` (`npm i -D playwright @axe-core/playwright && npx playwright install chromium`) or installed globally. If neither is there, ask before installing: it changes `assets/package.json`. Declined: run `--no-browser` and say so.
- **The scripts** (`screenshot.sh`, `ux_probe.sh`, `check_contrast.exs`) are optional helpers and are not in this repository. If you have them, run them from the app's root so they find `assets/node_modules`. Without them, do the same checks by hand or with a throwaway Playwright script (the screenshots, axe, the Tab order), and record what you could not run.
- **Do not add an audit suite to `test/`.** A throwaway Playwright script for a flow goes in the report's folder under `docs/tmp/audit-ux/`. If the app already has a browser suite (`phoenix_test_playwright`, Wallaby), reuse its setup and helpers instead.

## The server

1. **Probe:** `curl -s -o /dev/null -w '%{http_code}' <base-url>`. Anything but a connection error means a server is up: use it.
2. **Start only if nothing answers:** in the background, logging to the report folder:
   `mix phx.server > docs/tmp/audit-ux/<report-name>/server.log 2>&1 &` and note its PID. Poll the URL every 2 seconds for up to 60. No answer: read the log, stop the process, and fall back to `--no-browser`.
3. **Stop it at the end** (the PID you noted), only if you started it.
4. **Never** run migrations, seeds or resets to make a page work. A page that needs data you don't have is "not run: no data", and the empty state is still worth auditing.

## Logging in

Pages behind login need a session. Use a test account in the dev database, never a real person's.
- Ask the user for the dev test account, or log in through a throwaway script that fills the login form and saves `context.storageState({ path: "tmp/ux-auth.json" })`.
- Pass it to both scripts: `STORAGE_STATE=tmp/ux-auth.json`. It holds a session cookie: keep it in the git-ignored `tmp/`, never in the report, and delete it at the end.
- Magic-link login (phx.gen.auth's default): the link is in the dev mailbox at `/dev/mailbox`.

## Sensitive data

- **Prefer synthetic data.** If the dev database holds real personal or financial data (an import from a bank, a copy of production), take no screenshots: describe what you saw.
- **Mask what remains:** both scripts paint over `[data-sensitive]` by default; pass more selectors with `MASK='[data-sensitive],.balance,.email'`. Look at one screenshot to check the mask covered every sensitive region before you link any.
- **Never record a trace, video or HAR,** and never paste page HTML, network bodies or console output with personal data into the report. Quote only what the finding needs.
- **Never redact a PNG after capture,** by hand or by a model. If a region can't be masked, skip the screenshot.

## Per screen

```bash
S=<folder that holds the scripts>
OUT=docs/tmp/audit-ux/<report-name>/<screen-slug>
$S/screenshot.sh <url> $OUT     # desktop and phone, light and dark, masked
$S/ux_probe.sh <url> $OUT       # axe, Tab order, focus rings, targets, LiveView
```

`ux_probe.sh` prints a summary and writes `probe.json`. Read it as leads, not verdicts: axe's `incomplete` items, unnamed Tab stops and small targets each need a look before they become findings. The probe sees only the page as loaded; states behind a click need the walk.

## The walk

Use your browser tool if you have one (a Playwright MCP, Chrome), otherwise a short Playwright script in the report's folder. For each screen or flow step:

- **States:** empty, loading, failed, one, many, very long names. Make the failed state with a bad id in the URL or by stopping a dependency you started, never by editing code.
- **Keyboard only:** finish the task with Tab, Shift+Tab, Enter, Space, arrows and Esc. Focus after a modal closes returns to its trigger; after a delete it moves to the next row (§14.4); nothing focused hides under a sticky header (WCAG 2.4.11).
- **Phone:** 375px, then 320px for reflow; tap targets; the soft keyboard doesn't cover the field or the submit button (emulate with a 375×400 viewport).
- **Zoom:** a 640px-wide viewport stands in for 200% browser zoom on a 1280px screen (WCAG 1.4.4); no content or action may be lost. CSS `zoom` is not the same thing; don't use it.
- **Both themes:** the §13.9 dark-mode questions.
- **Slow server:** LiveView's latency simulator, in the page: `liveSocket.enableLatencySim(1500)`, then reload. Check that feedback is immediate (`phx-disable-with`, `phx-*-loading`), that a second click doesn't submit twice, and that skeletons hold their size. Turn it off with `liveSocket.disableLatencySim()`: it persists for the browser session. Report timings with the condition ("with 1500 ms simulated latency").
- **Dropped connection:** fill a form halfway, then `liveSocket.disconnect()` and, a few seconds later, `liveSocket.connect()`. The disconnected state shows, the input survives (form recovery needs the form's `id` and `phx-change`), and the page catches up. For a full offline test, Playwright's `context.setOffline(true)`.
- **Refresh and back:** mid-flow refresh keeps what the URL should keep (filters, tab, page); the browser Back button goes where the person expects.
- **Lens checks** from `lenses.md`.

`window.liveSocket` exists because `phx.new`'s `app.js` assigns it; if the app removed that line, say the latency and reconnect checks were not run.

## What not to use

- **Lighthouse** on `mix phx.server`: dev assets, the code reloader and the live-reload socket make its performance numbers meaningless, it measures the first render rather than LiveView interactions, and its accessibility score is a subset of axe. Only on a production build, and only if the user asks for performance.
- **Screenshots as proof of a timing.** A timing is a number with its condition, measured, or it isn't in the report.
