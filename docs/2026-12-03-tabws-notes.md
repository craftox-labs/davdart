# Per-tab workspace id (2026-12-03)

Branch `tabws` (worktree `~/bot-repos/davdart-tabws`), spike step 5. Two commits:
ad022a4 (`DocTab` carries a workspace), bad360b (page state routed through the session).
AppState's public getters and actions keep their names and signatures.

## What a tab carries

`DocTab.workspaceId` is `String?` and is **not** part of `==`/`hashCode`: an item's uid
belongs to one collection (spike §5.4), so a page is never two tabs and the strip's
lookups (`contains`, `remove`, `move`, the nav history) keep comparing kind and id only.
That keeps every existing test that compares against `const DocTab.note('a')` passing
without a tag.

Codes: `code` stays the plain `n:uid`, so a tab's own code reads as it always did; the
saved form is `codeSavedIn(ownWorkspace)`, plain for a tab of the strip's own workspace
and `#ws#n:uid` for a foreign one (`taggedCode`). `parse` strips a leading `#ws#` then
parses the plain code. A uid may contain `#` or `:`, so only the front of a code is read
for separators; a workspace id must not contain `#` (catalog ids are `planning`,
`sp-<micros>`, `srv-<encoded path>`, which never do).

Why no tag on the own-workspace tab: the strip is saved under that workspace's key, so
the tag would only repeat the key, and it would rewrite every existing saved strip on
first load (and a downgrade would drop the tabs). The saved content of a single-workspace
user is byte-identical; `events_state_test`'s two assertions on a tab's `.code` and on
the saved strip also keep passing unchanged.

## Where each piece of page state lives

Moved into `WorkspaceSession` (WorkspaceSession.pageScope, `.activePage`, `.peekUid`,
`.peekCollapsed`, `.view`), because each one is the state of a workspace's page:

| Was | Now |
|---|---|
| `AppState._activeViewTab` | `session.activePage`, read by `activeTab` |
| `AppState._pageScope` (`Map<DocTab?, String?>`) | the owning session's `pageScope`, via `_pageScopeOf(page)` |
| `AppState.peekUid`, `.peekCollapsed` | `pageSession.peekUid`, `.peekCollapsed` |
| `AppState.view` | `pageSession.view` |

Routing: `sessionFor(tab)` → `sessionForWorkspace(tab.workspaceId)`; null, an unknown id,
no catalog, or the open Space all give `session`. `pageSession` is `sessionFor(activeTab)`
— the session whose peek/view the main area shows, the open Space's on Home.
`_pageScopeOf(page)` books a page's scope with the session that owns it; Home (null) is
the open Space's.

`sessionForWorkspace` mounts a session for another catalog Space on first use
(`c.sourceFor(id)`, `beforeWrite` wired for the stamper) and keeps it in `_sessions`. It
is not listened to and not loaded, and `_openCurrent` drops the entry for a Space it is
about to open (the open Space is always `session`, never a map entry).

Tagging: `_owned(tab)` tags a tab with `currentSpaceId` at every creation site
(`openNoteTab`/`openTaskTab`/`openEventTab`/`openProjectTab`, `applyView`, `_tabOf`). With
no catalog there is no id, so tabs stay untagged and resolve to the one session.
`_restoreTabs` adopts the open Space's id for untagged saved tabs (strip and active tab).
`_saveTabs` writes `_tabs.encode(ownWorkspace: currentSpaceId)` and
`active.codeSavedIn(own)`.

`_openCurrent` now sets `session.peekUid = null` (not through the page getter, which at
that point still points at the old page) and `_resetTabs` clears `session.activePage`,
`session.peekCollapsed` and `session.pageScope` instead of AppState fields. `view` is
still not reset on a Space switch, as before.

## What I was unsure about, and left for later

- **A tab of another workspace cannot be restored yet.** `_tabFound`/`_tabUnverified`
  validate a tab against the *open* session's notes/tasks/events/projects, so a foreign
  tab in the strip would be pruned on load (it is only saved with its tag if it exists in
  memory). Re-keying the strip to the session is step 6.
- **Foreign page + shell mismatch.** If the active page belongs to another workspace,
  `peekUid`/`view` read that session while `scopeUid`, drafts, `section` and the strip
  stay the open Space's; `_showFrom` would also book the open Space's `scopeUid` into the
  foreign session's `pageScope`. Unreachable today (no code path opens a foreign tab) and
  the scope/draft/section routing is not in this step's brief.
- **Idle session notifications.** A lazily mounted foreign session has no listener, so
  its own `notifyListeners` never reaches the UI. Harmless while nothing displays it;
  step 6 should decide the lifecycle (listen while focused, drop when idle).
- **`activePage` on a foreign tab.** The focused page is stored on the open Space's
  session (`session.activePage = t`), not on the tab's owner. That is what keeps
  `activeTab` free of recursion (it would otherwise ask `pageSession`, which asks
  `activeTab`), and it matches "the strip belongs to the open Space" today. If step 6
  makes the strip per-session this should move with it.
- **`_sessions` leak on switch.** Only the destination Space's entry is dropped in
  `_openCurrent`; entries for other Spaces stay (small, unloaded).
- **Equality ignores `workspaceId`.** Deliberate (see above), but it means a strip can
  never hold the same uid twice even if a future step wanted a page pinned in two
  workspaces. The spike says a uid belongs to one collection, so this should hold.

## Checks

- `flutter analyze` in `apps/app`: the same 2 pre-existing `deprecated_member_use` infos
  (dialog_layout_test, stat_tiles_test), nothing new.
- New `tab_workspace_test.dart`: 11 tests (codes with and without a workspace, separator
  safety, equality, strip save/load with foreign tabs, own-vs-foreign saved codes, legacy
  strip through AppState, and routing of active page, peek, fold, view and page scope to
  the owning session).
- Touched suites (414 tests, `-j 4`): tabs, tab_scope_ownership, tab_scope_sync, scope_state,
  scope_first_visit, scope_dangling, scope_panel, nav_tabs, nav_history, state_review_fixes,
  workspace_session, full_page, open_menu, menus_drag, project_flows, project_board_tab,
  project_overview, events_state, tasks_state, header, mobile_nav, design_rules,
  gone_space_remove, app_test. All pass.
- Full suite (`flutter test -j 4`, 2145 tests): one failure,
  `calendar_view_test.dart` "a drag that starts on a bar is still a range drag". It fails
  identically with `apps/app/lib` stashed, so it is pre-existing on this branch (the
  new-event dialog does not open after the drag; the other shell calendar tests pass).
- No storage files touched; no browser or dev-server check (no UI files touched).
