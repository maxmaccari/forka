# Forka context map and architecture audit

Baseline reviewed on 2026-11-21 at `27fd72c8d8dc136349616a1258cfbebaa1d8e54a` for [MAX-45](https://linear.app/maxmaccari/issue/MAX-45/establish-and-audit-forkas-architecture-baseline). The [shared architecture guide](architecture.md) defines the target architecture.

## Context ownership

| Context | Owns | Public API and observed dependencies |
| --- | --- | --- |
| [Games](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/games.ex) | `games`, `game_players`, `game_words`, and `events`. The per-game process holds a loaded aggregate. | Lists the public room directory and creates rooms, accepts lobby and match commands, returns scoped lobby and match read models, and manages room list, lobby, seat and match subscriptions. It reads the Words schema, and gets player names from `Players.list_players_by_ids/1` (MAX-88); it maps no Players table. |
| [Players](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/players.ex) | `players` and `players_tokens`. | Registers players, handles credentials, sessions, email changes and password resets, and soft deletes a player for the back office ([ADR 0003](adrs/0003-soft-delete-players.md)). `list_players_by_ids/1` gives other Contexts a player's name, a deleted player's included. It calls no other domain Context. |
| [Words](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/words.ex) | `words` and `categories`. | Holds the word rules (MAX-20): loads words and reports those left out, replaces the whole catalog when the release publishes it (MAX-29), builds the admin word and category changesets, counts and samples words for a match, lists categories, and previews and imports a CSV file of words for an admin (MAX-24). It calls no other domain Context. |
| [Backoffice](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/backoffice.ex) | `admins` and `admins_tokens`. | Handles admin registration, credentials, sessions, email changes, and password resets. It calls no other domain Context. The Backpex web resources access their Contexts' schemas under the [admin ADR](adrs/0002-backpex-admin-boundary.md). |

The runtime Context dependency graph has two outgoing edges from Games: to Players' public API, declared in its `@moduledoc`, and to Words' schema. Neither Context depends on Games. Backoffice is separate from the Backpex resources in the web layer.

## Guess command

1. [PlayerAuth](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka_web/player_auth.ex) resolves the session token through Players and assigns `current_player`. The [router](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka_web/router.ex) has player authentication routes. A future room LiveView will derive the actor from the authenticated session and pass a player scope to Games.
2. [Games.guess/3](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/games.ex#L221) accepts a game ID, player ID, and letter, then ensures the game process is available. [GameServer](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/games/game_server.ex#L206) serializes commands and delegates the decision to `Core.guess/3`.
3. [GameLogic](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/games/core/game_logic.ex#L78) checks match status and turn ownership, then applies the guess, updates the aggregate, and records events. Guess and event constructors currently read the clock. The shell should supply time and other nondeterministic inputs.
4. [Repository.save_game_state/1](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/games/repository.ex#L183) reloads and preloads the game, then uses one Ecto association update to persist the aggregate. It publishes the Backpex update after the write. The server then publishes a detail summary and sends a list update when its projection changes. On success it replies and retains the state returned by persistence.

Keep actor and membership enforcement in Games, with permission checks running against the same state used to decide the command. Keep aggregate writes and event inserts inside the Games transaction. Load external Context data beforehand and publish projections for each audience after commit. See the [process recovery ADR](adrs/0001-game-process-ownership.md).

## One seat per player

A player holds at most one seat: a `game_players` row in a room that is `:lobby` or `:playing` ([MAX-48](https://linear.app/maxmaccari/issue/MAX-48)). `Games.create_room/2` and `Games.join_room/2` refuse another with `{:error, {:already_seated, game_id}}`; `Games.current_seat/1` reads it and `Games.leave_and_join_room/4` moves it. The unscoped `Games.create_game/2` and `GameServer.join_room/2` are setup paths and do not apply the rule. Two joins at the same moment from one player are an accepted risk (no lock).

## Turn time limit

A room's owner picks 30, 60 or 90 seconds per turn, or no limit (`games.turn_seconds`,
`NULL` = no limit; new rooms 60, rooms from before MAX-79 `NULL`). While a match is in play
with a limit, `games.turn_deadline_at` holds the running turn's deadline, set by
`Core.TurnTimer.refresh_deadline/3` on every save. The room process arms a
`{:turn_deadline, deadline}` timer per new deadline; a timer whose deadline no longer
matches is refused as stale. A guess decides the deadline from the same clock sample
(`Core.guess_in_time/5`): after the deadline it is refused and the turn times out once.
At the deadline the turn passes with no rope lost (`:turn_timed_out`). On load, a passed
deadline times the turn out at once and the missed-turn streak goes on, so restarts and
reloads give no extra time. A match screen whose countdown reaches zero reads the match once,
which loads a stopped room. After half an hour of missed turns in a row the countdown pauses
(`NULL` deadline), the process stops, and open screens stop counting; the next load or move
starts a new countdown and the streak starts again. Deviation from `docs/architecture.md` §8
("scheduled jobs that read persisted timestamps"): there is no job queue, and the catch-up
on load reads the persisted deadline instead. Tests fix the time with `:games_clock_now`
(`Forka.Games.Clock`).

Known gap: a player whose seat is removed while their room is stopped (old rows without an
owner or seat) is dropped when the room next loads, so the next player can inherit the rest of
that turn's countdown (at worst losing that turn, never gaining time).

An offline player's turn (MAX-102): the room process subscribes to its room's presence topic and reads who has a match screen open on load, at every save and on every `presence_diff`, into the runtime-only `GameState.offline_ids` (never saved). While the player on turn is offline the deadline is at most 30 s away (`TurnTimer.offline_seconds/0`), with or without a limit; the shorter deadline wins. A player on turn who comes back gets a full turn (none without a limit). With every seated player who can take a turn offline there is no deadline and the match waits. The deadline timer and a guess read Presence again before they decide, so a change whose diff is still queued counts. The skip is the same `:turn_timed_out`, with `reason: "offline"`; it costs only the turn and leaves the missed-turn streak as it is, and only a real pause stops the room. A room process restart reads Presence again before its catch-up; there, an online player on turn whose running deadline is at most 30 s away gets a full turn, because nothing saved tells an offline countdown from a regular deadline (D-12).

## Who is connected

A seated player is online while one of their match screens is open (MAX-40).
`Forka.Games.Presence` (Phoenix.Presence, started in `Forka.Application`) tracks each
connected `MatchLive` process on a per-room topic built inside Games, keyed by the actor id
(`Scope.room_actor_id/2`, an account's or a guest's), with `online_at` in the meta. The
screen tracks itself once its match has loaded (`Games.track_match_presence/2`, which reads
the seat from the database); a closed tab or a lost socket ends the process and the entry
leaves by itself. A reload shows the mark for the moment between leave and join, with no
grace timer. Presence is runtime state: nothing is stored, and a room process restart does
not change it. The screen merges `Games.offline_players/2` (answered only to a viewer whose
own screen is tracked) into each `MatchView` (`offline?` on a player) and re-reads it on
every `presence_diff`; the persisted `match:<id>` topic never carries it. Several tabs of
one player count as one. Single node (ADR 0001). The room process also reads it to skip an offline player's turn (MAX-102, see Turn time limit); nobody keeps since when a player is offline.

## Room code

Every room has a six-character code (`games.code`, MAX-23) from Crockford's base 32
alphabet (digits and capitals without I, L, O, U), unique among existing rows. A room
keeps its code while its row exists, through rematches and archival; hard deletion from
the back office ends it, and a later room may draw the same code. `Repository.insert_game/3`
draws it from strong random bytes (`Forka.Games.RoomCode.generate/0`) once per insert
attempt and draws again on a clash, five times at most, in a savepoint when the caller
holds a transaction; rooms from before MAX-23 got theirs from the migration. A save never
writes it (`Game.state_changeset/2` does not cast it). `Games.find_room_by_code/1` reads
what a player typed (any case, separators dropped, O as 0, I and L as 1) and returns the
room id in any phase; `Games.join_room/2` decides whether the player may join. Trying
codes until one works is an accepted risk (no rate limit).

## Room directory

The room list reads pages of 60 (`Games.list_directory_rooms_page/1`, MAX-47), newest
first by `inserted_at`, then `id`. The cursor is the last room's `{inserted_at, id}`, so
rooms created in the same second are neither skipped nor repeated. Room list events carry
`inserted_at`, so an open list (`ForkaWeb.RoomDirectoryWindow`, pure) knows whether a room
belongs among the loaded ones or comes with a later page. Events that arrive while a page is
read wait and are merged with it. While only the first page is loaded a new room drops the
oldest one and the cursor moves up, so the next page brings it back; after a second page
nothing is dropped. No index serves this order: few rooms are open at once, because idle ones
archive themselves.

The search (`?q=`) is by room name only: a parameterised `ILIKE` with `%`, `_` and `\`
escaped, 60 characters at most, accents counted. `Games.room_directory_matching_names/2`
applies the same PostgreSQL predicate to live event names.

## Verified gaps

| Priority | Gap | Follow-up |
| --- | --- | --- |
| Before room and match routes | Player commands are scoped as of MAX-15: they take a `%Scope{}` as the actor, and GameServer and Core enforce membership, owner-only actions, and match phase. Since MAX-85 the unscoped match summary (`get_game_summary/2`), the per-game subscriptions (`subscribe_to_game/1`, `unsubscribe_from_game/1`) and `list_games/1` are gone: screens read `RoomLobby` and `MatchView` through scoped functions. `GameServer` still publishes the full `GameSummary`, with schema structs and event payloads, on the `game:<id>` topic, which only tests subscribe to. [Games API](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/games.ex#L144), [summary](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/games/game_summary.ex#L23) | Scoped commands landed in [MAX-15](https://linear.app/maxmaccari/issue/MAX-15/enforce-room-membership-and-owner-actions-on-the-server). Removing the `game:<id>` broadcast, which no screen reads, remains a separate follow-up. Define separate list and member projections. Test an unrelated player, owner-only commands, and the fields exposed to clients. |
| Before room and match routes | Games queries `Words.Word` directly, and `game_words.base_word_id` can nullify game data when a word is deleted. The Players side is closed (MAX-88): Games reads player names through `Players.list_players_by_ids/1`, a deleted player is soft deleted ([ADR 0003](adrs/0003-soft-delete-players.md)), and the three keys to `players` restrict. [dictionary query](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/games/repository.ex#L45), [migrations](https://github.com/maxmaccari/forka/tree/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/priv/repo/migrations) | Give Words a public data API and make `base_word_id` restrict, with deletion-behavior tests (its own ticket). |
| Before relying on room recovery | Startup reads the aggregate on the supervisor's startup path and the facade checks process existence before dispatch. Timeout can archive a game. The aggregate update uses no optimistic lock. [Startup](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/games/game_server.ex#L31), [dispatch](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/games.ex#L339), [timeout](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/games/game_server.ex#L258), [write path](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/games/repository.ex#L183) | Move loading into the child, make idle stop preserve persisted state, and test crash reload and concurrent start through the supervisor. Define stale-write handling before a multi-node rollout under [MAX-18](https://linear.app/maxmaccari/issue/MAX-18/choose-a-production-hosting-and-scaling-model-for-forka). |
| Domain cleanup | Rules obtain timestamps and shuffled order internally. Save casts the event association on every write. [Shuffle](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/games/core.ex#L217), [guess timestamp](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/games/schemas/guess.ex#L42), [event timestamp](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/games/schemas/event.ex#L70), [association update](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka/games/schemas/game.ex#L134) | Pass in time and random choices. Append new events in the same transaction as the aggregate write and test a full save/load round trip. |
| Web boundary cleanup | Player registration constructs a Players schema directly. [Registration](https://github.com/maxmaccari/forka/blob/27fd72c8d8dc136349616a1258cfbebaa1d8e54a/lib/forka_web/live/player_registration_live.ex) | Let Players build the initial registration changeset. |

`MIX_ENV=test mix xref graph --format cycles --label compile-connected` found zero cycles across 74 tracked files. The source scan covered runtime Context calls, schema and table ownership, foreign keys, and the gameplay write path. The existing audit fixes in `898b5da` and `8a665d1` already cover sibling survival on archive, concurrent reopening, turn-position persistence, and the admin game resource's edit restrictions.
