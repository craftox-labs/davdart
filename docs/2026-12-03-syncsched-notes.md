# Sync scheduling notes

Branch `syncsched` from `main`. The first schedule was committed in
`e7f7c48` (red tests), `42f0b0e` (scheduler), `05b0b2a` (pass outcome),
`27e9105` (app wiring) and `f853a3b` (notes). The review fixes are in
`d87764e` (fake clock injection), `2a46500` (red AppState tests),
`f17a739` (source-change wiring) and `737b2e7` (pass bookkeeping).

## What the schedule does

`apps/app/lib/state/sync_scheduler.dart` is a pure Dart class with an injected
clock, one-shot timer factory, sync callback and source guards. Its period
constants are at the top of the file: 5 minutes healthy, 30 seconds minimum
between a completed pass and a resume pass, 30 minutes maximum backoff. A
failed pass doubles the periodic gap; the next success restores 5 minutes.
No timer is started while another pass is running: a tick landing during a
pass is rescheduled a full period later, while `WorkspaceSession.syncAgain`
keeps handling edits that land mid-pass. Backoff changes the periodic timer;
the resume check keeps the brief's literal 30-second threshold.

The source in front is captured when a schedule starts. Every callback checks
that it is still the source, still connected and not stale, so a late timer for
a Space that was left cannot touch the replacement. Pause cancels both
timers; Space switch, sign-in/sign-out, connect and disconnect replace or stop
the schedule; state disposal stops it for good. Local-only and
`EmptyNoteSource` sources fail the `SpaceNoteSource && connected` guard and
never schedule.

`openSpace` (`_openCurrent`), the sign-in source replacement and `signOut` now
call `sourceChanged()` instead of `pause()`/`resume()`. That keeps the real
foreground/background state: opening a Space while the app is paused leaves no
timer running, and the AppState future does not wait for a pass the source
change starts. The swap still happens after `load()`, so no scheduled pass
races the load's own hooks. `sourceChanged()` resets the new Space's
last-pass time and backoff, and a pass that began for the old Space returns
without recording a time, changing backoff or re-arming the new Space's
timer.

`AppState.sync()` delegates to the scheduler, so manual, load, connect and
edit-triggered passes all update the same last-completed-pass time. It
returns null when no pass started: `WorkspaceSession.syncPass` reports null
for a missing/disconnected source or a pass skipped because one is already
in flight, and the scheduler leaves `_lastPass` and `_backoff` untouched for
that result. `syncAgain` still triggers one retry inside one scheduler pass;
the retry loop keeps any failure from an earlier iteration, both for the
backoff and for the visible message. No sync message, dialog or toast changed
outside that case.

`apps/app/lib/ui/app.dart` starts the schedule when the shell mounts, pauses
it for every non-resumed lifecycle state and resumes on `resumed`. On web,
`browser_visibility_web.dart` also watches `visibilitychange`; the stub is a
no-op off web. The listener is removed on dispose.

## Edits: what was found, and the decision

Note saves/deletes and task/event edits already call `sync()` when the save
worked and the source is connected (`apps/app/lib/state/app_state.dart`:
`_edit` and the `_editTasks`/`_editEvents` wrappers at the former lines 2914,
4029 and 4685). Bulk edits use the same note path. Those passes are immediate,
not debounced, so they already satisfy the brief's item 3 without doubling
up: a pass started by an edit reschedules the tick, and a tick during a pass
is rescheduled rather than starting a second pass.

`SyncScheduler.edited()`, `_editTimer` and `kEditDebounce` are gone along with
the fake-time test that only exercised that dead path. Wiring debounced edits
instead would mean replacing the direct `sync()` calls, not adding a second
trigger.

## Left as notes

- L3: `rebaseDrafts` only touches drafts whose title and body match what was
  loaded (`NoteDraft.dirty` reads the live controllers), so typed text is not
  clobbered. A clean, focused draft can be updated by an unprompted pass;
  `setText` in `note_draft.dart` keeps the existing caret, clamped to the new
  text. Not runtime-verified: no browser check was requested.
- L4: `moveToSpace` and the bulk actions still do not set `syncing` around
  their copy/delete sequence, so a tick can run a pass on the source Space
  mid-action and `_setNotes` can prune the bulk selection. This is pre-existing
  behaviour for manual Sync, now reachable periodically; left unchanged as a
  low-risk item. The move's copy-then-delete order and the undo path were
  checked in `workspace_session.dart` and `app_state_bulk.dart`.
- Whether resume should honour a failure backoff longer than 30 seconds. The
  brief gives both rules; this keeps the explicit resume rule and applies
  backoff only to the interval.
- The web `visibilitychange` file is analysed but not runtime-verified; the
  task forbids browser checks.
- `lastPassOk` treats sync-token/REPORT errors and failed component loads as
  failure. A conflict resolution still counts as success, as its message says
  the sync completed.

## Verification

Tests were committed red before each fix: `e7f7c48` ran without a scheduler,
and `2a46500` specified the AppState wiring fixes before `f17a739`/`737b2e7`.
`apps/app/test/support/fake_sync_clock.dart` supplies a manually advanced
clock and one-shot timers; the new AppState tests inject both through
`AppState(clock:, timer:)`, so no test starts a real scheduler timer. They
cover a backgrounded Space switch, an open that does not await a gated pass,
a skipped pass leaving backoff alone, a new Space's backoff, a late failing
pass from the old Space, a failed first `syncAgain` loop, and no-Shell
sign-out/connect. All fake timers are cancelled or fired at the end.

Passed with `flutter test --no-pub -j 1` from `apps/app`: 501 tests in
`sync_scheduler_test.dart`, `app_state_sync_schedule_test.dart`,
`one_report_sync_test.dart`, `state_sync_space_switch_test.dart`,
`tab_scope_sync_test.dart`, `session_lifecycle_test.dart`,
`workspace_session_test.dart`, `app_test.dart`, `design_rules_test.dart`,
`bulk_state_test.dart`, `events_state_test.dart`, `scope_state_test.dart`,
`state_review_fixes_test.dart`, `tasks_state_test.dart`,
`spaces_fresh_start_test.dart`, `gone_space_remove_test.dart`,
`calendar_places_test.dart`, `open_menu_test.dart`, `draft_rebase_test.dart`,
`component_spaces_test.dart`, `bulk_ui_test.dart`, `files_polish_test.dart`,
`full_page_test.dart`, `home_page_test.dart`, `panel_tags_drawer_test.dart`,
`scope_panel_test.dart`, `server_delete_test.dart` and
`space_catalog_remove_test.dart`.

`flutter analyze --no-pub` reports only the two pre-existing
`deprecated_member_use` infos in `dialog_layout_test.dart` and
`stat_tiles_test.dart`. No push, browser, dev server or real network check
was made.
