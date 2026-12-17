import 'hairline.dart';

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart';
import '../state/workspace_session.dart';
import '../state/workspace_stats.dart';
import '../theme/tokens.dart';
import 'about_card.dart';
import 'grid.dart';
import 'chips.dart';
import 'empty_state.dart';
import 'page_layout.dart';
import 'parts.dart' show ActionButton;
import 'project_overview.dart' show StatTileData, StatTiles;
import 'progress_bar.dart';
import 'section_card.dart';
import 'section_registry.dart'
    show workspaceListPages, workspaceOverviewIcon, workspaceTasksPage;
import 'segmented.dart';
import 'table_head.dart';
import 'tasks_by_status_card.dart';
import 'upcoming_card.dart';
import 'theme.dart';
import 'workspace_avatar.dart';

/// The Workspace Overview: a fixed dashboard of the open workspace (header,
/// stat strip, Portfolio, Tasks by status, Upcoming), computed from all of its
/// tasks, events and projects by [WorkspaceStats].
class WorkspaceOverviewPage extends StatelessWidget {
  const WorkspaceOverviewPage({super.key, required this.state, this.now});
  final AppState state;

  /// Clock override for tests.
  final DateTime? now;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => _build(context),
  );

  WorkspaceStats _stats(DateTime clock) {
    final ix = state.projectIndex;
    return WorkspaceStats.compute(
      projects: [
        for (final p in ix.projects())
          (uid: p.uid, name: p.summary.isEmpty ? 'Untitled' : p.summary),
      ],
      tasks: state.tasks,
      notes: state.notes,
      events: state.events,
      projectOf: (uid) => ix.projectOf(uid)?.uid,
      now: clock,
    );
  }

  /// Shown while the workspace has notes, tasks or events outside every
  /// project: one press files them all into General (one Undo).
  Widget _looseCard() {
    final n = state.looseItemUids.length;
    return SectionCard(
      key: const Key('ws-loose'),
      title: 'Outside projects',
      children: [
        Text(
          '$n item${n == 1 ? '' : 's'} not in a project',
          key: const Key('ws-loose-count'),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: ActionButton(
            'Move to General',
            key: const Key('ws-loose-move'),
            onPress: (_) => state.moveLooseToGeneral(),
          ),
        ),
      ],
    );
  }

  Widget _build(BuildContext context) {
    final t = tokensOf(context);
    final clock = now ?? DateTime.now();
    final s = _stats(clock);
    // A tile opens the page it counts: Calendar and Tasks are workspace pages;
    // Projects scrolls to the Portfolio card.
    VoidCallback? toPage(WorkspacePage p, bool held) =>
        !held ? null : () => state.guarded(() => state.showWorkspacePage(p));
    final VoidCallback? toTasks = toPage(
      WorkspacePage.tasks,
      state.supportsTasks && workspaceTasksPage,
    );
    final tiles = StatTiles(
      keyPrefix: 'ws-tile',
      spread: true,
      stats: [
        StatTileData(
          'projects',
          'Projects',
          s.projects.length,
          onPress: () {
            final c = _portfolioKey.currentContext;
            if (c != null) {
              Scrollable.ensureVisible(c, duration: t.motion.medium);
            }
          },
          caption: '${s.completedProjects} completed',
        ),
        StatTileData(
          'tasks',
          'Tasks',
          s.onlyTaskTotal,
          onPress: toTasks,
          caption: '${s.onlyTaskOpen} open',
        ),
        StatTileData(
          'rate',
          'Completion rate',
          s.completionRate,
          onPress: toTasks,
          valueText: '${s.completionRate}%',
          caption: 'across all projects',
        ),
        StatTileData(
          'events',
          'Events this week',
          s.eventsThisWeek,
          onPress: toPage(WorkspacePage.calendar, state.supportsEvents),
        ),
      ],
    );
    final byStatus = TasksByStatusCard(stats: s, keyPrefix: 'ws');
    final upcoming = UpcomingCard(
      keyPrefix: 'ws-upcoming',
      items: s.upcoming,
      now: clock,
      onOpen: (i) =>
          i.isEvent ? state.clickEvent(i.uid) : state.clickTask(i.uid),
    );
    return PageScroll(
      key: const Key('ws-overview'),
      fab: true,
      // Wide: the stat strip, About and Portfolio in 7 columns beside Tasks
      // by status and Upcoming in 5; narrow, all stack in that order. One
      // gap (cardGap) everywhere: between tiles, cards, and stacked columns.
      child: Grid12(
        cells: [
          GridCell(
            span: 7,
            child: CardStack(
              children: [
                tiles,
                if (state.editable && state.looseItemUids.isNotEmpty)
                  _looseCard(),
                AboutCard(
                  // One card per workspace: a switch drops an open edit
                  // (its draft is cancelled), and Save writes to the
                  // workspace the card was built for.
                  key: ValueKey('about-${state.currentSpaceId}'),
                  keyPrefix: 'ws-about',
                  text: state.currentDescription,
                  editable: state.editable && state.canDescribe,
                  onSave: (text) => state.setWorkspaceDescription(
                    text,
                    id: state.currentSpaceId,
                  ),
                ),
                _Portfolio(
                  key: _portfolioKey,
                  state: state,
                  stats: s,
                  now: clock,
                ),
              ],
            ),
          ),
          GridCell(
            span: 5,
            minWidth: t.sizes.sideColumnMin,
            child: CardStack(children: [byStatus, upcoming]),
          ),
        ],
      ),
    );
  }
}

final _portfolioKey = GlobalKey();

/// One row per project: name, status, progress, open, overdue, next due. A
/// press opens the project's tab. On a narrow card each row stacks its cells.
class _Portfolio extends StatelessWidget {
  const _Portfolio({
    super.key,
    required this.state,
    required this.stats,
    required this.now,
  });
  final AppState state;
  final WorkspaceStats stats;
  final DateTime now;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) =>
        _card(context, c.maxWidth >= Tokens.tableBreakpoint),
  );

  Widget _card(BuildContext context, bool wide) {
    final t = tokensOf(context);
    final muted = t.type.captionStyle.copyWith(color: t.muted);
    final today = wallDay(wallNow(now));

    Widget chip(ProjectRow r) => KeyedSubtree(
      key: Key('ws-health-${r.uid}'),
      child: StatusPill(r.status),
    );

    Widget progress(ProjectRow r) => Row(
      spacing: t.space.inlineGap,
      children: [
        Expanded(child: ProjectProgressBar(r.progress)),
        SizedBox(
          width: t.sizes.tablePercent,
          child: Text(
            '${r.percent}%',
            key: Key('ws-percent-${r.uid}'),
            style: muted,
            maxLines: 1,
          ),
        ),
      ],
    );

    Widget nameCell(ProjectRow r) =>
        AvatarTitle(r.name, look: state.projectLookOf(r.uid), text: r.name);

    String due(ProjectRow r) =>
        r.nextDue == null ? '—' : dayLabel(r.nextDue!, today);

    // The fixed columns, as the header and the rows both lay them out.
    Widget col(double width, Widget child) =>
        SizedBox(width: width, child: child);

    Widget wideRow(ProjectRow r) => Row(
      spacing: t.sizes.tableColGap,
      children: [
        Expanded(child: nameCell(r)),
        col(
          t.sizes.tableColStatus,
          Align(alignment: Alignment.centerLeft, child: chip(r)),
        ),
        col(t.sizes.tableColProgress, progress(r)),
        col(
          t.sizes.tableColCount,
          Text('${r.open}', key: Key('ws-open-${r.uid}')),
        ),
        col(
          t.sizes.tableColOverdue,
          Text(
            '${r.overdue}',
            key: Key('ws-overdue-${r.uid}'),
            style: t.type.bodyStyle.copyWith(
              color: r.overdue > 0 ? t.dangerTone : t.muted,
            ),
          ),
        ),
        col(
          t.sizes.tableColDate,
          Text(
            due(r),
            key: Key('ws-due-${r.uid}'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: r.nextDue == null
                ? t.type.bodyStyle.copyWith(color: t.muted)
                : null,
          ),
        ),
      ],
    );

    Widget narrowRow(ProjectRow r) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.rowGap,
      children: [
        // At large text the status wraps under the name rather than
        // squeezing it to nothing.
        if (MediaQuery.textScalerOf(context).scale(1) > _largeText) ...[
          nameCell(r),
          Align(alignment: Alignment.centerLeft, child: chip(r)),
        ] else
          Row(
            spacing: t.space.inlineGap,
            children: [
              Expanded(child: nameCell(r)),
              chip(r),
            ],
          ),
        progress(r),
        Text(
          [
            '${r.open} open',
            if (r.overdue > 0) '${r.overdue} overdue',
            'next ${due(r)}',
          ].join(' · '),
          key: Key('ws-summary-${r.uid}'),
          style: muted,
        ),
      ],
    );

    Widget rule() => const HairlineRule();

    Widget row(ProjectRow r) => FTappable(
      key: Key('ws-project-${r.uid}'),
      behavior: HitTestBehavior.opaque,
      semanticsLabel: r.name,
      onPress: () => state.guarded(() => state.openProjectTab(r.uid)),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: t.sizes.tableRow),
        child: Align(
          alignment: Alignment.centerLeft,
          child: wide
              ? wideRow(r)
              : Padding(
                  padding: EdgeInsets.symmetric(vertical: t.space.rowGap),
                  child: narrowRow(r),
                ),
        ),
      ),
    );

    return SectionCard(
      key: const Key('ws-portfolio'),
      title: 'Portfolio',
      children: [
        if (stats.projects.isEmpty)
          const EmptyState('No projects yet', key: Key('ws-portfolio-empty'))
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide) ...[
                TableHeadRow(
                  cells: [
                    const TableHeadCell('Project'),
                    TableHeadCell('Status', width: t.sizes.tableColStatus),
                    TableHeadCell('Progress', width: t.sizes.tableColProgress),
                    TableHeadCell('Open', width: t.sizes.tableColCount),
                    TableHeadCell('Overdue', width: t.sizes.tableColOverdue),
                    TableHeadCell('Due', width: t.sizes.tableColDate),
                  ],
                ),
              ],
              for (final (i, r) in stats.projects.indexed) ...[
                if (i > 0) rule(),
                row(r),
              ],
            ],
          ),
      ],
    );
  }
}

/// The text scale from which a row stacks what sits beside its name.
const _largeText = 1.3;

/// The panel and header name of workspace page [p]: 'Tasks', 'Calendar',
/// 'Notes', 'Inbox' or 'Overview'.
String workspacePageLabel(WorkspacePage p) => switch (p) {
  WorkspacePage.tasks => 'Tasks',
  WorkspacePage.calendar => 'Calendar',
  WorkspacePage.notes => 'Notes',
  WorkspacePage.overview => 'Overview',
  WorkspacePage.myWork => 'Home',
};

/// The glyph of workspace page [p], the one the rail entries use too.
IconData workspacePageIcon(WorkspacePage p) => switch (p) {
  WorkspacePage.tasks => FLucideIcons.listChecks,
  WorkspacePage.calendar => FLucideIcons.calendar,
  WorkspacePage.notes => FLucideIcons.fileText,
  WorkspacePage.overview => workspaceOverviewIcon,
  WorkspacePage.myWork => FLucideIcons.house,
};

/// A workspace page's Overview | Tasks | Calendar switcher (Notes while its
/// page is on), placed by [PageSwitcherRow]. A page its switch or the Space's
/// collection hides is not offered.
class WorkspacePageSwitcher extends StatelessWidget {
  const WorkspacePageSwitcher({
    super.key,
    required this.state,
    this.fullWidth = false,
    this.iconsOnly = false,
  });
  final AppState state;
  final bool fullWidth, iconsOnly;

  /// The pages offered, in order.
  static List<WorkspacePage> pagesOf(AppState state) => [
    WorkspacePage.overview,
    if (workspaceListPages && state.supportsNotes) WorkspacePage.notes,
    if (workspaceTasksPage && state.supportsTasks) WorkspacePage.tasks,
    if (state.supportsEvents) WorkspacePage.calendar,
  ];

  @override
  Widget build(BuildContext context) => Segmented<WorkspacePage>(
    key: const Key('ws-tabs'),
    value: state.workspacePage ?? WorkspacePage.overview,
    onChanged: (p) => state.guarded(() {
      state.openFolder(null);
      state.showWorkspacePage(p);
    }),
    fullWidth: fullWidth,
    iconsOnly: iconsOnly,
    segments: [
      for (final p in pagesOf(state))
        Segment(
          p,
          workspacePageLabel(p),
          'ws-tab-${p.name}',
          icon: workspacePageIcon(p),
        ),
    ],
  );
}
