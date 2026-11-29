# ADR 0001 · Game process ownership and recovery

Status: accepted on 2026-11-29 for a single node. [MAX-18](https://linear.app/maxmaccari/issue/MAX-18/choose-a-production-hosting-and-scaling-model-for-forka) reopens it if Forka ever runs on more than one.

## Context

Games needs to serialize concurrent commands for each active match. It runs a transient `GameServer` per game under `Forka.GamesSupervisor` and persists the aggregate in PostgreSQL. Today the process is named through `:global`, guards its start with a `:global.trans` lock, and waits on some calls with no timeout. That machinery answers a cluster Forka does not have: it runs on one node, with no players yet.

## Decision

Forka runs on one node, and the code is written for one node.

- Games owns the process. A unique `Registry` names it and the `DynamicSupervisor` starts it by game ID.
- The child loads the last committed aggregate itself, so a crash or a deploy reloads from PostgreSQL.
- An idle child stops without a domain transition. If abandoned games must archive, a separate rule reads the persisted activity timestamps.
- No `:global` names, no cluster-wide locks, and no call without a timeout. `Registry` already makes a concurrent start safe on one node: the second start gets `{:error, {:already_started, pid}}`.
- Updates are published only after commit. A reconnecting client resubscribes and fetches a fresh projection.

## Consequences

- A match in progress survives a restart only up to its last committed state, and a deploy drops live connections. That is accepted before launch (`.agents/product-context.md`).
- Races that need a second node are not handled and are not tested.
- The `:global` naming and lock, and the `:infinity` call timeouts, come out in [MAX-62](https://linear.app/maxmaccari/issue/MAX-62). Until then they carry a check exception.
- Going to more than one node is a new decision, not a configuration change: MAX-18 must choose routing and supervisor placement, add a database-level concurrency check, and make a stale process reload before another attempt.
