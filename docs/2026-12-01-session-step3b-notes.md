# AppState cut, step 3b and 4 notes (2026-12-01)

Branch `arch-source`. Each group is one commit; AppState's public surface is unchanged.

## Step 3b: what moved

- Save paths: `WorkspaceSession.editNotes/editTasks/editEvents` do the write, reload, stale check and `error`; `AppState._edit/_taskEdit/_eventEdit` pass `_setNotes/_setTasks/_setEvents` as the apply hook, then notify and sync.
- `syncPass`: the whole sync sequence in the session; AppState passes the `supports*` getters, the apply-plus-rebase hooks and the clock, and re-runs on the returned "sync again" flag.
- `load`: first connect, notes, tasks, events and the views migration in the session; AppState passes `checkHeld`, the section clamp, `_loadTasks/_loadEvents/_migrateViews` and `_onLoaded` (collapse, tag sections, tabs, scope restore), which runs inside the same error handling as before.

## Not moved

- `moveToSpace`: reaches the catalog, another Space's source, tabs and prefs. It stays until step 6 (two sessions touching each other).
- `_loadTasks`, `_loadEvents`, `_migrateViews`, `_checkHeld`: read prefs, catalog or the shell halves; they are hooks into the session's `load`.

## Step 4: guard collapse

All `src != source` / `s != space` guards (session and AppState, 39) now call `WorkspaceSession.stale(src)`, the single definition. The session is still one object reassigned in place, so the identity is the captured source; the semantics (which writes are dropped) are unchanged. A fresh session per Space (step 6) changes only `stale`. Tests: `state_sync_space_switch_test` (sync and task read after a switch), `workspace_session_test` (`stale`).
