# ADR 0003 · Deleting a player is a soft delete

Status: accepted (MAX-88, owner decision of 2026-12-14)

## Context

Games tables reference `players` (`games.owner_id`, `game_players.player_id`, `game_words.finished_by_id`). Their foreign keys cleared or deleted game data when the back office deleted a player, so a Room's history changed with no rule in Games deciding it. `docs/architecture.md` §7 allows a foreign key to another Context's table only with `on_delete: :restrict`, and asks that a deletion another Context still references be designed explicitly.

## Decision

- Deleting a player sets `players.deleted_at`; the row stays. `Forka.Players.delete_player/2` requires a back-office admin `%Forka.Scope{}` and performs it. Only the back office calls it, after `Forka.Games.remove_player_from_games/1`.
- The deleted player's email is set to `NULL` (`nil`; `players.email` allows `NULL` while keeping its unique index for active accounts): the address is free for a new account and no longer stored. The username stays: it is the name the player leaves in Rooms and Matches, and its unique index keeps a new player from taking it.
- Every session and email token of the player is deleted and `live_socket_id` is keyed by the player (`players_sessions:<id>`), so deleting a player disconnects all of their open pages even when a token row was removed earlier; signing out or changing the password also disconnects all of that player's open pages. Every Players lookup ignores a deleted player, so they cannot log in again.
- A player seated in a room in the lobby or in play is removed from that seat, as before. Finished Matches, archived Rooms and their history keep the player, shown with their username.
- The Games keys to `players` become `on_delete: :restrict` (MAX-88, second pull request), and Games reads player names through `Forka.Players.list_players_by_ids/1`.

## Consequences

- A deleted account cannot be restored with its email: the address is gone. An undelete would need a new email.
- A deleted player's username is never free again.
- A hard delete of a player Games still references fails at the database.
- The back office lists only players who are not deleted.
