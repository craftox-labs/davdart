# Brief: Tags section in the Tasks, Notes and Calendar page Filter menus

Follow docs/pi-brief-template.md and docs/2026-11-30-pi-common.md (all rules there apply: no push, no browser,
no attribution, no full suite, commit small, nothing uncommitted when you report).
Worktree ~/bot-repos/davdart-tags, branch `tags` (from main acc91db). Report to t3j with `hc send t3j`, under 200 words.

Objective: tag filtering was lost when the personal pages replaced the side panels (see docs/2026-12-06-personal-review.md M4).
Restore it as a "Tags" section in each page's Filter menu, exactly like the existing "Project" section.

Do (one commit each):
1. Filters: add `final Set<String> tags` (default const {}) to `TaskListFilter` (lib/state/task_list_rules.dart),
   `NoteListFilter` (note_list_rules.dart) and `CalendarFilter` (calendar_list_rules.dart): constructor, `copyWith`,
   `active` (+1 when non-empty), `narrowing`/clear-filters paths. Semantics: empty = no filter; otherwise an item is kept
   when it carries ANY selected tag (same case rule the old tag filter used: see `taskTags`, `tags`, `eventTags`,
   `eventTagsOf` in lib/state/app_state.dart ~4101, 4826, 6463, and `_plainTags`). Apply it where each filter already
   applies `projects`. Calendar: events use event tags; dated tasks use task tags. Add unit tests next to the existing
   filter tests.
2. Menus: in lib/ui/workspace_tasks.dart (~l.283), notes_list_page.dart (~l.423), calendar_view.dart (~l.815) add
   `MenuSection('Tags', [...])` after the Project section, one `MenuChoice('tag-<name>', name, checked: ..., onPress: flipped(...))`
   per tag available in that scope (workspace, project or Home: the scope's items only, sorted), hidden when there are
   none. Clear-filters must reset tags too. Reuse `flipped`; do not hand-build a new menu widget. If the three
   menus now repeat the same tags-section code, put it in one shared helper in lib/ui/list_page_parts.dart.
3. Widget tests: one per page: pick a tag, list narrows, badge count rises, Clear filters restores.

Touch only apps/app/lib/state, lib/ui, test, docs. Keep existing keys. Per commit: dart format, flutter analyze,
touched tests only. Skipped parts must be named in the report.
