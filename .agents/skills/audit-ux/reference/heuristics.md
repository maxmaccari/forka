# UX criteria

Questions to investigate, not proof of anything. The directive section in each row settles the answer when it covers the case; cite it in the finding. Criteria 1–10 are Jakob Nielsen's ten usability heuristics, under their own names; 11–15 are this kit's additions.

## Nielsen's ten heuristics

| # | Heuristic | Ask | Settled by |
| :--- | :--- | :--- | :--- |
| 1 | Visibility of system status | After every action, can the person tell it started, worked or failed, without guessing? Is background work visible where it happens? | §4.1, §7 (Async), §13.5 |
| 2 | Match between the system and the real world | Are labels in the person's words, not the schema's (`upcoming`, `user_id`)? Are units, currencies and dates explicit? | §4 rules 11, 13 |
| 3 | User control and freedom | Can they cancel, go back, undo, close, and leave a flow without losing work? | §14.3, §7 (modal) |
| 4 | Consistency and standards | Does the same action look and behave the same on every screen? Do the primitives and tokens follow the directives? | §0, §5, §9 greps |
| 5 | Error prevention | Are irreversible actions confirmed with the object named? Do fields accept what people type (locale formats, arithmetic)? | §4.2, §14.1, §14.3 |
| 6 | Recognition rather than recall | Are options, current filters and state on screen, or must the person remember them? Do filters live in the URL? | §7 (URL state), §14.5 |
| 7 | Flexibility and efficiency of use | Can the frequent task be done quickly, with the keyboard, with smart defaults, without hiding what a newcomer needs? | §14.2, §14.4, §14.11 |
| 8 | Aesthetic and minimalist design | One primary element and one primary action per screen? Does anything compete for attention without earning it? | §0.3, §2.1, §13.9 squint test |
| 9 | Help users recognize, diagnose, and recover from errors | Does each error say what happened and how to fix it, next to the cause, keeping what was typed? | §4 rule 12, §4.1, §7 (Forms) |
| 10 | Help and documentation | Where a task is new or rare, is guidance in context (empty states, hints), not in a separate manual? | §4.1 (Empty states), §14.10 |

## Kit additions

| # | Criterion | Ask | Settled by |
| :--- | :--- | :--- | :--- |
| 11 | Accessibility (WCAG 2.2 AA) | See the checklist below. | §3.3 focus, §9, `check_contrast.exs` |
| 12 | Phone use | Does every task work at 375px and reflow at 320px without horizontal scroll? Are targets at least 44px? Does the soft keyboard hide the field or the submit button? | §9, §10 |
| 13 | Perceived performance | Does feedback appear at once (`phx-disable-with`, `phx-*-loading`)? Do skeletons match the content's size, so nothing jumps when it loads? | §4.1, §7 |
| 14 | Trust and transparency | Are consequences stated before the action? Are totals explained (§14.7)? Is automated or generated content marked and reviewable? | §14.7, §14.9 |
| 15 | End-to-end task success | Following the primary task from the first screen, does the person reach done without help? Count steps, dead ends and places they must remember something. | Step 1's tasks |

## WCAG 2.2 AA: what to check by hand

axe covers the machine-checkable part. These need a person or the probe:

- **Keyboard (2.1.1, 2.1.2):** every action works with Tab, Enter, Space, arrows and Esc; no trap. Single-key shortcuts can be turned off (2.1.4, §14.4).
- **Focus order and visibility (2.4.3, 2.4.7):** order follows reading order; the focus ring is visible in both themes.
- **Focus not obscured (2.4.11, new in 2.2):** a focused element is never fully hidden by a sticky header, a toast or a cookie bar.
- **Target size (2.5.8, new in 2.2):** WCAG's floor is 24 by 24 CSS px; the UI directives ask for 44px (§9). Report under 24 as a WCAG failure, 24–43 as a directive warning. Inline text links are exempt.
- **Dragging (2.5.7, new in 2.2):** anything done by dragging also works with single clicks or taps.
- **Redundant entry (3.3.7, new in 2.2, level A):** a flow doesn't ask for what the person already entered in it.
- **Accessible authentication (3.3.8, new in 2.2):** login needs no puzzle or memory test; paste and password managers work.
- **Consistent help (3.2.6, new in 2.2, level A):** help links sit in the same place on every page.
- **Resize and reflow (1.4.4, 1.4.10):** text at 200% zoom and a 320px-wide viewport lose no content or function.
- **Status messages (4.1.3):** saved, copied, deleted and errors after submit are announced (`aria-live` or `role="status"`) without moving focus.
- **Contrast (1.4.3, 1.4.11):** text 4.5:1 (3:1 large), controls and fills 3:1, in both themes. `check_contrast.exs` covers the tokens; check images and text over images by eye.
- **Not by colour alone (1.4.1):** status and errors carry a word or an icon too.
- **Motion (2.3.3, AAA, but the UI directives require it):** decorative motion stops under `prefers-reduced-motion` (§4.1).
