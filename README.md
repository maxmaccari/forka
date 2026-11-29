# Forka

Install Node.js with npm on PATH before building assets.

To start your Phoenix server:

  * Run `mix setup` to install and setup dependencies
  * Start Phoenix endpoint with `mix phx.server` or inside IEx with `iex -S mix phx.server`

Now you can visit [`localhost:4000`](http://localhost:4000) from your browser.

## Design choices

Forka is a small multiplayer word game, and the code is meant to be read. These are the choices that shape it, each with where to look.

- **One node, on purpose.** The game runs on a single server, so there is no cluster code: one process per match, named in a `Registry` and reloaded from PostgreSQL after a crash or a deploy. See [ADR 0001](docs/adrs/0001-game-process-ownership.md).
- **The server decides.** A match lives in one process that takes commands in order and checks who may act. Browsers send commands and receive what happened.
- **Rules are plain functions.** The game rules take the current state and a command and return the new state and its events, with no database and no processes, so they are tested without either. The Context around them persists and publishes. Where the code still falls short of this (the rules read the clock, for one), the audit below says so.
- **Contexts with one-way dependencies.** Games, Players, Words and Backoffice each own their tables and expose a public API. Web code calls only those functions. The map and the known gaps are in the [architecture audit](docs/forka-architecture.md), and the target is the [architecture guide](docs/architecture.md).
- **The admin is a bounded exception.** The back office uses Backpex, which needs direct schema access; that stays inside `ForkaWeb.Admin`. See [ADR 0002](docs/adrs/0002-backpex-admin-boundary.md).
- **Generators and defaults first.** Authentication is `phx.gen.auth` as generated. The code prefers what Phoenix gives over custom machinery.
- **What it does not handle, and why.** Forka is pre-launch. The accepted risks (state lost mid-match on a deploy, races that need two tabs or two nodes) are listed in [`.agents/product-context.md`](.agents/product-context.md), so nobody builds or reviews for them by accident.
- **Checks instead of review comments.** CI runs the tests, browser tests of the main journeys, Credo, Dialyzer, Sobelow and Doctor on every pull request.

### Environment variables

Dotenvy loads `.env`, `.env.<env>`, `.env.local`, and `.env.<env>.local` in that
order. Test runs skip `.env.local`. Shell environment variables take precedence.
Keep shared defaults in the tracked files and personal values in the ignored
`.local` files. Read settings in `config/runtime.exs` with `env!/2,3`.

### Git worktrees

In development, the main checkout defaults to port 4000. A linked worktree
gets a default between 4100 and 4999 based on its path and shows its name and
port in the lower-left corner. Worktrees can pick the same default. If the
port is busy, set `PORT` to an available port, for example
`PORT=4555 iex -S mix phx.server`. In IEx, `o` opens the app and `m` opens the
development mailbox using the active port.

When HTTP tests enable the endpoint, the OS assigns an available port. Read
that port with `ForkaWeb.Endpoint.server_info(:http)`.

### Tidewave MCP (dev only)

In development, `ForkaWeb.Endpoint` exposes the Tidewave MCP server on localhost
at `http://localhost:<port>/tidewave/mcp` (`toolbar: false`, dev-only).

- **Claude Code:** `.mcp.json` uses `http://localhost:${PORT:-4000}/tidewave/mcp`
  (reads `PORT` from the environment and falls back to `4000`). In a linked
  worktree, export `PORT=<port>` or run
  `claude mcp add --transport http tidewave http://localhost:<port>/tidewave/mcp`.
- **OpenCode:** register the MCP server for the active port in your global
  config so the tracked `opencode.json` stays clean:
  `opencode mcp add --global --url http://localhost:<port>/tidewave/mcp tidewave`
  (omitting `--global` writes `mcp.servers.tidewave` into `opencode.json`;
  remove only that `tidewave` entry before committing).
- **Codex:** register the MCP server with the active port:
  `codex mcp add tidewave --url http://localhost:<port>/tidewave/mcp`
- **Antigravity:** add an entry to `~/.gemini/config/mcp_config.json` under
  `"mcpServers"`:
  `"tidewave": { "url": "http://localhost:<port>/tidewave/mcp" }`

### Code checks

Run `mix precommit` with PostgreSQL running. It compiles with warnings treated
as errors, formats the code, runs Credo, Sobelow, MixAudit, Doctor, and Dialyzer,
then runs the tests with ExCoveralls. The first Dialyzer run builds a local PLT.

GitHub Actions runs parallel checks (**Test**, **E2E**, **Lint**, **Security**,
**Doctor**, **Dialyzer**, **Assets**, and **Audit**) on pull requests and pushes to
`main`. Merging to `main` requires a pull request and all checks except **Audit**
and **E2E** to pass (enforced by the `main` branch ruleset). Pull requests labelled
only `documentation` (and docs-only pushes to `main`) skip CI.

Ready to run in production? Please [check our deployment guides](https://hexdocs.pm/phoenix/deployment.html).

The production endpoint uses `X-Forwarded-Proto` for HTTPS redirects and HSTS.
Run it behind a trusted TLS-terminating proxy that sets this header from the
original connection. Restrict access to the Phoenix listener to that proxy.

### E2E tests

Browser tests drive Chromium through [PhoenixTestPlaywright](https://hexdocs.pm/phoenix_test_playwright) to verify JavaScript hooks, CSP, and multi-player live updates (`test/forka_web/e2e/`). `mix test` and `mix precommit` skip them. Install Playwright and Chromium once per worktree, then run `mix test.e2e`:

```bash
npm --prefix assets ci --include=dev
npm --prefix assets exec -- playwright install chromium
mix test.e2e
```

Rerun one test with `mix test.e2e test/forka_web/e2e/room_directory_test.exs:7` (plain `mix test path:line` does not start the Playwright driver or rebuild assets).

## Learn more

  * Official website: https://www.phoenixframework.org/
  * Guides: https://hexdocs.pm/phoenix/overview.html
  * Docs: https://hexdocs.pm/phoenix
  * Forum: https://elixirforum.com/c/phoenix-forum
  * Source: https://github.com/phoenixframework/phoenix
