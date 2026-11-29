---
date: YYYY-MM-DDTHH:MM:SSZ
agent: "[Agent]"
model: "[Model]"
git_commit: "[short hash]"
branch: "[branch]"
repository: "forka"
mode: "[screen:<route> | flow:<name> | full | compare]"
base_url: "[http://localhost:PORT]"
lenses: "[finance, game, ai, streaming, realtime | none]"
compared_with: "[earlier report path | none]"
counts: "[N blocker · N warning · N nitpick]"
tags: [audit, ux, accessibility, phoenix]
---

# Forka UX Audit: [scope]

- **Date:** `YYYY-MM-DD`
- **Time:** `HH:MM:SS TZ`
- **Agent:** `[Agent]`
- **Model:** `[Model]`
- **Git Commit:** `[short hash]`
- **Branch:** `[branch]`
- **Mode:** `[screen:<route> | flow:<name> | full | compare]`
- **Findings:** **`[N blocker · N warning · N nitpick]`**

---

## 1. Summary

[Two or three sentences: can the primary user finish the tasks in scope, and what most gets in the way?]

## 2. Scope and coverage

**People and tasks:** [primary user; the two or three tasks this scope serves; source file.]
**Lenses:** [each lens with the file that shows it, or "none"; lenses skipped and why.]
**Environment:** [base URL; browser and Playwright version; axe-core version or "not installed"; data: synthetic dev data.]

| Screen or flow step | Static | Screens | Probe (axe, Tab, targets) | Keyboard walk | Phone 375/320 | Dark | Slow server | Disconnect |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `/route` | done | done | done | done | done | done | done | not run: [why] |

**Not covered:** [routes and flows outside this run; for `--full`, the routes left out.]

## 3. What works

- [Concrete strengths worth keeping, with the screen. Two to five lines.]

## 4. Findings

### Blockers
- [ ] **[UX-01]** `/route` · `lib/forka_web/live/x_live.ex:42` — blocker · seen · §4.1 — Title: what happens, who it hurts, the fix. Check: how to verify. *(or "None.")*

### Warnings
- [Findings or "None."]

### Nitpicks
- [Findings or "None."]

Screens and probe output: [`<report-name>/`](<report-name>/)

## 5. Opportunities

- [ ] **[UX-0N]** `/route` — warning · opportunity · §14.2 — Title: what could be shorter, clearer or safer, and the expected effect. Check: how to tell it helped.

## 6. Plan

- **Quick fixes** (one small change each): UX-01, UX-04
- **Needs a spec**: UX-02 + UX-05 (same root cause: [cause])
- **Your call:** [choices only the user can make, each in one line, with the finding IDs]

## 7. To test with people

- [Hypotheses about preference, enjoyment or comprehension that only real users can settle, each with the question to ask or the task to watch.]

## 8. Limits

- [Checks not run and why; the data the screens used; anything that lowers confidence in a finding.]

## 9. Comparison *(compare mode only)*

Earlier report: [`path`](path) · What changed between runs: [routes, viewports, tools, lenses].

| ID | Was | Now |
| :--- | :--- | :--- |
| UX-01 | blocker | [RESOLVED — rechecked] |
| UX-02 | warning | [NOT RECHECKED — outside this run's scope] |
