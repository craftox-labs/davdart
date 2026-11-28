# Vim editing consistency audit (2026-11-28)

Read-only audit; nothing implemented.

## Current state per field

- Note body (edit mode): `VimField` (note_editor.dart:40), Normal/Insert/Visual,
  `:w`/`:q`/`:wq`, Esc leaves edit when not in Insert.
- Note title, task and event titles: `InlineText`, single line, plain, no Vim.
- Task description (task_detail.dart:485): `InlineText(multiline)` with a
  markdown preview, plain. Vim was dropped here when descriptions went inline.
- Event description and location (event_detail.dart:86, :396): `InlineText`, plain.
- Project overview text (project_overview.dart:406, :495) and note properties
  via `NoteInlineText` (note_inline.dart:125): `InlineText`, plain.
- New task, event, note dialogs, Space, save-view, connect and edit-note
  dialogs: `field()` (parts.dart:453), single-line titles only, plain by design.
- Setting: `AppState.vimEditor` (default on, off on touch platforms),
  Settings checkbox (sections.dart:1211) and a palette action; its doc still
  says "note, task and event editors", which is no longer true. Separate
  `vimKeys` setting covers list and board keys (unrelated to text editing).

## Problem

Only the note body is modal. The same kind of text (a multi-line description)
behaves differently on a note, a task, an event and the project overview, and
the setting's wording promises more than it does. `VimField` and `InlineText`
are two parallel text-editing components with different commit models
(`VimField` edits a draft saved on exit, `InlineText` debounces and commits).

## Proposal

1. One shared multi-line text component, `RichTextField`, used by every
   description and body. It wraps `InlineText` for the commit model (debounce,
   blur, Esc revert, error colour, commit signal) and mounts the Vim engine
   inside it when enabled. Single-line titles and dialog fields stay plain.
2. One setting: keep `vimEditor`, reword to "Vim editing in long text (notes,
   task, event and overview descriptions)". No per-field switches.
3. Vim Esc rule: in Normal, Esc leaves the field (blur and commit); in Insert,
   Esc goes to Normal. Same on every surface. `:w` commits, `:q` blurs.
4. The markdown preview stays when the field is blurred; Vim state resets on
   blur, not on commit, so a debounce commit never drops the user out of
   Insert.
5. Touch platforms keep the plain field (unchanged).

## Cost and risk

- Medium cost: the engine takes text and a controller, so mounting it in
  `InlineText` is mostly plumbing (about 300 lines moved, tests in
  `vim_field_test`, `vim_ui_robust_test`, `inline_text_test` reused).
- Main risk: the debounce commit rewrites the controller while the engine
  holds its own text copy (`VimEngine.text`); the existing `_pushing` guard
  and `_ctl` listener must also cover commit-driven resets. Also the
  rebase path (`draft_rebase_test`): a server refresh during Insert.
- Second risk: the always-mounted read-only `EditableText` that gives press
  to focus must keep working with the engine's key handling.
- Low UX risk: users who never use Vim see no change (setting off or touch).
- Perf: `vim_perf_test` covers long bodies; descriptions are short.

## Build order

1. Reword the setting and its doc comment (no behaviour change).
2. Extract the engine/controller sync from `VimField` into a small mixin
   or wrapper with its own tests.
3. Add `vim: true` to `InlineText(multiline)` behind the setting; turn on for
   the task description first (largest text), then events, then overview.
4. Move the note body onto the shared component, delete `VimField`'s
   duplicate plumbing, keep the `edit-body` key for tests.
5. Fresh review (data path: draft commit and Vim buffer), one full suite
   before the push.
