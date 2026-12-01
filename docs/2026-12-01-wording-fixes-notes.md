# Notes: wording branch fix findings (2026-12-01)

Per the brief: high and medium findings fixed first with failing tests, low
ones only when trivial and safe. Skipped or not-reproduced items are listed
here.

## Skipped / design calls

- **M2 "See all"**: skipped. Adding a See-all target to the Assigned card is a
  design call (the brief said to skip it and list it here). The card still
  caps at five rows; the title carries the true count.
- **L1 "Personal calendar" title**: left as "Personal calendar". The card
  lists loose events *and* loose dated tasks, so it is a calendar view rather
  than events only; keeping the calendar wording is the deliberate call. If
  tm prefers "Personal events", that is a one-line rename plus the
  `home-personal-calendar` key and tests.

## Not reproduced

- **M2 one uid in two blocks (KeyNav)**: not reproduced. A loose assigned item
  appears in several cards, but the keyboard cursor keys on the row `id`
  (`home-task-<uid>` vs `home-assigned-task-<uid>`), not the `uid`, and the
  "seen" set is built from items, not nav rows. A test
  (`a loose item in two cards keeps distinct nav rows`) pins this; no code
  change was needed.

## Low, no change

- **L2**: `ItemRow`'s docstring already states "nothing when empty", so the
  empty-note spacer behaviour is documented; no change.
- **L3**: the `isMine`/`assignedToMe*` contract divergence would be named in
  CLI/MCP docs, which live outside this branch; out of scope here.

## Implementation note

- `assignedToMeEvents` finds each event's next occurrence with a widening
  window (7, 30, 366, 3660 days) so sparse series far out are not missed
  while frequent series are not expanded far. A next occurrence beyond ~10
  years is not shown.
