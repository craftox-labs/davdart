# AppState cut, step 3 notes (2026-12-01)

Branch `arch-source`. `apps/app/lib/state/workspace_session.dart` (new, a `ChangeNotifier`) now holds the workspace-level state; `AppState` owns one `session`, listens to it (re-notifying its own listeners) and forwards its public surface, so no referencing file changed. Private names in `AppState` (`_drafts`, `_inboxNotes`, ...) are thin forwarders to public session members, so the method bodies in `AppState` are untouched. The session file imports `app_state.dart` for shared types (`SavedView`, `TaskFilter`, `BoardUndo`); the import is circular, which Dart allows.

## What moved (one commit per group)

1. Stores and indexes: `source`, `notes`, `tree`, `tasks`, `events`, `taskError`, `eventError`, the three loaded flags, thread/inbox/view note maps, `savedViews`, `projectIndex` cache, `taskById`/`eventById`/`findItem`, and the store halves of `_setNotes/_setTasks/_setEvents` (`applyNotes/applyTasks/applyEvents`).
2. Scope and filters: `scopeUid`, `_scopes`, `_recents`, `_restoreScopePending`, Home calendar pick/scale/collapse, task/event/tag filters, `query`, `tag`, `collapsed`, tag-section flags, task-group memory.
3. `commentDrafts`, `filing`, `personalBusy`.
4. Sync and load state (`syncing`, `syncMessage`, `syncAgain`, `loading`, `error`, `projectsBusy`, held-type flags) and the methods `space`, `connect` (with its `s != space` guards), `disconnect`, `discoverCollections`, `revisionsFor`, `canConnect/connected/serverLabel`. `connect` takes the owner's `sync` as `thenSync`.
5. Drafts (`drafts`, `taskDrafts`, `eventDrafts`), autosave timers and flushes, `autosaveDelay`, `pendingUndo`, and the three `rebase*Drafts` methods.

The field-reset list of `_openCurrent` moved into `WorkspaceSession.resetForOpen`, same assignments. What stays in `_openCurrent` is shell state: `nav.boardOpen`, `peekUid`, `searchController.text`, `_resetTabs`, `_restoreScopePending` stays after `_resetTabs` via forwarder, then `load()`.

## Where the spike is wrong or incomplete

- It listed `peekUid`, `view`, `_pageScope` etc. under tabs (right) but also put `onBoardUndo` in the session; it is a shell callback set by widgets, so it stays in `AppState`. `pendingUndo` moved.
- `view` (`ViewMode`) is not reset in `_openCurrent` and is toggled by the focused scope; left in `AppState` (tab-level), not moved.
- `_seenStore`/`_recentItems` are built from `prefs` and `_unseenCache`/`_lastOpened` are fed by `_trackOpened` in `AppState.notifyListeners`; they stay in `AppState`.
- Guard counts re-checked: 26 `src != source` (spike right) and 15 `s != _space` (spike right). 2 of the 15 moved with `connect` (now `s != space`); 26 + 13 remain in `AppState`.
- The spike said `load`, `sync`, `_edit`, `moveToSpace`, the task/event edit wrappers move "verbatim". They do not: each interleaves session state with shell state (`_pruneTabs`, `_setPeek`, `section`, `_restoreTabs`, `_pageScope`, `_rebaseDrafts`, `prefs`, `catalog`, `notifyListeners` hooks). Moving them needs either a back-reference to `AppState` or the guard collapse (step 4) first.
- `_setNotes/_setTasks/_setEvents` are split, not moved: store half in session, shell half (scope clamp, tab prune, peek, draft pruning) in `AppState`.

## Not done (left for step 4 onward)

- Methods still in `AppState` that hold guards: `load` (`src != source`), `sync` (`s != _space`), `_edit`, `_taskEdit`, `_eventEdit`, `moveToSpace`, `_loadTasks`, `_loadEvents`, `_migrateViews`.
- Comment and inbox methods (`commentsFor`, `addComment`, inbox getters, `setInboxProject`) read `actorName`/`meName` (global) and `_edit`; they stay.
- `_dropCaches` is still in `AppState` (it also clears the unseen cache).
- Persistence key derivation (`_spaceKey`, `_tabsKey`, ...) stays in `AppState` (step 6).
- Session creation is still single and in place (`source` is reassigned on a Space switch); a fresh session per Space is step 6.
