---
name: audit
description: >-
  Use when asked for a project-wide health check of Forka — before a release, after a
  big refactor, or at a milestone (audit, --quick, --full, --focus=area, --since=ref).
  Grades five pillars (architecture, performance, security, tests, dependencies and
  toolchain) from 0-100 with an A-F grade and writes the report to docs/tmp/audit/.
---

# `audit` — Project Health Audit

A code review checks a diff; `audit-architecture` checks boundaries and debt; `audit` checks the **whole repository** across five pillars and grades it.

Shared rules (metadata, verification, findings format, sub-agents, writing), cited as conventions §N: this project's `.agents/shared/conventions.md`.

---

## Rules

1. **Wait for every pillar before synthesizing.** Partial results distort the score.
2. **Give sub-agents exact scope** — directories, commands, and deduction rules from this file (conventions §6).
3. **Read-only.** Use the read-only check suite (conventions §3A); never `mix precommit`. Write only to `docs/tmp/audit/`.
4. **Issues only.** Each pillar reports problems with `file:line` and one line per clean check.
5. **Critical override.** Whatever the score, the status is `CRITICAL` if any of these hold:
   - A Sobelow High/Medium finding, a `deps.audit` / `hex.audit` hit, or a hard-coded secret.
   - A cross-context Ecto association, a shared table, a cascading cross-context foreign key, or a cycle (the `audit-architecture` critical conditions).
   - `mix compile --warnings-as-errors` fails.
   - A test fails, or coverage is below `minimum_coverage` in `coveralls.json`.

---

## Modes

- **`audit` / `audit --full`** (default): all five pillars.
- **`audit --quick`** (a few minutes, no sub-agents): run the read-only check suite **without Dialyzer** (conventions §3A) plus `mix xref graph --format cycles --label compile-connected`. Score only what those commands show and mark the report as quick.
- **`audit --focus=<architecture|performance|security|tests|deps>`:** one pillar in depth. `architecture` runs `audit-architecture` directly.
- **`audit --since=<ref>`:** limit the pillars to files changed in `git diff --name-only <ref>...HEAD`.

**Sizing:** with fewer than ~15 files under `lib/`, run the pillars yourself in sequence. Otherwise spawn one read-only sub-agent per pillar (conventions §6).

---

## The Five Pillars

Each pillar scores 0–100 (sum of its points, each line floored at 0).

### Pillar 1: Architecture & Boundaries (weight 20%)
Run `.agents/skills/audit-architecture/SKILL.md` and use its **Context Health Score** unchanged. Don't re-score here.

### Pillar 2: Ecto, LiveView & OTP Performance (weight 25%)
Scope: `lib/forka/`, `lib/forka_web/live/`, `priv/repo/migrations/`.
| Check | Points | Deduction |
| :--- | :--- | :--- |
| No N+1 queries (`Repo.*` inside `Enum.map` / comprehensions; un-preloaded same-Context associations) | 30 | −5 each |
| Indexes on every `*_id` column and unique lookup field | 20 | −5 per missing index |
| `stream/3` for collections instead of list assigns | 20 | −5 per list assign |
| OTP bottlenecks (blocking calls in GenServers, unbounded mailboxes, missing back-pressure) | 15 | −10 each |
| Query efficiency (full-table loads, filtering in Elixir instead of SQL) | 15 | −3 each |

### Pillar 3: Security & Authorization (weight 25%)
Scope: `lib/forka/`, `lib/forka_web/`, `config/`, and `native/` when the app has Rust code. The rules behind each check are in `.agents/rules/security.md`; `--focus=security` also walks its S14 checklist (and `security-rust.md` R10 when the app has Rust code), reporting each gap as a finding without points.
| Check | Points | Deduction |
| :--- | :--- | :--- |
| Routes in the right existing `live_session` / pipeline | 25 | −10 per misplaced route |
| `current_scope` first in user-scoped Context functions; `handle_event` authorizes mutations | 25 | −10 per missing check |
| No programmatic fields (`user_id`, `author_id`, `role`) in `cast/3` | 20 | −10 per unsafe cast |
| `mix sobelow --config` (High/Medium are also critical) + `String.to_atom/1` on input, `raw/1` on untrusted content, inline `<script>` | 15 | −5 per finding |
| Secrets only via environment variables in `config/runtime.exs` | 15 | −15 per hard-coded secret |

### Pillar 4: Test Health (weight 15%)
Scope: `test/`.
| Check | Points | Deduction |
| :--- | :--- | :--- |
| `mix coveralls` passes and meets `minimum_coverage` in `coveralls.json` | 30 | −10 per 10 points below the minimum (failure is also critical) |
| No `Process.sleep/1` / `Process.alive?/1` | 20 | −5 each |
| LiveView tests use `element/2` / `has_element?/2` with DOM IDs, not raw HTML | 20 | −3 per raw-HTML assertion |
| Context tests cover both `{:ok, _}` and `{:error, _}` | 15 | −5 per Context missing error paths |
| ExMachina factories, no generator fixtures; `async: true` where safe | 15 | −3 per `*_fixtures.ex`; −2 per needlessly synchronous file |

### Pillar 5: Dependencies & Toolchain (weight 15%)
Scope: `mix.exs`, `mix.lock`, tool configs.
| Check | Points | Deduction |
| :--- | :--- | :--- |
| `mix deps.audit` and `mix hex.audit` clean | 35 | −20 per vulnerable or retired package (also critical) |
| `mix dialyzer` clean | 20 | −5 per warning |
| No forbidden libraries (`:httpoison`, `:tesla`, extra date/time libraries) | 20 | −10 each |
| `mix deps.unlock --check-unused` clean | 15 | −5 per unused dependency |
| `mix hex.outdated` | 10 | −3 per major version behind |

**daisyUI:** `phx.new` ships daisyUI (`mix.exs`, `assets/css/app.css`) and the generated `core_components.ex` uses it. Report it once as **info** without deducting. Deduct 5 points in Pillar 5 only for daisyUI component classes in **hand-written** templates outside `core_components.ex` / `layouts.ex` (UI directives §3.5: templates call primitives). Never suggest removing daisyUI unless the profile says so.

**Agent rule files:** run `wc -c AGENTS.md .agents/rules/*.md`. Report each file over 24,000 bytes as a **warning** without deducting: Antigravity truncates it, so agents miss its tail (AGENTS.md §8).

---

## Overall Score

```text
Overall = Architecture × 0.20 + Performance × 0.25 + Security × 0.25 + Tests × 0.15 + Dependencies × 0.15
```

| Score | Grade | Status |
| :--- | :--- | :--- |
| 90–100 | A | `Excellent` |
| 80–89 | B | `Good` |
| 70–79 | C | `Needs Attention` |
| 60–69 | D | `Needs Work` |
| < 60 | F | `Critical` |

The critical override (Rule 5) replaces the status with `CRITICAL` but keeps the numeric score.

---

## Report

1. `mkdir -p docs/tmp/audit`
2. Collect the metadata (conventions §2).
3. Fill [`template.md`](template.md) and save it as `docs/tmp/audit/YYYY-MM-DD_HH-MM-SS_<agent-slug>_project-audit.md`. Number findings `AUD-XX` (conventions §5).

## Present & Next Steps

**STOP after writing the report.** Link `docs/tmp/audit/` and the report, show the scorecard and grade, and offer:
- **Plan the fixes** (a spec or a ticket, however this work is planned) for critical and warning items that need more than a small fix.
- **Fix targeted items** (`audit-architecture --fix`, or one small change per finding).
- **Done for now.**
