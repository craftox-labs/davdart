# Bulk actions (branch bulk-actions, from main 1909cbc)

## Design
- Selection lives in AppState (`bulk`, a `BulkSelection` in lib/state/bulk_selection.dart). Mode is on while anything is picked. Only tasks and non-folder notes can be picked, in editable Spaces.
- Cleared on Space switch (`_openCurrent`), section change (`setSection`), tab
  change (`_showFrom`), folder scope change (`openFolder`), and pruned when items
  vanish (`_setNotes`/`_setTasks`).
- Bulk changes (`BulkActions` extension, lib/state/app_state_bulk.dart, a `part` of app_state.dart): `bulkSetStatus`, `bulkSetPriority`, `bulkAssign`, `bulkMove`, `bulkDelete`. Each calls the existing per-item method (one write each). While a bulk runs, `_postUndo` collects item undos in `_undoBatch`; one combined `BoardUndo` is posted, so one Undo toast restores all. Delete undo re-saves items, their comments and re-parents the items that moved up.
- An item that does not change (a write that failed, a task Done refuses, one gone since it was picked) is counted once, as skipped, and the notice names the first reason: "Not saved: 1 of 5 items could not be changed: …".
- UI: `SelectBox` (select_box.dart) shared checkbox; `BulkBar` + `BulkBarHost` (bulk_bar.dart, mounted in the shell: bottom on wide, top on phone; SlideFade, reduced motion respected); pickers are dialogs in property/property_dialog.dart reusing OptionPicker, AssigneePropertyPicker (`me` alias) and ParentPropertyPicker. Token `sizes.bulkBar`. Move leaves the picked items and their subtrees out of the targets (`exclude`).
- Wired in: Tasks panel rows (TaskRow) and the unified board cards (Home and project Board tab).

## Keys and gestures
- Shift-click a row or card enters selection mode; while picking any click toggles. Ctrl/Cmd-click keeps its meaning (open in the other pane), a deliberate deviation from "Shift/Cmd-click".
- `v` picks the row under the cursor. `x` toggles the cursor row only while picking (otherwise it still completes the task). `Esc` clears (before hiding the cursor).
- Palette: "Select all in view", "Clear selection", "Select the item under the cursor". Context menus have "Select".
- Phone: long press on a task row or board card picks it (replaces the long-press menu sheet on those; the menu stays on right-click and the card overflow button). Note tree rows keep the sheet.

## Tests
test/bulk_state_test.dart (state, undo, each action), test/bulk_ui_test.dart (bar, keys, board, phone). Widget tests use the zeroed motion config.

## Gaps
- Not wired: saved-view tabs (BoardView, NoteListView), Notes tree, events, Home Today cards.
- Delete undo does not reopen inbox items closed by the delete.
- The bar has no exit animation. Selection clears after each action.
- Not checked in a browser or on a phone.
