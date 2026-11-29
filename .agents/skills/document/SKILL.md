---
name: document
description: >-
  Use when asked to write an Architecture Decision Record, document a finished feature,
  or fill missing @moduledoc, @doc, @spec, or @type t() in Forka's domain code
  (document, document adr, document code). Writes one-page
  ADRs, only for one-way doors, to docs/adrs/, fixes what mix doctor reports in lib/forka/, and updates README.md.
---

# `document` — ADRs & Documentation

After implementation and review (or when a spec names a one-way door, before its build), you:

1. **Write Architecture Decision Records** in `docs/adrs/` for one-way doors only — one page each: the *why*, the options, and the consequences.
2. **Complete domain documentation** — `@moduledoc`, `@doc`, `@spec`, `@type t()` in `lib/forka/` (AGENTS.md §5) — and update `README.md` for user- or operator-facing changes.

Shared rules (metadata, verification, safety, writing), cited as conventions §N: this project's `.agents/shared/conventions.md`.

---

## Rules

1. **Never remove or weaken existing docs.** Comments and docs may hold intent the code doesn't show. Improve them; don't strip them.
2. **Domain scope only** (AGENTS.md §5). Required in `lib/forka/`: `@moduledoc` on every module, `@type t()` on every schema, `@doc` + `@spec` on every public function. Not required in `lib/forka_web/` or boilerplate (`Application`, `Mailer`, `Repo`, `Router`, `Endpoint`, `Telemetry`). `mix doctor` (configured in `.doctor.exs`) is the checker — work from its output.
3. **ADRs explain why, in one page** (about 60 lines), grounded in Elixir/Phoenix/BEAM trade-offs and `AGENTS.md`, not just what was built. Rules belong in `AGENTS.md` or `docs/architecture.md`, never in an ADR: an ADR records one decision.
4. **Document tested behavior only.** Write `@doc` / `@spec` only for functions whose behavior passing tests confirm.
5. **No doctests for database-backed modules.** Context and schema examples need a scope and a database, so they are illustrative (the Phoenix generator style). Never add a `doctest` line for these modules. Pure helper modules with self-contained examples may be doctested.
6. **Sequential ADR numbers.** List `docs/adrs/` first and take the next number.

---

## Modes

- **`document`** — look at recent changes (`git diff --name-only main...HEAD`, `git status --short`) and the spec and research behind them; fill domain docs; write an ADR if a trigger below applies.
- **`document adr [topic | docs/specs/<spec>.md]`** — write one ADR.
- **`document code [path]`** — fill domain docs for `lib/forka/` or the given path.

---

## When to Write an ADR

Only for a **one-way door**: a decision that is costly to undo once code and data depend on it. A two-way door (easy to change later) is one line in the spec's decisions, never an ADR.

| Trigger | ADR? |
| :--- | :--- |
| A new Context boundary, or a cross-Context foreign key and its delete rule | **Yes** |
| A migration that changes existing data, or a schema shape hard to migrate away from | **Yes** |
| A public contract others will depend on (an API, a webhook, a stored format) | **Yes** |
| The security model: authentication, authorization, `live_session` or `Scope` design | **Yes** |
| A new Hex dependency or infrastructure tool | **Yes** |
| An OTP process, an external API integration, a prompt design, a provider choice | **Only** if it is hard to undo; otherwise a line in the spec is enough |
| Routine CRUD, a UI change, an internal function shape | **No** |

---

## Step 1: Discover

1. Find new or changed modules under `lib/forka/` (`git status --short`, `git diff --name-only main...HEAD`).
2. Read the related spec (its decisions, and what was built differently) and research for context and the alternatives considered.
3. List `docs/adrs/` for the next ADR number.

## Step 2: Fill Domain Documentation

1. Run `mix doctor` and use its report as the to-do list (plus any changed module whose docs are now wrong).
2. For each module:
   - **Context modules:** `@moduledoc` with the Context's responsibility, boundaries, and main function groups. Every public function gets `@doc` (summary, parameters, `{:ok, _}` / `{:error, _}` returns, examples) and an exact `@spec`.
   - **Schemas:** `@moduledoc` with purpose and fields; `@type t() :: %__MODULE__{...}`; `@doc` + `@spec` on every changeset function.
   - **OTP modules:** `@moduledoc` including a `## Why a process?` section, the state shape, and usage.

**Context pattern:**
```elixir
defmodule Forka.Catalog do
  @moduledoc """
  Manages the product catalog: products, their prices, and availability.

  This is the public API for the catalog: LiveViews and controllers call these functions
  instead of `Forka.Repo`. References to other Contexts (such as `author_id`) are
  plain UUIDs.
  """

  @doc """
  Creates a product owned by the scope's user.

  Returns `{:ok, product}` on success or `{:error, changeset}` when validation fails.

  ## Examples

      iex> create_product(scope, %{title: "Espresso Machine"})
      {:ok, %Product{}}

      iex> create_product(scope, %{title: ""})
      {:error, %Ecto.Changeset{}}

  """
  @spec create_product(Scope.t(), map()) :: {:ok, Product.t()} | {:error, Ecto.Changeset.t()}
  def create_product(%Scope{} = scope, attrs) do
    # ...
  end
end
```

**Schema pattern:**
```elixir
defmodule Forka.Catalog.Product do
  @moduledoc """
  A product listed in the catalog.

  ## Fields

    * `:author_id` - UUID of the user who created it (cross-context reference, no association)
    * `:title` - required title
    * `:synopsis` - short product description
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @type t() :: %__MODULE__{
          id: Ecto.UUID.t() | nil,
          author_id: Ecto.UUID.t() | nil,
          title: String.t() | nil,
          synopsis: String.t() | nil,
          inserted_at: DateTime.t() | nil,
          updated_at: DateTime.t() | nil
        }

  # ...
end
```

## Step 3: Write the ADR

1. Collect the metadata (conventions §2).
2. Fill [`template-adr.md`](template-adr.md) and save it as `docs/adrs/ADR-<NNN>-<kebab-case-title>.md`.
3. If it replaces an earlier ADR, set the old one's status to `Superseded by ADR-<NNN>`.
4. **Status `Accepted` from the start** when the spec that names the decision is approved; write it in the same pull request. `Proposed` only when the user asks for a separate decision. Never make an ADR wait on another document's approval.
5. **An accepted ADR is never edited** except for its status. To change part of it, write a new ADR and add one line to the old one: "Rules 7 and 8 superseded by ADR-<NNN>".
6. **No implementation detail:** index names, `Ecto.Multi` steps, migration order and function shapes go in the spec or the code. The ADR keeps the decision, why, what lost (one line per option), and the consequences.

## Step 4: Verify

If any `.ex` file changed:
1. `mix compile --warnings-as-errors`, `mix doctor`, and the affected tests (conventions §3B).
2. `mix precommit` — Dialyzer checks the new `@spec`s; fix the code or the spec when it complains, never the warning.

## Step 5: Summarize & Offer to Commit

In your reply:
1. Link `docs/adrs/` and any new ADR.
2. Summarize in tables:
   - `@moduledoc` / `@type t()` added or updated (module, file)
   - `@doc` / `@spec` added or updated (function, module)
   - ADRs created (number, title, status)
   - `README.md` changes
3. Confirm `mix precommit` passed (or list what failed).
4. Offer to commit, and commit only if the user says so (conventions §8). If `docs/roadmap.md` exists, remind the user to mark the feature done there.
