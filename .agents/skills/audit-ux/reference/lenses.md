# Lenses

Extra checks for kinds of product. Read only the sections Step 1 selected. They add questions; they never override the UI directives. Where a lens and a directive seem to disagree, the directive wins and the finding cites it.

## Finance

For budgets, accounts, transactions, payments, investments.

- **Every number says what it is:** currency, sign, period ("this month", "per year"), and whether it is planned or actual. Rounding is the same everywhere a total appears, and the parts add up to the total shown (§14.7 show the maths).
- **Consequences before commitment:** the person sees the effect of a change while making it (§14.8 live consequences), not after saving.
- **Protection follows the cost of the mistake (§14.3).** Reversible, frequent edits (recategorise, edit an amount) run at once and offer Undo; a confirmation modal there is a `warning`, not a safeguard. Irreversible or external steps (closing a period, sending money, deleting an account) are confirmed in a modal that names the object and the amount (§4.2). Missing that confirmation is a `blocker`.
- **No double effects:** a double click, a resubmit after a slow response or a reconnect never creates a second transaction. Check the button disables (`phx-disable-with`) and the server ignores the repeat.
- **Fresh or stale:** imported or synced data shows when it was last updated and what is still pending.
- **Input as people type it (§14.1):** locale formats (`1.234,56` and `1,234.56` per the locale), a leading minus or a "spent/received" toggle, arithmetic.
- **Privacy on screen:** balances and account numbers are marked `data-sensitive` so screenshots mask them; there is a way to hide balances where the app is used in public, if the profile asks for one.
- **Generated advice** (with the AI lens) is labelled as such, shows its inputs, and never reads as a verified fact.
- **Regulation:** if a screen looks like it raises a legal or compliance question, list it under "Your call" for an expert. Never state that something is or isn't compliant.

## Game

For games and strongly game-like apps. Points or badges on a non-game screen are not a game: skip this lens.

- **First minute:** a new player knows what to do and how, without a long tutorial. Controls are shown where they are used.
- **Agency:** choices look like choices, and their consequences are visible or explained afterwards. Irreversible choices say so before the player commits.
- **Flow and pacing:** menus, loading and confirmations don't interrupt play more than they must. Loading shows where it happens, without invented story text standing in for real content.
- **Continuity:** the player can leave and come back to the same place (save, resume, reconnect); history is readable; a failure doesn't lose progress.
- **Feedback:** every action has a visible effect within the turn, and the state of the game is readable at a glance.
- **Accessibility:** text size and contrast for long reading (§4.3 Reading), no time pressure the player can't adjust, reduced motion respected, every action reachable without a mouse.
- **Fairness:** no hidden costs or deceptive friction.
- Enjoyment, immersion and difficulty are hypotheses: put them under "To test with people" with the playtest question.

## AI and streaming

For screens where a model writes text, makes a suggestion or takes an action.

- **What is generated is marked,** and what is certain is not mixed with what is guessed. Wording doesn't claim more confidence than the system has.
- **Waiting:** feedback within a fraction of a second of the action; an honest indicator (no fake percentages); the person can keep reading or do something else while it works.
- **Measure, don't guess:** when timing matters, measure action-to-first-feedback, time to first useful content and time until the next action is possible, under a named condition (local dev, latency sim at N ms). Report the condition with the number.
- **Streaming output:** text appears in place without the page jumping; scrolling isn't hijacked while the person reads above; a clear "done" state; a **Stop** button reachable by keyboard while it streams.
- **Streaming and screen readers:** no `aria-live` on the container that streams (it would read every token). Announce once when the response is complete ("Response ready") through a polite status region, and keep the finished text in normal reading order.
- **Failures are told apart:** the model failed, the network dropped, or the person can fix something. Each has its own message and a Retry that keeps the person's input and context.
- **Control:** the person can review, edit, regenerate or reject the output. Automated actions are proposed and approved, and always undoable (§14.9).
- **Retries are safe:** a retry or regenerate doesn't charge twice, duplicate a turn, or advance state twice.
- **If streaming is only planned,** don't audit it; note the design points above only if the user asked for a design review.

## Realtime

For screens fed by PubSub, Presence or other live updates.

- **Updates don't steal focus or move the content under the cursor.** A row updating while the person edits it keeps their input.
- **Changes show where they happen (§4.1):** new items stream in, removed ones fade, counters tick.
- **Conflicts:** two people editing the same thing get a clear outcome, not a silent overwrite.
- **Connection state:** a lost connection is shown (the `phx-disconnected` styling), input is kept, and the screen catches up on reconnect without a manual refresh.
- **Optimistic updates** roll back visibly when the server refuses them.
