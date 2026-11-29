---
name: audit-ux
description: >-
  Use when asked for a UX audit of Forka: one screen, one user flow, or the whole
  app, or to recheck an earlier UX audit (audit-ux <route>, --flow, --full, --compare,
  --no-browser). Runs the app, walks states, keyboard, phone and slow-server cases, runs axe,
  and judges against the project's UI directives. Read-only; writes the report to
  docs/tmp/audit-ux/.
---

# `audit-ux` — UX Audit

A code review checks a diff; `audit` grades the repository; the UI directives say how markup is built. `audit-ux` checks what a **person using the running app** meets: whether they can finish their tasks, understand what happens, recover from mistakes, and do it all from the keyboard and on a phone.

Shared rules (metadata, findings format, sub-agents, safety, writing), cited as conventions §N: this project's `.agents/shared/conventions.md`.

References, read when the step says so:
- [`reference/heuristics.md`](reference/heuristics.md): the criteria, mapped to the directive section that settles each one. Always.
- [`reference/lenses.md`](reference/lenses.md): extra checks for finance, games, AI and streaming, realtime. Only the lenses Step 1 selects.
- [`reference/browser.md`](reference/browser.md): running the app, the two scripts, the manual walk, masking. Before the browser pass.

---

## Rules

1. **Read-only.** Never change product code, tests, config or the database. Write only to `docs/tmp/audit-ux/`. Fixes come later, as separate work, after the user picks them.
2. **The project's rules come first.** Read `.agents/rules/ui.md` (and the `ui-*.md` files it lists) and `.agents/rules/ui-profile.md` before judging anything. They settle every question they cover; the references only fill gaps. Never report as a problem what they require (a reversible action that runs and offers Undo with no confirmation is correct, §14.3). Cite the section in each finding.
3. **Say how you know.** Each finding carries one evidence label: `seen` (reproduced in the browser), `tool` (axe, `check_contrast.exs`, a §9 grep), or `code` (read in the source, not run). Claims about what people prefer or enjoy are not findings: they go under "To test with people".
4. **Only what exists.** Audit implemented behaviour. A feature that is only in `docs/roadmap.md` or a spec is not a defect; mention it only if the user asks for a design review of it.
5. **Honest coverage.** Record every check you did not run and why. A clean axe run is not proof of accessibility (it catches roughly a third to a half of WCAG issues). Never invent a timing, a path, a route or a screenshot.
6. **Safe data.** Use the dev database with synthetic data. Never reset, drop, seed or migrate a database (conventions §8). Never trigger a real payment, email, push or external API call that costs money or reaches a person. If the dev database holds real personal or financial data, take no screenshots: describe what you saw in text.
7. **No traces, video or HAR.** Playwright's `mask` covers pixels in a screenshot only. Traces keep the full DOM and network bodies, HAR keeps request and response bodies, video is never masked. Screenshots only, with sensitive regions masked (`reference/browser.md`).
8. **Your own server only.** If the app isn't answering, start it in the background, wait for it, and stop it at the end. Never stop a server you didn't start. Never run it in the foreground.

---

## Modes

- **`audit-ux <route>`**: one screen, every state (empty, loading, failed, one, many, long text), desktop and phone, both themes.
- **`audit-ux --flow=<name or start route>`**: one task from start to done, including validation errors, cancel, back, refresh mid-way and a slow server.
- **`audit-ux --full`**: list the routes (`mix phx.routes`), pick the primary tasks from `docs/vision.md` (or the README), audit those flows plus every screen they touch, up to about ten screens. List the rest as not covered. Full is never exhaustive.
- **`audit-ux --compare[=<report>]`**: recheck the open findings of the newest report in `docs/tmp/audit-ux/` (or the one given) on the same scope, then audit as usual.
- **`--no-browser`**: static pass only; every browser check is "not run".
- **`--base-url=<url>`**: where the app runs. Default: `http://localhost:$PORT`, with `PORT` from `.env` or `config/dev.exs`. Never guess a port.
- **`--lens=<finance,game,ai,streaming,realtime>`**: force lenses on or off (`--lens=none`) instead of detecting them.

**Sizing:** one screen or one flow, work alone. `--full` with more than five flows: one read-only sub-agent per flow (conventions §6), each given its routes, the lenses, and this file's rules; you write the report.

---

## Steps

### 1. Scope and context
- **People and tasks:** `docs/vision.md`, the README, the roadmap's shipped items. Name the primary user and the two or three tasks the scope serves.
- **Routes and code:** the router, the LiveViews and components in scope, `ui-profile.md` (archetype and surface of each screen, §1 and §10).
- **Lenses** (`reference/lenses.md`): select each one only with evidence and name the file. Finance: money, budgets, accounts, transactions. Game: a play loop, scenes, saves, turns. AI: calls to an LLM client (`req_llm`, an OpenAI or Anthropic client, `Req` to a model API). Streaming: a model response or other output rendered in parts. Realtime: `Phoenix.PubSub` broadcasts or `Presence` reaching the screen.
- **For `--compare`:** read the earlier report first, so its IDs carry over.

### 2. Static pass
- Run the §9 grep commands on the files in scope. If `assets/css/app.css` defines the tokens, run `check_contrast.exs` (`reference/browser.md` says where the scripts are).
- Read each LiveView and component in scope for the §4 states, the §7 LiveView behaviour, §13 (Workspace screens) and §14 (interaction): skeletons, `phx-disable-with`, Retry, empty states, `aria-live`, form recovery (`id` + `phx-change`), focus after modals and deletes, Undo, number fields.
- What you find here is `code` or `tool` evidence. Confirm it in Step 3 when you can, and relabel it `seen`.

### 3. Browser pass
Follow `reference/browser.md`. Per screen (per step in a flow):
1. `screenshot.sh` with masking: desktop and phone, light and dark. Then the §13.9 visual review.
2. `ux_probe.sh`: axe (WCAG 2.2 A and AA rules), the Tab order with focus visibility, target sizes, LiveView connection.
3. The manual walk: every state, keyboard only, phone at 375px and 320px, zoom to 200%, a slow server, a dropped connection, and the lens checks.

If the browser cannot run, say why, mark these checks "not run", and keep the `code` findings.

### 4. Judge
Go through `reference/heuristics.md` and the selected lenses for each screen and flow. Look for **opportunities** too, where nothing is broken but the task could be shorter, clearer or safer: a smart default (§14.2), an action on the data (§14.6), a step that could go. When you are unsure an alternative is better, write it as something to test with people, not as a finding.

### 5. Rate and plan
Severity, in the conventions §5 words:
- **`blocker`**: a primary task can't be finished (with mouse, keyboard or on a phone), work is lost, a WCAG 2.2 A or AA failure stops someone, or a consequential action lacks the safeguard §4.2 / §14.3 require.
- **`warning`**: real friction, confusion or a WCAG failure that has a workaround; a directive the screen breaks.
- **`nitpick`**: polish.

Opportunities get the `opportunity` label and are `warning` or `nitpick`, never `blocker`. Merge findings with one root cause into one (a missing `phx-disable-with` in the shared button, not one per form). Then order the plan: quick fixes (one small change each), work that needs a spec, and choices for the user.

### 6. Report
1. `mkdir -p docs/tmp/audit-ux`
2. Collect the metadata (conventions §2).
3. Fill [`template.md`](template.md) and save it as `docs/tmp/audit-ux/YYYY-MM-DD_HH-MM-SS_<agent-slug>_ux-<scope-slug>.md`. Screenshots and probe output go in a folder with the same name, without `.md`; link them by relative path.
4. Findings use the conventions §5 line with the `UX` prefix, the URL and, when you read it, the `file:line`:
   `- [ ] **[UX-03]** \`/budgets\` · \`lib/forka_web/live/budget_live/index.ex:42\` — warning · seen · §14.3 — Title: what happens, who it hurts, the fix. Check: how to verify the fix.`
   IDs are never renumbered. In `--compare`, a finding that still holds keeps its ID; new ones continue the numbering.

### Compare
For each open finding of the earlier report, rerun its check and tag it:
- `[RESOLVED — rechecked]` only if you reran the check and it now passes.
- `[PERSISTS]`, or `[REGRESSED]` when it got worse.
- `[NOT RECHECKED — <reason>]` when it fell outside this run's scope or the browser didn't run. A finding that is missing from a new run is never resolved by default.

Note what changed between the two runs (routes, viewports, tools, lenses), since it changes what the comparison means.

---

## Present & Next Steps

**STOP after writing the report.** Link `docs/tmp/audit-ux/` and the report, show the counts by severity and the top three findings, and offer:
- **Fix the quick ones** (one small change per finding).
- **Spec the bigger ones** (with the finding IDs).
- **File them for later** (one ticket or issue per finding).
- **Done for now.**

Never start a fix from this skill.
