# Session lifecycle and the re-keyed strip (2026-12-03)

Branch `lifecycle` (worktree `~/bot-repos/davdart-lifecycle`), from `tabws`. Spike
step 6: re-key tab persistence to the owning session, make idle sessions droppable,
and check that a Space switch leaves the old Space's late async work discarded.
AppState's public getters and actions keep their names and signatures.

## What a session owns now

`WorkspaceSession` gained `workspaceId`, `tabs` (`TabList`), `tabsLoaded`, and
`saveTabs`/`restoreTabs`. Keys are `davdart.tabs.v1.<workspaceId ?? 'default'>` and
`davdart.activetab.v1.<...>` — the same keys and contents as before for the open
Space, because `resetForOpen` now takes the id (`workspaceId: id`) and the fallback
is still `default`. AppState's `_tabs`/`_tabsLoaded` are getters onto `session`, so
the ~25 strip call sites did not move.

A session mounted for another Space (`sessionForWorkspace`) is constructed with its
id, so it would save under its own key. In this step it never does: it is not
loaded (`tabsLoaded` stays false, and `saveTabs` returns early), which is also why
dropping it loses nothing.

## Rules for a tab of another workspace

- **Checked against its own workspace.** `_tabFound`, `_tabUnverified`, `tabTitle`,
  `tabIsFolder`, `tabDirty` and `_tabAlive` ask `sessionFor(tab)`.
- **Kept while its workspace is not loaded.** A mounted session for another Space
  has loaded nothing, so it cannot vouch for or against the tab's item: the tab is
  treated as unverified and kept. Dropping it would delete a page the open Space
  is not in a position to judge.
- **Dropped when its workspace is gone.** A tag naming no Space in the catalog is
  pruned (`_tabWorkspaceGone`). Without a catalog there is one fixed source, so a
  tag resolves to it and nothing is judged gone.
- **Saved back where it came from.** The open session's strip is saved under its own
  key with foreign tabs still tagged, so the saved contents of a strip that has one
  are unchanged by a load.
- **Never focused.** `_foreignPage` marks a page of another workspace: `_showPage`
  and `_showFrom` return before touching the active page, the scope or the drafts,
  and `_restoreTabs` only restores a saved active tab of the open workspace (Home
  keeps the focus otherwise, and the tab stays in the strip). The main pane is the
  open workspace's; nothing displays a foreign page yet.

## Idle sessions

`_sessions` (mounted sessions for non-open Spaces) is cleared on every Space switch
(`_openCurrent` → `_dropIdleSessions`) and on `removeSpace` (plus a prune, so the
removed Space's tabs leave the open strip). A later lookup mounts a fresh session:
its `peekUid`, `view`, `pageScope`, drafts and strip start empty. They are not
`dispose()`d: they are unloaded and listener-less, so an unreferenced one is
collected, while disposing would make a late async completion hit a disposed
notifier. `mountedSessionIds` is a `@visibleForTesting` seam for the tests.

`removeSpace` also drops the removed Space's session, whose source storage is dead.

## Switch: fresh state, stale writes

A switch resets the one open session (`session.resetForOpen`) rather than promoting
a background one — `AppState.session` is final and a single listener is wired to it.
So the open Space always starts fresh, restores its own strip and scope, and
`session.stale(src)` discards anything the old Space had in flight. Both the read
path (`editNotes`, `sync`, the loads) and the write path are covered by existing
guards; see the tests below.

## Fixed on the way (from the tabws review)

- `TabList.move` re-inserts the tab it holds, so a drag (which hands over a parsed
  code with no workspace) no longer strips a foreign tab's tag.
- `_sessions` no longer leaks on a switch or on removing a Space.
- `_tabAlive` (phone Back) and the tab's title/folder/dirty checks read the owning
  session.
- `_showFrom` no longer books the open Space's scope into a foreign session's
  `pageScope`.

## Review fixes

`removeSpace` no longer runs the full existence check over the open strip. It
prunes only tabs whose workspace is gone, so removing another Space leaves the
open Space's tabs alone even when its notes never loaded. When the last open
Space is removed there is no prune at all: its dead strip and active-tab keys
and the `default` scope entry are not written again before `_openCurrent`
resets the session.

## Tests

- `test/foreign_tab_test.dart` (4): a restored foreign tab is kept and reads its own
  workspace; a tab of a deleted workspace is dropped; a saved foreign active tab
  leaves Home focused; activating a foreign tab moves nothing.
- `test/session_lifecycle_test.dart` (5): a Space switch drops its idle sessions and
  a fresh one mounts; a late read of a dropped session leaves a freshly mounted
  session for that Space empty; a Space switch ignores the old Space's gated late
  write; A to B to A restores A's strip with its tagged tab; removing another
  Space drops only its tabs from the open strip.
- `test/gone_space_remove_test.dart`: removing the last open Space does not
  rewrite its strip, active-tab key or `default` scope key.
- `tab_workspace_test.dart`: a reorder keeps a dragged tab's workspace.
- Checked red: with the routing and lifecycle hunks reverted locally, 5 of the 7
  original new tests fail; the "gone workspace" one also passes on the old code
  because old pruning dropped every unverifiable tab. The late-read test now fails
  with `_dropIdleSessions` disabled, the late-write test with `stale` disabled, and
  both removal tests failed before the narrower prune.

## What I left undone, and what I am unsure about

- **A foreign tab still lives in the open session's saved strip** (tagged), not in
  its owner's — review finding 3, low, deliberately left as-is. Switching to the
  owner does not show it, and removing the strip's Space discards it. Moving it
  would mean loading and merging the owner's strip; the tag is how it survives
  until then.
- **No promotion of a background session.** Switching to a Space that had a mounted
  session resets the open one instead of adopting it, so that session's in-memory
  page state (peek, fold, view, booked scopes) is discarded. Only its strip and
  scope come back, from prefs.
- **Panel persistence beyond the strip is unchanged.** `section`, collapsed folders,
  tag sections and Home calendar state still save through AppState keys derived from
  `_spaceKey`; peek/fold/view/page scope are in-memory only. Only the strip and the
  active tab were re-keyed.
- **A pre-existing quirk kept as is:** `_pruneTabs` saves the strip before the saved
  active tab is read, so a restore that prunes any tab loses the saved active tab and
  falls back to Home (`tabs_test` asserts this). Fixing it is a behaviour change for
  the single-workspace case, so it is not part of this step.
- **`_setPeek`** still tags with `currentSpaceId` for its "also a main tab" check;
  correct while the peek belongs to the open session, which holds as long as a
  foreign page cannot be focused. `mainNoteUid`/`mainTaskUid`/`mainProjectUid` also
  still read the open session for the same reason.
- The tests for the new `mountedSessionIds`/`session.workspaceId` seam could not be
  written red-first (the seam did not exist); the two behavioural ones were checked
  red by reverting the hunks, as above.
- No browser or dev-server check: no UI file changed. `flutter analyze`: the same 2
  pre-existing `deprecated_member_use` infos. Full suite on the final tree (`-j 4`):
  2157 passed, 1 skipped, 1 failed — `calendar_view_test` "a drag that starts on a bar
  is still a range drag", which fails the same way with `apps/app/lib` checked out at
  the branch point (`deb3ffe`), so it is not from this step.
- Touched suites also run on their own: tabs, tab_workspace, foreign_tab,
  session_lifecycle, workspace_session, scope_state, scope_first_visit,
  scope_dangling, scope_panel, tab_scope_ownership, tab_scope_sync, nav_tabs,
  nav_history, state_sync_space_switch, state_review_fixes, component_spaces,
  gone_space_remove, space_catalog_remove, spaces_serialization, command_palette,
  unseen_dot, design_rules, app_test — all pass.
