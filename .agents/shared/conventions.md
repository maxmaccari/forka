# Forka Project Conventions

The rules this project's own skills (`.agents/skills/`) share, and the commands anyone uses to check a change here, whatever their tools. Skills cite a section as `conventions §N`. The numbers are stable ids with gaps on purpose: skills and other tools cite them, so add a section but never renumber one. Project rules (Generator-First, Context isolation, Phoenix 1.8, typespecs) live in `AGENTS.md`; skills cite its sections rather than copying them. The framework rules `mix phx.new` generates (Elixir, Phoenix, Ecto, HEEx, LiveView), the security directives (`security.md`) and the UI directives (`ui*.md`) live in `.agents/rules/` (AGENTS.md §8); Rust code also follows `.agents/shared/security-rust.md`. Wherever a skill says `AGENTS.md`, those rules count too.

---

## 2. Report Metadata

A report a skill writes under `docs/` starts with the frontmatter and header of that skill's `template*.md`. Fill them from the shell; never guess a value or leave a placeholder:

```bash
date -u +%Y-%m-%dT%H:%M:%SZ     # frontmatter `date` (UTC)
date +%Y-%m-%d                  # visible Date (local)
date +"%H:%M:%S %Z"             # visible Time (local, with zone)
git rev-parse --short HEAD      # Git Commit
git branch --show-current       # Branch
```

- **Agent:** the tool running the skill (`Claude Code`, `Codex`, ...), or your name when you write it by hand. Its kebab-case form is the `<agent-slug>` in filenames.
- **Model:** the name your tool reports. If you don't know it, write `unknown`; never invent one.
- **Where:** `docs/tmp/<folder>/YYYY-MM-DD_HH-MM-SS_<agent-slug>_<slug>.md`, relative to the current repo root (work may run in a git worktree). Create the folder first. `docs/tmp/` is git-ignored.

---

## 3. Verification Commands

`mix precommit` runs: `compile --warnings-as-errors`, `deps.unlock --unused`, `format`, `credo --strict`, `sobelow --config`, `deps.audit`, `doctor`, `dialyzer`, `coveralls`. Two consequences:

- It **rewrites files** (`format`, `deps.unlock --unused`), so read-only skills must never run it.
- **Dialyzer is slow** (minutes on a cold PLT, e.g. in a fresh worktree), so don't run it in an edit loop.

Use the set that matches the skill's mode:

**A. Read-only check suite** — audits, reviews, validation (`audit`, `audit-architecture`, a code review):

```bash
mix compile --warnings-as-errors
mix format --check-formatted
mix deps.unlock --check-unused
mix credo --strict
mix sobelow --config          # honours .sobelow-conf
mix deps.audit
mix hex.audit
mix doctor                    # honours .doctor.exs
mix coveralls                 # runs the test suite + coverage gate from coveralls.json
mix dialyzer                  # skip in quick modes; say so in the report
```

**B. Iteration loop** — while changing code (building, fixing a finding, `document`):

```bash
mix compile --warnings-as-errors
mix test path/to/file_test.exs[:LINE]
```

**C. Final gate** — once, at the end of any work that changed code and before asking for review: `mix precommit`. Fix what it reports, rerun until clean.

### Interpreting results

| Tool | Blocker | Warning |
| :--- | :--- | :--- |
| `compile --warnings-as-errors` | Any warning or error | — |
| `format --check-formatted` | — | Unformatted files |
| `credo --strict` | Issues in the `warning` category | `design`, `refactor`, `readability`, `consistency` |
| `sobelow --config` | High/Medium confidence findings | Low confidence findings |
| `deps.audit` / `hex.audit` | Any vulnerable or retired package | — |
| `doctor` | Module in `lib/forka/` below its doc/spec threshold (AGENTS.md §5) | — |
| `dialyzer` | Any warning (a `@spec` is wrong or code is unreachable) | — |
| `coveralls` | Failing test, or coverage below `minimum_coverage` | — |

- **Scope of a blocker:** `audit` and `audit-architecture` count every failure. A code review counts only the failures the change under review introduced; pre-existing failures never block a review.
- **Coverage target:** the only target is `minimum_coverage` in `coveralls.json`. Read it from the file; never hard-code another number.
- **Docs & typespecs:** `mix doctor` (configured by `.doctor.exs`, which already ignores `lib/forka_web/`, `Application`, `Mailer`, `Repo`) is the source of truth for `@moduledoc`, `@doc`, `@spec`, and `@type t()` in `lib/forka/`. Use its output instead of scanning by hand.
- **Running the server in a worktree:** linked worktrees get their own dev port (4100–4999); read it from `mix phx.server` output instead of assuming 4000.
- **Setting up a worktree:** `mix deps.get`, and copy `priv/plts/` from the original checkout, so Dialyzer doesn't build its PLT from scratch. The first compile starts from scratch, so it is slow. A skill that writes only Markdown reads `deps/` or runs `mix help` in the original checkout.
- **Dangerous commands** (§8): `mix ecto.reset`, `mix ecto.drop`, `mix ecto.rollback`, `mix deps.clean --all`. Never run one without asking. `mix ecto.migrate` is fine during the build and in a worktree's own database.

---

## 4. Test Data: ExMachina Factories

Tests build data with ExMachina through `Forka.Factory` (`test/support/factory.ex`), which `DataCase` and `ConnCase` import. Each Context keeps its factories in its own module, pulled into `Forka.Factory` with `use`:

```elixir
# test/support/factories/catalog_factory.ex
defmodule Forka.CatalogFactory do
  defmacro __using__(_opts) do
    quote do
      def product_factory do
        %Forka.Catalog.Product{
          title: sequence(:title, &"Product #{&1}"),
          # cross-context reference: plain UUID, no association
          author_id: Ecto.UUID.generate()
        }
      end
    end
  end
end

# test/support/factory.ex
use Forka.CatalogFactory
```

Phoenix generators (`phx.gen.context`, `phx.gen.live`, `phx.gen.auth`) create `test/support/fixtures/<context>_fixtures.ex`. Right after running one:
1. Move the fixture data into `test/support/factories/<context>_factory.ex` and `use` it in `Forka.Factory`.
2. Switch the generated tests to `insert/2`, `build/2`, and `params_for/2`.
3. Delete the fixtures file.

A new `*_fixtures.ex` file is a review finding.

---

## 5. Findings Format

Every report lists findings in one line format, so any reader or tool can triage them:

```markdown
- [ ] **[AUD-01]** `lib/forka/catalog.ex:42` — Title: explanation and fix.
```

- **ID prefixes:** `ARCH` / `DEBT` (`audit-architecture`), `AUD` (`audit`), `UX` (`audit-ux`), `F` (a code review). IDs are never renumbered.
- **Severity words:** `blocker`, `warning`, `nitpick`.
- **Open and closed:** an open finding is unchecked. A closed one is checked and tagged right after its ID: `[RESOLVED by <Agent> (<Model>)]`, `[REJECTED — <reason>]`, or `[SKIPPED]`.

---

## 6. Sub-Agents

Split work across parallel sub-agents only when it is broad (roughly 15+ relevant files, or 3+ independent areas) and your tool has them; otherwise do it in sequence. Give each one exact directories and the exact rules or commands to apply, say it is read-only, and require `path/to/file:LINE` for every claim. Wait for all of them before writing anything.

---

## 8. Safety

- Never commit, `git push`, or post anything to GitHub without the user's explicit confirmation in the current session.
- Never run the dangerous commands of §3 without asking. `mix ecto.migrate` is fine while building and in a worktree's own database.
- A read-only skill writes only to its own folder under `docs/tmp/`.

---

## 9. Architecture Quick Reference

Details and rationale live in `AGENTS.md` and `docs/architecture.md`; this is the checklist skills and reviewers apply.

- **Cross-context references (AGENTS.md §2):** no Ecto association (`belongs_to`, `has_one`, `has_many`, `many_to_many`) between schemas of different Contexts, and no schema over another Context's table — use `field :author_id, :binary_id` with an index. A database foreign key (`references/2` in a migration) to another Context's table must use `on_delete: :restrict`; any other `on_delete:` is a blocker.
- **Flat Contexts and calls (AGENTS.md §2, `docs/architecture.md` §7):** no nested Contexts. A Context calls only the public functions of Contexts listed in its `@moduledoc` "Depends on:", with no cycles, and never inside `Repo.transact/2` or an `Ecto.Multi`. The same orchestration repeated in several LiveViews or jobs belongs in a Context function.
- **Layering:** web modules (`lib/forka_web/`) call Context functions only — never `Forka.Repo`, `Ecto.Query`, `Ecto.Multi`, or another Context's schema internals.
- **UUIDs:** `binary_id` for every primary and foreign key.
- **Phoenix 1.8:** `<Layouts.app flash={@flash} current_scope={@current_scope}>`, `@current_scope.user` (never `@current_user`), existing `live_session` blocks, `stream/3`, `to_form/2`, `<.input>`, `<.icon>`.
- **HTTP:** `Req` only.
- **Structure, side effects, processes:** `docs/architecture.md`. Spec reviews, code reviews, and architecture audits apply its §13 review checklist.

---

## 11. Writing

Plain, brief English, in short sentences. A report says what was found, where (`file:line`), and what to do about it; nothing else.

---

## 14. Acceptance Tests

For a test that proves a requirement, such as a spec's acceptance criterion (`AC-03`) or edge case:

- **What gets a test:** a Context function's rules, a core module, a LiveView flow, a process lifecycle (`docs/architecture.md` §11). Changeset rules are tested through the Context functions that use them.
- **Names and values:** `test "AC-03: ..."`. Assert the returned fields, the exact error (`{:error, :not_found}`, the `errors_on/1` map), the rendered text, the broadcast message. `assert {:ok, _} = ...`, `assert result`, or `refute is_nil(...)` on its own passes with the wrong behavior.
- **Properties:** StreamData.
- **Data:** factories (§4).
- **Red:** written before the code, the test fails because the behaviour is missing: an `UndefinedFunctionError`, a failed assertion, or a compile error naming a module this change creates. Never loosen an assertion to make it pass.
