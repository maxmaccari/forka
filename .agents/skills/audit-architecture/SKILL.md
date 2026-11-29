---
name: audit-architecture
description: >-
  Use when asked to check Phoenix Context boundaries, module coupling or dependency
  cycles (mix xref), cross-context Ecto associations and foreign keys, declared Context
  dependencies, or technical debt and duplication in Forka (--assess, --fix). Also used by audit and in code reviews.
  Computes the 0-100 Context Health Score and writes reports to docs/tmp/architecture/.
---

# `audit-architecture` — Boundaries, Coupling & Tech Debt

You audit Phoenix Context boundaries and technical debt together. In a DDD Phoenix app (AGENTS.md §2), broken Context boundaries are the most expensive kind of debt.

Shared rules (metadata, verification, findings format, safety, writing), cited as conventions §N: this project's `.agents/shared/conventions.md`.

Two ways to run:
1. **Standalone** (`audit-architecture [--assess | --fix]`): full audit, Context Health Score, report in `docs/tmp/architecture/`.
2. **Delegated** by a code review or by `audit` (Pillar 1): apply the matrix and checks below to a diff or the repository and return the findings (and the score, for `audit`).

---

## Rules

1. **Map dependencies before changing boundaries.** Run the `mix xref` checks before proposing or applying any boundary refactor.
2. **Layer & Context isolation** — see the matrix below, conventions §9, and `docs/architecture.md` §7 (flat Contexts, no linked data, declared one-way calls).
3. **Three strikes for duplication.** Flag a duplicated query, validation, or transformation only once it appears 3+ times. Prefer composition and shared functions over early abstraction.
4. **Read-only by default.** Only `--fix`, with the user's go-ahead, may touch `lib/`, `priv/`, or `test/`.

---

## Dependency & Boundary Matrix

| Layer | May depend on | Must not depend on |
| :--- | :--- | :--- |
| **Web** (`lib/forka_web/`) | Context public functions, `CoreComponents`, `Layouts`, PubSub, `Phoenix.Component` | `Forka.Repo`, `Ecto.Query`, `Ecto.Multi`, direct schema persistence |
| **Contexts** (`lib/forka/<context>.ex` and `<context>/`) | Own schemas and internal modules, `Forka.Repo`, `Ecto.Query`, `Ecto.Multi`, `Req`, Oban, the public functions of Contexts listed in its `@moduledoc` "Depends on:" | `ForkaWeb.*`, other Contexts' schemas (`alias Forka.Other.Schema`) or internal modules, Contexts that depend on it |
| **Schemas** (`lib/forka/<context>/<schema>.ex`) | `Ecto.Schema`, `Ecto.Changeset`, same-Context associations | Cross-context associations, `Forka.Repo`, `Ecto.Query`, side effects |

Ecto associations across Contexts, and schemas over another Context's table, are not allowed. Database foreign keys (`references/2`) to another Context's table are allowed only with `on_delete: :restrict` (conventions §9).

---

## Checks

### 1. Dependency graph (`mix xref`)

```bash
# Compile-connected cycles — must be empty
mix xref graph --format cycles --label compile-connected

# Overall dependency stats
mix xref graph --format stats --label compile-connected
```

### 2. Boundary violations

```bash
# Web layer touching persistence directly — must find nothing
grep -rnE "Forka\.Repo|Repo\.|Ecto\.Query|Ecto\.Multi|import Ecto\.Query" lib/forka_web/

# Confirm a suspicious web file's direct calls
mix xref trace lib/forka_web/<path>.ex
```

Also scan `lib/forka/` for:
- **Cross-context association (blocker):** `belongs_to` / `has_one` / `has_many` / `many_to_many` in `lib/forka/<ctx_a>/` pointing at a module under `lib/forka/<ctx_b>/`.
- **Cross-context schema alias (blocker):** `lib/forka/<ctx_a>.ex` aliasing or querying `Forka.<CtxB>.<Schema>`.
- **Shared table (blocker):** the same table in `schema "<table>"` in two Contexts (`grep -rn 'schema "' lib/forka/`).
- **Cascading cross-context foreign key (blocker):** a `references(:<table>, ...)` in `priv/repo/migrations/` pointing at another Context's table with an `on_delete:` other than `:restrict` (`grep -rn "references(" priv/repo/migrations/`). Check later migrations that alter the same constraint.
- **Call inside a transaction (blocker):** a call to another Context inside `Repo.transact/2`, `Repo.transaction/1`, or an `Ecto.Multi` step.
- **Context cycle (blocker):** a cycle in the Context call graph, which is runtime and invisible to the compile-connected xref check. Build the graph from the Contexts each one references: `grep -rhoE "Forka\.[A-Z][A-Za-z]*" lib/forka/<ctx>.ex lib/forka/<ctx>/ | sort -u`.
- **Undeclared dependency (warning):** a Context calling one that its `@moduledoc` "Depends on:" doesn't list, or a Context with no such line.
- **Nested Context (warning):** a module below another Context whose non-schema functions are called from outside that Context.
- **Duplicated orchestration (warning):** the same sequence of Context calls in two or more LiveViews, controllers, or jobs; it belongs in one Context function (`docs/architecture.md` §7).
- **Impure schema (warning):** `import Ecto.Query` or `Repo.` inside a schema module.
- **Leaky query (warning):** a public Context function returning an `Ecto.Query` to the web layer.

### 3. Tech debt & static analysis

- **Duplication:** query fragments or `validate_*` pipelines repeated 3+ times across `lib/forka/`.
- **Bloated Contexts:** more than 20 modules or more than 40 public functions.
- **Static analysis:** `mix compile --warnings-as-errors` and `mix credo --strict` (categories mapped per conventions §3).
- **Domain contracts:** `mix doctor` — every module it reports below threshold.

### 4. Architecture guide

Apply the `docs/architecture.md` §13 review checklist. Report each unmet item that the checks above don't already cover as an `ARCH` warning.

---

## Context Health Score (0–100)

This is the **only** architecture rubric; `audit` uses it unchanged for Pillar 1. Each metric starts at its maximum and can't go below 0.

| # | Metric | Points | Deductions |
| :--- | :--- | :--- | :--- |
| 1 | **Boundary violations** | 25 | −10 per cross-context association, shared table, or cascading cross-context foreign key; −5 per web-layer `Repo` / `Ecto.Query` / `Ecto.Multi` use; −5 per cross-context schema alias; −5 per call into another Context inside a transaction |
| 2 | **Cycles** | 20 | −10 per compile-connected cycle or Context cycle |
| 3 | **Context size & cohesion** | 15 | −5 per Context with more than 20 modules or more than 40 public functions |
| 4 | **Coupling** | 15 | −5 per Context calling more than 6 other Contexts; −2 per undeclared dependency or nested Context (max −10) |
| 5 | **Duplication & static analysis** | 15 | −5 per pattern repeated 3+ times; −5 per compiler warning; −1 per Credo `design` / `refactor` issue (max −5) |
| 6 | **Domain contracts (`mix doctor`)** | 10 | −2 per module failing Doctor |

**Status:** 80–100 `Healthy`, 60–79 `Needs Attention`, below 60 `Critical Violations`. Any cross-context association, shared table, cascading cross-context foreign key, or cycle makes the status `Critical Violations` regardless of score.

---

## Standalone Report

1. `mkdir -p docs/tmp/architecture`
2. Collect the metadata (conventions §2).
3. Fill [`template.md`](template.md) and save it as `docs/tmp/architecture/YYYY-MM-DD_HH-MM-SS_<agent-slug>_architecture-audit.md`. Number findings `ARCH-XX` and `DEBT-XX` (conventions §5).

## When Delegated

- **By a code review:** run the xref and boundary checks on the diff and report violations as the review's findings (blockers for the matrix's "must not" column).
- **By `audit`:** run everything and return the score table and findings for Pillar 1.

## `--fix` Mode

Fix only the single or minor violations the user picks. Use the iteration loop while editing and finish with `mix precommit` (conventions §3). For three or more structural items, suggest planning the refactor as its own piece of work instead.

## Next Steps (standalone)

Link `docs/tmp/architecture/` and the report, then offer:
- **Fix the small items now** (`audit-architecture --fix`).
- **Plan a refactor** as its own piece of work, for 3+ boundary or debt items.
- **Record an ADR** (`document adr`) if a Context split or PubSub decoupling was decided.
