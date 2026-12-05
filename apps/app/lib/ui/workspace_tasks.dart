import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/key_nav.dart';
import '../state/task_list_rules.dart';
import '../state/workspace_stats.dart';
import '../theme/tokens.dart';
import 'chips.dart' show StatusDot, statusColor;
import 'collapsible_section.dart';
import 'empty_state.dart';
import 'hairline.dart';
import 'menu_button.dart';
import 'page_layout.dart';
import 'parts.dart' show IconAction, field;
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
  // Collapsed groups: those the user set, over the default every group not
  // set follows ([_defaultCollapsed], flipped by the collapse/expand-all
  // toggle), so a group that appears later joins the "all" state.
  final _collapsed = <String>{};
  final _expanded = <String>{};
  var _defaultCollapsed = false;

  bool _isCollapsed(String key) =>
      _collapsed.contains(key) ||
      (_defaultCollapsed && !_expanded.contains(key));

  void _setCollapsed(String key, bool c) {
    if (c) {
      _collapsed.add(key);
      _expanded.remove(key);
    } else {
      _collapsed.remove(key);
      _expanded.add(key);
    }
  }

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
    final t = tokensOf(context);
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
    final n = projects.length;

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
            hidden: () => _isCollapsed(_groupKey(g)),
          ),
    ]);

    final canAdd = state.supportsTasks && state.tasksEditable;
    return PageScroll(
      key: const Key('ws-page-tasks'),
      fab: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: t.space.cardGap,
        children: [
          Row(
            spacing: t.space.inlineGap,
            children: [
              Expanded(
                child: Text(
                  'Every task across $n ${n == 1 ? 'project' : 'projects'}',
                  key: const Key('ws-subtitle'),
                  style: t.type.captionStyle.copyWith(color: t.muted),
                ),
              ),
              if (canAdd)
                touchBox(
                  context,
                  FButton(
                    key: const Key('ws-new-task'),
                    mainAxisSize: MainAxisSize.min,
                    prefix: const Icon(FLucideIcons.plus),
                    onPress: () => showNewTaskDialog(context, state),
                    child: const Text('New task'),
                  ),
                ),
            ],
          ),
          // No card: the list sits on the page. The cells stack when the
          // page's content is narrower than [Tokens.tableBreakpoint].
          LayoutBuilder(
            builder: (context, c) => _list(
              context,
              projects: projects,
              groups: groups,
              total: entries.length,
              wide: c.maxWidth >= Tokens.tableBreakpoint,
              now: clock,
            ),
          ),
        ],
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
    required List<TaskGroup> groups,
    required int total,
    required bool wide,
    required DateTime now,
  }) {
    final t = tokensOf(context);
    final nameOf = {for (final p in projects) p.uid: p.name};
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
            navList: KeyNav.homeList,
          ),
        ],
      ],
    );

    Widget? leading(TaskGroup g) => switch (_by) {
      TaskGroupBy.status => StatusDot(null, color: statusColor(g.id, context)),
      _ => null,
    };

    // Collapse or expand every group: one open collapses all, none open
    // expands all. Not for an ungrouped list.
    final anyOpen = groups.any((g) => !_isCollapsed(_groupKey(g)));
    final Widget? foldAll = _by == TaskGroupBy.none || groups.isEmpty
        ? null
        : IconAction(
            key: const Key('wt-fold-all'),
            compact: true,
            iconSize: t.icons.lg,
            tooltip: anyOpen ? 'Collapse all' : 'Expand all',
            icon: anyOpen
                ? FLucideIcons.chevronsDownUp
                : FLucideIcons.chevronsUpDown,
            onPress: () => setState(() {
              _collapsed.clear();
              _expanded.clear();
              _defaultCollapsed = anyOpen;
            }),
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.cardGap,
      children: [
        _toolbar(context, projects, wide, wide ? null : foldAll),
        // The cells stack when narrow: the header goes with the columns.
        if (wide && groups.isNotEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: t.space.inlineGapTight),
            child: TableHeadRow(
              key: const Key('wt-head'),
              cells: [
                TableHeadCell(
                  'Task',
                  inset: t.sizes.listLead,
                  // Centred in the glyph column (the button is wider than
                  // it), over the group chevrons and the kind icons.
                  leading: foldAll == null
                      ? null
                      : SizedBox(
                          width: t.sizes.listGlyph,
                          child: OverflowBox(
                            maxWidth: double.infinity,
                            child: foldAll,
                          ),
                        ),
                ),
                TableHeadCell('Status', width: t.sizes.tableColStatus),
                TableHeadCell('Priority', width: t.sizes.listColPriority),
                TableHeadCell('Due', width: t.sizes.listColDue),
                TableHeadCell('Project', width: t.sizes.listColProject),
                TableHeadCell('', width: t.sizes.listColMore),
              ],
            ),
          ),
        if (total == 0)
          const EmptyState('No tasks yet', key: Key('wt-empty'))
        else if (groups.isEmpty)
          const EmptyState('No matches', key: Key('wt-no-match'))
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
              leading: leading(g),
              collapsed: _isCollapsed(_groupKey(g)),
              onChanged: (c) => setState(() => _setCollapsed(_groupKey(g), c)),
              child: rows(g),
            ),
      ],
    );
  }

  Widget _toolbar(
    BuildContext context,
    List<({String uid, String name})> projects,
    bool wide,
    Widget? foldAll,
  ) {
    final t = tokensOf(context);
    final search = field(
      key: const Key('wt-search'),
      controller: _search,
      hint: 'Search tasks',
      prefixIcon: FLucideIcons.search,
      onChange: (v) => setState(() => _filter = _filter.copyWith(query: v)),
    );
    Set<T> flip<T>(Set<T> s, T v) => {
      for (final x in s)
        if (x != v) x,
      if (!s.contains(v)) v,
    };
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
                  statuses: flip(_filter.statuses, s),
                ),
              ),
            ),
        ]),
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
                  projects: flip(_filter.projects, uid),
                ),
              ),
            ),
        ]),
        MenuSection('Due', [
          for (final b in DueBucket.values)
            MenuChoice(
              'due-${b.name}',
              b.label,
              checked: _filter.due.contains(b),
              onPress: () => setState(
                () => _filter = _filter.copyWith(due: flip(_filter.due, b)),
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
    final buttons = Wrap(
      spacing: t.space.inlineGap,
      runSpacing: t.space.inlineGap,
      children: [filter, group, ?foldAll],
    );
    return wide
        ? Row(
            spacing: t.space.inlineGap,
            children: [
              Expanded(child: search),
              buttons,
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: t.space.inlineGap,
            children: [
              search,
              Align(alignment: Alignment.centerLeft, child: buttons),
            ],
          );
  }
}
