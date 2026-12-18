import 'package:davdart/davdart.dart' show Note, ProjectIndex;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/key_nav.dart';
import '../state/tag_rules.dart';
import '../state/task_list_rules.dart';
import '../theme/tokens.dart';
import 'chips.dart' show StatusDot, statusToneOf;
import 'collapsible_section.dart';
import 'empty_state.dart';
import 'hairline.dart';
import 'list_page_parts.dart';
import 'menu_button.dart';
import 'page_layout.dart';
import 'parts.dart' show field, IconAction;
import 'property/property_defs.dart' show filterStatusWords, statusWordOf;
import 'task_menu.dart' show showNewTaskDialog;
import 'table_head.dart';
import 'theme.dart';
import 'work_item_row.dart';

/// The Tasks view: one list of tasks (action items; My issues also lists the
/// cards assigned to the viewer, with a Kind filter), grouped by due by default, with search and Filter and Group menus.
/// One component at three levels, set by [scope]: every Space's tasks (My
/// work, assigned to me by default), the open workspace's across all projects,
/// or one project's ([projectUid]). Filter, group and the collapsed groups
/// live in the view (a workspace or project switch starts them over).
class TasksView extends StatefulWidget {
  const TasksView({
    super.key,
    required this.state,
    required this.scope,
    this.projectUid,
    this.now,
  }) : assert(scope != TasksScope.project || projectUid != null);
  final AppState state;
  final TasksScope scope;

  /// The project of a [TasksScope.project] view.
  final String? projectUid;

  /// Clock override for tests.
  final DateTime? now;

  @override
  State<TasksView> createState() => _TasksViewState();
}

class _TasksViewState extends State<TasksView> {
  final _search = TextEditingController();
  late var _filter = TaskListFilter(
    showDone: false,
    assignee: widget.scope == TasksScope.me ? TaskListFilter.mine : null,
  );
  var _by = TaskGroupBy.due;
  // The finished tasks start folded.
  final _folds = GroupFolds()
    ..set('due-done', true)
    ..set('status-done', true);

  // The Space of each other-Space project in the list (My work).
  Map<String, String> _projectSpace = const {};

  AppState get state => widget.state;
  TasksScope get scope => widget.scope;

  @override
  void initState() {
    super.initState();
    // Today's Overdue and Due today counts open My issues on that bucket.
    final due = widget.scope == TasksScope.me ? state.takeMyIssuesDue() : null;
    if (due != null) _filter = _filter.copyWith(due: {due});
  }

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
    final openId = state.currentSpaceId ?? '';
    // My work spans Spaces: its projects are named after their Space, and the
    // other Spaces' come from their snapshots.
    final spaced = scope == TasksScope.me && state.hasManySpaces;
    String named(String space, String name) {
      final sp = spaced ? state.spaceName(space) : null;
      return sp == null ? name : '$sp · $name';
    }

    String titled(Note p) => p.summary.isEmpty ? 'Untitled' : p.summary;
    final others = scope == TasksScope.me
        ? state.otherProjectIndexes
        : const <String, ProjectIndex>{};
    _projectSpace = {
      for (final e in others.entries)
        for (final p in e.value.projects()) p.uid: e.key,
    };
    final projects = [
      for (final p in ix.projects())
        (uid: p.uid, name: named(openId, titled(p))),
      for (final e in others.entries)
        for (final p in e.value.projects())
          (uid: p.uid, name: named(e.key, titled(p))),
    ];
    final entries = tasksViewEntries(
      tasks: scope == TasksScope.me
          ? state.allTasksAll
          : [for (final t in state.tasks) (spaceId: openId, item: t)],
      openSpaceId: openId,
      projectOf: (space, uid) => space == openId
          ? ix.projectOf(uid)?.uid
          : others[space]?.projectOf(uid)?.uid,
      cards: scope == TasksScope.me ? state.allCardsAll : const [],
      cardTitles: state.cardTitlesAll,
      me: state.meName,
      now: clock,
      project: scope == TasksScope.project ? widget.projectUid : null,
    );
    final groups = groupTaskEntries(
      entries,
      by: _by,
      filter: _filter,
      projects: projects,
      statusLabel: statusWordOf,
      mergeUpcoming: true,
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
              final sp = e.spaceId;
              if (sp == null) {
                await state.openNote(e.uid, mode: mode);
              } else {
                await state.openItemIn(sp, e.uid, mode: mode);
              }
            },
            hidden: () => _folds.isCollapsed(_groupKey(g)),
          ),
    ]);

    final canAdd = state.supportsTasks && state.tasksEditable;
    return PageScroll(
      key: Key(switch (scope) {
        TasksScope.me => 'me-page-tasks',
        TasksScope.workspace => 'ws-page-tasks',
        TasksScope.project => 'proj-page-tasks',
      }),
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
          width: c.maxWidth,
          now: clock,
          canAdd: canAdd,
        ),
      ),
    );
  }

  Widget _list(
    BuildContext context, {
    required List<({String uid, String name})> projects,
    required List<String> tags,
    required List<TaskGroup> groups,
    required int total,
    required bool wide,
    required double width,
    required DateTime now,
    required bool canAdd,
  }) {
    final t = tokensOf(context);
    final nameOf = {for (final p in projects) p.uid: p.name};
    // A project's own view names no project. The user space holds no
    // projects: its page has no Project column, chip or filter (one that
    // lists only 'No project' says nothing). My work always names where a
    // task lives (its project, else its Space).
    final wantProject = scope == TasksScope.me
        ? true
        : scope == TasksScope.workspace && projects.isNotEmpty;
    // My issues are the viewer's own: the column shows once the filter
    // lets others in.
    final wantAssignee =
        scope != TasksScope.me || _filter.assignee != TaskListFilter.mine;
    // The title takes the width the fixed columns leave. Under its least
    // width the Project, then the Assignee column drop out (the stacked row
    // still shows them as chips).
    double fixedCols({required bool assignee, required bool project}) {
      final s = t.sizes;
      final cols = [
        s.tableColStatus,
        s.listColPriority,
        s.listColDue,
        if (assignee) s.listColAssignee,
        if (project) s.listColProject,
        listMoreWidth(context),
      ];
      return cols.fold(0.0, (a, b) => a + b) + s.tableColGap * cols.length;
    }

    bool fits(bool assignee, bool project) =>
        width - fixedCols(assignee: assignee, project: project) >=
        t.sizes.listTitleMin;
    final showProject = wantProject && (!wide || fits(wantAssignee, true));
    final showAssignee = wantAssignee && (!wide || fits(true, showProject));
    WorkItemProject? projectOf(TaskListEntry e) {
      final uid = e.projectUid;
      if (uid != null) {
        final sp = _projectSpace[uid];
        return (
          name: nameOf[uid] ?? 'Untitled',
          look: sp == null ? state.projectLookOf(uid) : state.workspaceLook(sp),
        );
      }
      if (scope != TasksScope.me) return null;
      final sp = e.spaceId ?? state.currentSpaceId;
      if (sp == null) return null;
      final name = state.spaceName(sp);
      return name == null ? null : (name: name, look: state.workspaceLook(sp));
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
            showAssignee: showAssignee,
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
                  scope == TasksScope.me ? 'Issue' : 'Task',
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
                if (showAssignee)
                  TableHeadCell('Assignee', width: t.sizes.listColAssignee),
                if (showProject)
                  TableHeadCell(
                    scope == TasksScope.me ? 'Workspace' : 'Project',
                    width: t.sizes.listColProject,
                  ),
                TableHeadCell('', width: listMoreWidth(context)),
              ],
            ),
          ),
        if (total == 0)
          EmptyState(
            scope == TasksScope.me ? EmptyText.noIssues : EmptyText.noTasks,
            centered: true,
            key: const Key('wt-empty'),
          )
        else if (groups.isEmpty)
          const EmptyState(
            EmptyText.noMatches,
            centered: true,
            key: Key('wt-no-match'),
          )
        else if (_by == TaskGroupBy.none)
          rows(groups.single)
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            // Groups are sections: a section gap between them, so a heading
            // sits closer to its own rows than to the group above.
            spacing: t.space.sectionGap,
            children: [
              for (final g in groups)
                CollapsibleSection(
                  key: Key('wt-group-${_groupKey(g)}'),
                  id: 'wt-group-${_groupKey(g)}',
                  title: g.label,
                  groupHeading: true,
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
        hint: scope == TasksScope.me ? 'Search issues' : 'Search tasks',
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
        if (scope == TasksScope.me)
          MenuSection('Kind', [
            for (final k in TaskKind.values)
              MenuChoice(
                'kind-${k.name}',
                k.label,
                checked: _filter.kind == k,
                onPress: () =>
                    setState(() => _filter = _filter.copyWith(kind: k)),
              ),
          ]),
        MenuSection('Assignee', [
          for (final (id, label) in [
            (null, 'All'),
            (TaskListFilter.mine, 'Mine'),
            (TaskListFilter.unassigned, 'Unassigned'),
            for (final n in state.assigneeNames)
              if (n != state.meName) (n, '@$n'),
          ])
            MenuChoice(
              'assignee-${id == null
                  ? 'all'
                  : id == TaskListFilter.mine
                  ? 'mine'
                  : id == TaskListFilter.unassigned
                  ? 'unassigned'
                  : id}',
              label,
              checked: _filter.assignee == id,
              onPress: () => setState(
                () => _filter = id == null
                    ? _filter.copyWith(clearAssignee: true)
                    : _filter.copyWith(assignee: id),
              ),
            ),
        ]),
        MenuSection('Created', [
          MenuChoice(
            'created-me',
            'Created by me',
            checked: _filter.createdByMe,
            onPress: () => setState(
              () =>
                  _filter = _filter.copyWith(createdByMe: !_filter.createdByMe),
            ),
          ),
        ]),
        MenuSection('Status', [
          for (final (s, label) in filterStatusWords)
            MenuChoice(
              'status-$s',
              label,
              dot: s,
              checked: _filter.statuses.contains(s),
              onPress: () => setState(
                () => _filter = _filter.copyWith(
                  statuses: flipped(_filter.statuses, s),
                ),
              ),
            ),
        ]),
        if (projects.isNotEmpty && scope != TasksScope.project)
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
        MenuSection('Show', [
          MenuChoice(
            'show-done',
            'Show done',
            checked: _filter.showDone,
            onPress: () => setState(
              () => _filter = _filter.copyWith(showDone: !_filter.showDone),
            ),
          ),
        ]),
      ],
      onReset: () => setState(
        () => _filter = TaskListFilter(
          query: _filter.query,
          showDone: _filter.showDone,
        ),
      ),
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
            if (b != TaskGroupBy.project || scope != TasksScope.project)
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
            onPress: () => showNewTaskDialog(
              context,
              state,
              // Project: that project. Workspace: no parent, so the usual
              // routing files it in General. My work: the project the last
              // task was filed under (the dialog's picker changes it).
              // My work files into the open Space: the dialog names it.
              spaceLabel: scope == TasksScope.me && state.hasManySpaces
                  ? state.currentSpaceName
                  : null,
              parentUid: switch (scope) {
                TasksScope.project => widget.projectUid,
                TasksScope.workspace => null,
                TasksScope.me => state.lastTaskParentIn(state.currentSpaceId),
              },
            ),
          );
    return ListToolbar(
      search: search,
      buttons: [filter, group, ?foldAll],
      action: add,
      wide: wide,
    );
  }
}
