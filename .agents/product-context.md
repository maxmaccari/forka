# Product context: Forka

- **Stage:** pre-launch. A casual multiplayer word-guessing game and a portfolio project. No real players yet.
- **Runs on:** one node. One operator and one admin, both the owner.
- **What matters:** a player can sign up, join a room and finish a match. The code stays small and idiomatic Phoenix, because people read it.
- **Accepted risks:**
  - `phx.gen.auth` defaults for sessions, tokens and sign-in.
  - In-memory game state is lost on a deploy or a crash.
  - Admin edge cases (deleting an account that owns a room, and the like) are handled by refusing the action or by hand.
  - Races that need two tabs, sub-second timing or more than one node.

Reviews read this file (`review-changes`, Step 1). Nothing on the accepted list blocks a merge. Change a line here when the product's stage changes: at launch, with a second node, with real users.
