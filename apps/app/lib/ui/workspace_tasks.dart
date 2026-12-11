import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/key_nav.dart';
import '../state/tag_rules.dart';
import '../state/task_list_rules.dart';
import '../state/workspace_stats.dart';
import '../theme/tokens.dart';
import 'chips.dart' show StatusDot, statusToneOf;
import 'collapsible_section.dart';
import 'empty_state.dart';
import 'hairline.dart';
import 'list_page_parts.dart';
import 'menu_button.dart';
import 'page_layout.dart';
import 'parts.dart' show field, IconAction;
import 'property/property_defs.dart' show statusWordOf;
import 'task_menu.dart' show showNewTaskDialog;
import 'table_head.dart';
import 'theme.dart';
import 'work_item_row.dart';

/// The workspace Tasks page: one list of every board item (tasks and status
/// notes, the Overview's own set) across all projects, grouped (Status by
/// default), with search and Filter and Group menus. Filter, group and the
/// collapsed groups live in the page (a workspace switch starts them over).
class WorkspaceTasksPage extends StatefulWidget {
  const WorkspaceTasksPage({super.key, required this.state, this.now});
  final AppState state;

  /// Clock override for tests.
  final DateTime? now;

  @override
  State<WorkspaceTasksPage> createState() => _WorkspaceTasksPageState();
}

class _WorkspaceTasksPageState extends State<WorkspaceTasksPage> {
  final _search = TextEditingController();
  var _filter = const TaskListFilter();
  var _by = TaskGroupBy.status;
  final _folds = GroupFolds();

  AppState get state => widget.state;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => _build(context),
  );

  String _groupKey(TaskGroup g) => '${_by.name}-${g.id}';

  Widget _build(BuildContext context) {
    final clock = widget.now ?? DateTime.now();
    final ix = state.projectIndex;
    final projects = [
      for (final p in ix.projects())
        (uid: p.uid, name: p.summary.isEmpty ? 'Untitled' : p.summary),
    ];
    final entries = taskListEntries(
      tasks: state.tasks,
      notes: state.notes,
      projectOf: (uid) => ix.projectOf(uid)?.uid,
      now: clock,
    );
    final groups = groupTaskEntries(
      entries,
      by: _by,
      filter: _filter,
      projects: projects,
      statusLabel: _statusLabel,
    );
    // The tags the page's own items carry: the only ones a filter can keep.
    final tags = tagChoices([for (final e in entries) e.tags]);

    // The keyboard rows, in the order they show; a collapsed group's are out.
    state.nav.homeStacked = false;
    state.nav.homeColumns = const [];
    state.nav.publish(KeyNav.homeList, [
      for (final g in groups)
        for (final e in g.entries)
          NavEntry(
            WorkItemRow.navIdOf(e.uid),
            uid: e.uid,
            open: (mode) async {
              await state.openNote(e.uid, mode: mode);
            },
            hidden: () => _folds.isCollapsed(_groupKey(g)),
          ),
    ]);

    final canAdd = state.supportsTasks && state.tasksEditable;
    return PageScroll(
      key: const Key('ws-page-tasks'),
      fab: true,
      // No card: the list sits on the page. The cells stack when the page's
      // content is narrower than [Tokens.tableBreakpoint].
      child: LayoutBuilder(
        builder: (context, c) => _list(
          context,
          projects: projects,
          tags: tags,
          groups: groups,
          total: entries.length,
          wide: c.maxWidth >= Tokens.tableBreakpoint,
          now: clock,
          canAdd: canAdd,
        ),
      ),
    );
  }

  String _statusLabel(String s) => switch (s) {
    'doing' => 'In Progress',
    _ => statusWordOf(s),
  };

  Widget _list(
    BuildContext context, {
    required List<({String uid, String name})> projects,
    required List<String> tags,
    required List<TaskGroup> groups,
    required int total,
    required bool wide,
    required DateTime now,
    required bool canAdd,
  }) {
    final t = tokensOf(context);
    final nameOf = {for (final p in projects) p.uid: p.name};
    // The user space holds no projects: its page has no Project column, chip
    // or filter (one that lists only 'No project' says nothing).
    final showProject = projects.isNotEmpty;
    WorkItemProject? projectOf(TaskListEntry e) {
      final uid = e.projectUid;
      if (uid == null) return null;
      return (name: nameOf[uid] ?? 'Untitled', look: state.projectLookOf(uid));
    }

    Widget rows(TaskGroup g) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, e) in g.entries.indexed) ...[
          if (i > 0) const HairlineRule(),
          WorkItemRow(
            key: ValueKey('wt-${e.uid}'),
            state: state,
            entry: e,
            wide: wide,
            now: now,
            project: projectOf(e),
            showProject: showProject,
            navList: KeyNav.homeList,
          ),
        ],
      ],
    );

    Widget? leading(TaskGroup g) => switch (_by) {
      TaskGroupBy.status => StatusDot(
        null,
        color: statusToneOf(tokensOf(context), g.id),
      ),
      _ => null,
    };

    // Collapse or expand every group: one open collapses all, none open
    // expands all. Not for an ungrouped list.
    final anyOpen = groups.any((g) => !_folds.isCollapsed(_groupKey(g)));
    final Widget? foldAll = _by == TaskGroupBy.none || groups.isEmpty
        ? null
        : KeyedSubtree(
            key: const Key('wt-fold-all'),
            child: FoldAllButton(
              anyOpen: anyOpen,
              onPress: () => setState(() => _folds.setAll(collapse: anyOpen)),
            ),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.cardGap,
      children: [
        _toolbar(context, projects, tags, wide, wide ? null : foldAll, canAdd),
        // The cells stack when narrow: the header goes with the columns.
        if (wide && groups.isNotEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: t.space.inlineGapTight),
            child: TableHeadRow(
              key: const Key('wt-head'),
              cells: [
                TableHeadCell(
                  'Task',
                  inset: ListLead.widthOf(context, check: true),
                  // Centred in the glyph column (the button is wider than
                  // it), over the group chevrons and the kind icons.
                  leading: foldAll == null
                      ? null
                      : FoldAllHeadSlot(child: foldAll),
                ),
                TableHeadCell('Status', width: t.sizes.tableColStatus),
                TableHeadCell('Priority', width: t.sizes.listColPriority),
                TableHeadCell('Due', width: t.sizes.listColDue),
                if (showProject)
                  TableHeadCell('Project', width: t.sizes.listColProject),
                TableHeadCell('', width: listMoreWidth(context)),
              ],
            ),
          ),
        if (total == 0)
          const EmptyState(EmptyText.noTasks, key: Key('wt-empty'))
        else if (groups.isEmpty)
          const EmptyState(EmptyText.noMatches, key: Key('wt-no-match'))
        else if (_by == TaskGroupBy.none)
          rows(groups.single)
        else
          for (final g in groups)
            CollapsibleSection(
              key: Key('wt-group-${_groupKey(g)}'),
              id: 'wt-group-${_groupKey(g)}',
              title: g.label,
              upper: false,
              count: g.entries.length,
              headerPadding: EdgeInsets.symmetric(
                horizontal: t.space.inlineGapTight,
              ),
              reserveLeadCheck: true,
              leading: leading(g),
              collapsed: _folds.isCollapsed(_groupKey(g)),
              onChanged: (c) => setState(() => _folds.set(_groupKey(g), c)),
              child: rows(g),
            ),
      ],
    );
  }

  Widget _toolbar(
    BuildContext context,
    List<({String uid, String name})> projects,
    List<String> tags,
    bool wide,
    Widget? foldAll,
    bool canAdd,
  ) {
    final search = ViewSearch(
      key: const Key('wt-search'),
      nav: state.nav,
      field: (focus) => field(
        controller: _search,
        focusNode: focus,
        hint: 'Search tasks',
        prefixIcon: FLucideIcons.search,
        onChange: (v) => setState(() => _filter = _filter.copyWith(query: v)),
      ),
    );
    final filter = ToolbarMenuButton(
      keyName: 'wt-filter',
      icon: FLucideIcons.listFilter,
      label: 'Filter',
      badge: _filter.active,
      sections: [
        MenuSection('Status', [
          for (final s in WorkspaceStats.statusOrder)
            MenuChoice(
              'status-$s',
              _statusLabel(s),
              dot: s,
              checked: _filter.statuses.contains(s),
              onPress: () => setState(
                () => _filter = _filter.copyWith(
                  statuses: flipped(_filter.statuses, s),
                ),
              ),
            ),
        ]),
        if (projects.isNotEmpty)
          MenuSection('Project', [
            for (final (uid, name) in [
              for (final p in projects) (p.uid, p.name),
              (TaskListFilter.noProject, 'No project'),
            ])
              MenuChoice(
                'project-${uid.isEmpty ? 'none' : uid}',
                name,
                checked: _filter.projects.contains(uid),
                onPress: () => setState(
                  () => _filter = _filter.copyWith(
                    projects: flipped(_filter.projects, uid),
                  ),
                ),
              ),
          ]),
        ?tagsSection(
          tags: tags,
          selected: _filter.tags,
          onChanged: (s) => setState(() => _filter = _filter.copyWith(tags: s)),
        ),
        MenuSection('Due', [
          for (final b in DueBucket.values)
            MenuChoice(
              'due-${b.name}',
              b.label,
              checked: _filter.due.contains(b),
              onPress: () => setState(
                () => _filter = _filter.copyWith(due: flipped(_filter.due, b)),
              ),
            ),
        ]),
        if (_filter.active > 0)
          MenuSection('Reset', [
            MenuChoice(
              'clear',
              'Clear filters',
              checked: false,
              onPress: () => setState(
                () => _filter = TaskListFilter(query: _filter.query),
              ),
            ),
          ]),
      ],
    );
    final group = ToolbarMenuButton(
      keyName: 'wt-group',
      icon: FLucideIcons.layers,
      label: 'Group: ${_by.label}',
      closeOnPick: true,
      stableLabels: [for (final b in TaskGroupBy.values) 'Group: ${b.label}'],
      sections: [
        MenuSection('Group by', [
          for (final b in TaskGroupBy.values)
            MenuChoice(
              'by-${b.name}',
              b.label,
              checked: _by == b,
              onPress: () => setState(() => _by = b),
            ),
        ]),
      ],
    );
    final add = !canAdd
        ? null
        : IconAction(
            key: const Key('ws-new-task'),
            outlined: true,
            tooltip: 'New task',
            icon: FLucideIcons.plus,
            onPress: () => showNewTaskDialog(context, state),
          );
    return ListToolbar(
      search: search,
      buttons: [filter, group, ?foldAll],
      action: add,
      wide: wide,
    );
  }
}
