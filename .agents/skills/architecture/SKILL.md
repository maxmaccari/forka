---
name: architecture
description: >-
  Use when planning, building or reviewing domain code in Forka (a Context, schema,
  migration, rules module, process, job, or a LiveView that calls a Context), so the
  structure is decided before the code and checked before review (architecture design |
  check | review). Applies docs/architecture.md, AGENTS.md, .agents/rules/ and the ADRs, and
  writes a short architecture note for the plan and the pull request. Not for UI markup,
  tokens or components: those follow the UI directives.
---

# Architecture

Apply the project's architecture guide at the two moments it prevents rework: before the first
file is written, and before the work goes to review. The guide holds the rules; this skill
says when to read which part and what to write down.

## What to read

This skill is Forka's own: it lives in `.agents/skills/architecture/` and the project
may change it. The rules it applies are `docs/architecture.md`, `AGENTS.md` (§1 generators,
§2 Contexts, §4 bottom-up flow, §5 types and docs), `.agents/rules/` (`elixir.md`, `ecto.md`,
`phoenix.md`, `liveview.md`, `html.md`, `security.md`), and the ADRs in `docs/adrs/`.

| Read | When |
| :--- | :--- |
| The guide's short version, §1 Layers, §2 The Complexity Ladder | Always. |
| §3 Context API, §4 Functional Core, §5 Shell Pipeline, §6 Data Shapes | New or changed Context functions, rules, commands. |
| §7 Crossing Context Boundaries | The work reads or writes data another Context owns, or adds a foreign key. |
| §8 Processes | A GenServer, Task, supervisor, timer, registry or cache. |
| §9 Web Layer | A LiveView, controller or channel. Markup and classes follow the UI directives. |
| §10 External Services | HTTP, an LLM, mail, storage, configuration. |
| §11 Testing, §12 Types and Docs | Always, before the first test. |
| §13 Review Checklist | `check` and `review`. |
| The ADRs | When the work touches a Context an ADR names; an ADR wins over the guide's default. |

Section numbers are the guide's. If the project's guide numbers them differently, use its
headings.

## Modes

### `design`: before the first file

For whoever plans or builds the change, a person or an agent, after reading the ticket or spec and
the code it touches. Answer these from the guide, and write the answers down as the
**architecture note** (below). Each answer names the section that decides it.

1. **Which Context owns this?** An existing one, or a new one with its reason. Never a
   `services` layer, never logic in the web layer (§1, §7 "Where orchestration lives").
2. **Which level of the ladder, and which trigger?** (§2). Name the trigger from the table.
   No trigger: Level 1, generators first. Moving an existing Context up a level, or to Level
   3 or 4, is a decision for the owner and an ADR: stop and ask, do not build it.
3. **Which files?** New and changed, by the layout of §2 for that level.
4. **What crosses a Context boundary?** Each call (it must follow a dependency the caller's
   `@moduledoc` declares, one way, outside a transaction) and each reference (a plain
   `:binary_id`, `on_delete: :restrict`) (§7). None: say "nothing crosses".
5. **Where does each side effect go?** Database writes, broadcasts, jobs, HTTP: place each in
   the pipeline order of §5 (validate → load → decide → persist → publish → respond).
6. **Any process?** The runtime need it serves, from §8's list. "To organize code" or "to
   hold data" is not one: use a module and the database.
7. **Who may do it?** The `%Scope{}` rule and where it lives (§3).

Something the guide doesn't settle, or two sections that disagree for this case: that is a
question for the owner, with your recommendation. Do not pick silently.

### `check`: before asking for review

Before asking for review, once the project's checks pass (`mix precommit`). Walk §13 of the guide against the diff
(`git diff <base>...HEAD`), one line per item: `pass`, `n/a`, or `fail` with `file:line`.
Then run the two boundary checks:

```bash
mix xref graph --format cycles --label compile-connected   # must print no cycles
grep -rnE "Forka\.Repo|Repo\.|Ecto\.Query|Ecto\.Multi|import Ecto\.Query" lib/forka_web/
```

A hit on a changed line is a `fail`, except under the admin exception of §9 that an ADR
records. These are the checks of the `audit-architecture` skill; when the project
has the `boundary` library or architecture checks of its own, run those too.

Fix every `fail` before asking for review. A `fail` you believe is right for this case is not
yours to keep: ask the owner, and record the answer in the note as a deviation. Then update
the architecture note to what was built.

### `review`: for the reviewer

Read the architecture note first, then the diff.

1. **The note against the guide.** Is each answer the one the guide gives for this work? A
   wrong level or a wrong owner is one finding, on the note, not twenty on the code.
2. **The code against the note.** Does the diff do what the note says? A boundary crossed, a
   process or a side effect the note doesn't list is a finding.
3. **§13**, on the changed lines only.

Every architecture finding cites the guide's section or line (`docs/architecture.md` §8, or
`:290`), or the ADR. A finding with no rule behind it is a preference: label it a suggestion.
No note on a change that adds a Context, a process or a cross-Context call: ask for it once,
as one finding, before reviewing structure.

## The architecture note

Five to ten lines, in the plan when there is one, and in the pull request body under
`## Architecture`. Skip it for a change that touches no domain structure (copy, styles, a
test, a one-line fix): write "Architecture: no structural change".

```markdown
## Architecture
- Context: Sessions (existing). Level 3 → unchanged (§2).
- Files: sessions.ex, sessions/turn_rules.ex (new, pure), sessions/session.ex.
- Crosses: Sessions → Stories.get_story!/2, declared, outside the transaction (§7).
- Side effects: insert turn + job in one transaction, then broadcast (§5).
- Process: none.
- Scope: only the session's owner may act; checked in TurnRules.allowed?/2 (§3).
- Deviations: none.
- Check: §13 all pass or n/a; no cycles; no Repo in web.
```

## Precedence

1. An ADR, for the Context it names.
2. The project's `AGENTS.md` hard rules and `docs/architecture.md`.
3. The framework rules in `.agents/rules/`.
4. The pattern the surrounding code already follows, where the guide is silent.
5. Phoenix, Ecto and LiveView docs for the rest.

## Changing this skill or the guide

A rule that proved wrong or missing for Forka: change `docs/architecture.md` or this
skill here, in a pull request, and record a one-way door in an ADR. The skill
belongs to this repository: it does not depend on any contributor's own tools or workflow.
