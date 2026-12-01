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

# Second round: re-review findings (2026-12-01, after c6505a5..f7def98)

## Fixed

- **M1 cancelled instance**: fixed. `_nextEventOccurrence` now skips
  occurrences whose `isCancelled` is set (the RECURRENCE-ID override's own
  STATUS), and keeps widening the window while everything found is cancelled.
  Test `a cancelled instance is not the next occurrence` (weekly series on
  today's weekday plus a cancelled override for today) fails before the fix.
- **L1 clock**: fixed. `assignedToMeEvents` is now a method taking `[now]`,
  like `personalOpenTasks`, and Home passes its `clock`. Test `the assigned
  events follow the clock Home passes in`.
- **L2 day granularity**: documented, no behaviour change. The getter's doc
  says the window is a day boundary, so an instance that ended earlier today
  still shows as "Today"; the fix is the wording, not the filter.

## Low, left for later

- **L3 cost**: not fixed. Skipping a series known to have ended (COUNT/UNTIL
  in the past) or caching per build is a change to the expansion path, not a
  trivial one, and there is no measured problem yet. Worth revisiting when
  event lists get large.
- **L4 event label tests**: not added. The New York negative offset, a
  DST-change day, an all-day event and a midnight-spanning event are correct
  by reading, but each needs its own fixture and a hand-checked expected day,
  which is more than a trivial edit; the task-label case is already pinned.
  Duplicate uids from two calendars still give duplicate row ids (unchanged).
