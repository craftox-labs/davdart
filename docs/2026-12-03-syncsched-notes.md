# Sync scheduling notes

Branch `syncsched` from `main`. Commits: `e7f7c48` (red tests), `42f0b0e`
(scheduler), `05b0b2a` (pass outcome), `27e9105` (app wiring).

## What the schedule does

`apps/app/lib/state/sync_scheduler.dart` is a pure Dart class with an injected
clock, one-shot timer factory, sync callback and source guards. Its period
constants are at the top of the file: 5 minutes healthy, 30 seconds minimum
between a completed pass and a resume pass, 3 seconds edit debounce, 30 minutes
maximum backoff. A failed pass doubles the periodic gap; the next success
restores 5 minutes. No timer is started while another pass is running: the tick
is dropped and the next one is scheduled, while `WorkspaceSession.syncAgain`
keeps handling edits that land mid-pass. Backoff changes the periodic timer; the
resume check keeps the brief's literal 30-second threshold.

The source in front is captured when a schedule starts. Every callback checks
that it is still the source, still connected and not stale, so a late timer for
a Space that was left cannot touch the replacement. Pause cancels both timers;
Space switch, sign-in/sign-out, connect and disconnect replace or stop the
schedule; state disposal stops it for good. Local-only and `EmptyNoteSource`
sources fail the `SpaceNoteSource && connected` guard and never schedule.

`AppState.sync()` now delegates to the scheduler, so manual, load, connect and
edit-triggered passes all update the same "last completed pass" time. The pass
returns `session.lastPassOk`, a new flag set from the existing per-component
error branches. No sync message, dialog or toast changed.

`apps/app/lib/ui/app.dart` starts the schedule when the shell mounts, pauses it
for every non-resumed lifecycle state and resumes on `resumed`. On web,
`browser_visibility_web.dart` also watches `visibilitychange`; the stub is a
no-op off web. The listener is removed on dispose.

## Edits: what was found, and the decision

Note saves/deletes and task/event edits already call `sync()` when the save
worked and the source is connected (`apps/app/lib/state/app_state.dart`: `_edit`
and the `_editTasks`/`_editEvents` wrappers at the former lines 2914, 4029 and
4685). Bulk edits use the same note path. Those passes are immediate, not
debounced.

Per the brief's "keep that and do not double up", those existing calls were
left as the single edit trigger. `SyncScheduler.edited()` implements the
requested few-second debounce and is covered by the fake-time suite, but it is
not called from the edit paths: calling it as well would send a second pass
for each edit. If tm wants debounced edits instead, the next step is to replace
those direct `sync()` calls with `edited()`, not add another call.

## Verification

Tests first: `sync_scheduler_test.dart` was committed red (`SyncScheduler`
missing) before the implementation landed. It uses a manually advanced clock,
a fake timer factory and a fake source; no real timer or network is involved.
It covers the 29 s/31 s resume split, one 5-minute pass with a tick dropped
during a pass, an edit burst, pause/resume, a stale late tick after a Space
switch, doubling and reset of backoff, and an unconnected source.

Passed with `flutter test --no-pub -j 1`:

- `sync_scheduler_test.dart`, `one_report_sync_test.dart`,
  `state_sync_space_switch_test.dart`, `session_lifecycle_test.dart`,
  `workspace_session_test.dart`, `app_test.dart`, `tab_scope_sync_test.dart`,
  `design_rules_test.dart`: 184 tests.
- `bulk_state_test.dart`, `events_state_test.dart`, `scope_state_test.dart`,
  `state_review_fixes_test.dart`, `tasks_state_test.dart`: 100 tests.

`flutter analyze --no-pub` reports only the two pre-existing
`deprecated_member_use` infos in `dialog_layout_test.dart` and
`stat_tiles_test.dart`. Existing suites were not edited. No push, browser,
dev server or real network check was made.

## Unsure

- Whether resume should honour a failure backoff longer than 30 seconds. The
  brief gives both rules; this keeps the explicit resume rule and applies
  backoff only to the interval.
- The web `visibilitychange` file is analysed but not runtime-verified; the
  task forbids browser checks.
- `lastPassOk` treats sync-token/REPORT errors and failed component loads as
  failure. A conflict resolution still counts as success, as its message says
  the sync completed.
