# moveToSpace into WorkspaceSession (2026-12-02)

Branch `movespace` (worktree `~/bot-repos/davdart-movespace`), from main, one commit
(352abb3). AppState's public surface is unchanged; `moveToSpace` bodies are verbatim
apart from the receivers below.

## What moved into `WorkspaceSession`

`moveToSpace` (was `app_state.dart:2390`), as one method, now at
`workspace_session.dart:644`: resolving the item (note subtree, task subtree, event),
the group and id sets, the "repeating with changed occurrences" refusals, the copy into
`target`, the changed-item comparison, the delete of the originals in reverse order, and
every stale guard (`session.stale(src)` → `stale(src)`).

The drafts prune that follows the reload (`_drafts.removeWhere`) moved too: the draft
maps are already session state (`AppState._drafts` is a getter over `session.drafts`).

## What stayed in `AppState`, and why

- Public `moveToSpace(uid, targetId)`: a delegate, same name and signature, so the UI
  callers and the test suites are untouched.
- `_afterMove`: the peek slot is closed when the move took the peeked note. Peek is the
  tab/shell slot, not session state.
- Passed as hooks, same style as `load`/`connect`:
  - `catalog: () => catalog`, evaluated once at the top as before — the catalog is
    device-level, and the target's source comes from it.
  - `settleDrafts: _settleDrafts` — settling unsaved edits walks drafts, leave guard,
    narrow edits and the keep/discard dialog.
  - `setNotes`/`setTasks`/`setEvents` — the existing apply-plus-shell hooks, so the
    post-move reload keeps its scope, tab, section and selection pruning.
  - `thenSync: sync` — `if (connected) thenSync();`, not awaited, as before.
- `error` and `notifyListeners()` inside the moved body are the session's own; AppState
  forwards both.

Left alone deliberately: the `_settleDrafts` call still runs after the group is built and
before the copies, at the same point; the `if (src is SpaceNoteSource)` task/event
reload after the notes reload still has no stale check between them (unchanged); the
"No occurrence overrides" refusals still set `error` and notify directly.

## Checks

- Moved body diffed against the removed one: identical after normalising the receiver
  changes (`catalog()` → `catalog`, `taskById`/`eventById`, the four hooks, `stale`,
  `drafts`, `thenSync`). Only intended lines differ (peek block → `afterMove()`, drafts
  map receiver, `sync()` → `thenSync()`).
- `flutter analyze` in `apps/app`: the same 2 pre-existing `deprecated_member_use` infos
  (dialog_layout_test, stat_tiles_test), nothing new.
- Touched suites: open_menu_test, events_state_test, tasks_state_test, app_test,
  workspace_session_test, component_spaces_test, gone_space_remove_test — all pass
  (178 tests, `-j 1`). No behaviour changed, so nothing needed a run on main.

Not run: the full suite and any browser check (no UI files touched).
