import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart';
import '../state/workspace_session.dart';
import '../state/workspace_stats.dart';
import '../theme/tokens.dart';
import 'about_card.dart';
import 'card_box.dart';
import 'grid.dart';
import 'chips.dart';
import 'empty_state.dart';
import 'page_layout.dart';
import 'parts.dart' show ItemRow;
import 'placeholder_card.dart';
import 'project_overview.dart' show StatTileData, StatTiles;
import 'progress_bar.dart';
import 'section_card.dart';
import 'status_bar.dart';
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

  Widget _build(BuildContext context) {
    final t = tokensOf(context);
    final clock = now ?? DateTime.now();
    final s = _stats(clock);
    final tiles = StatTiles(
      keyPrefix: 'ws-tile',
      spread: true,
      stats: [
        StatTileData(
          'projects',
          'Projects',
          s.projects.length,
          caption: '${s.completedProjects} completed',
        ),
        StatTileData(
          'tasks',
          'Tasks',
          s.taskTotal,
          caption: '${s.taskOpen} open',
        ),
        StatTileData(
          'rate',
          'Completion rate',
          s.completionRate,
          valueText: '${s.completionRate}%',
          caption: 'across all projects',
        ),
        StatTileData('events', 'Events this week', s.eventsThisWeek),
      ],
    );
    final byStatus = _ByStatus(stats: s);
    final upcoming = _NextUp(state: state, stats: s, now: clock);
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
                _Portfolio(state: state, stats: s, now: clock),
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

/// One row per project: name, status, progress, open, overdue, next due. A
/// press opens the project's tab. On a narrow card each row stacks its cells.
class _Portfolio extends StatelessWidget {
  const _Portfolio({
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

    Widget head(String text, [double? width]) {
      final label = Text(text, style: muted, maxLines: 1);
      return width == null ? Expanded(child: label) : col(width, label);
    }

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
              color: r.overdue > 0 ? t.statusBlocked : t.muted,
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

    Widget rule() => Container(height: t.borders.hairline, color: t.divider);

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
                SizedBox(
                  height: t.sizes.tableHead,
                  child: Row(
                    spacing: t.sizes.tableColGap,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      head('Project'),
                      head('Status', t.sizes.tableColStatus),
                      head('Progress', t.sizes.tableColProgress),
                      head('Open', t.sizes.tableColCount),
                      head('Overdue', t.sizes.tableColOverdue),
                      head('Due', t.sizes.tableColDate),
                    ],
                  ),
                ),
                rule(),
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

/// A segmented bar of all tasks by status, with a count and share per status.
class _ByStatus extends StatelessWidget {
  const _ByStatus({required this.stats});
  final WorkspaceStats stats;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final muted = t.type.captionStyle.copyWith(color: t.muted);
    final segments = taskStatusSegments(t, stats.byStatus);
    return SectionCard(
      key: const Key('ws-by-status'),
      title: 'Tasks by status',
      children: [
        if (stats.taskTotal == 0)
          const EmptyState('No tasks yet', key: Key('ws-by-status-empty'))
        else ...[
          SegmentedBar(segments: segments, keyPrefix: 'ws-bar'),
          SizedBox(height: t.space.rowGap),
          for (final s in segments)
            Padding(
              padding: EdgeInsets.symmetric(vertical: t.space.rowGap),
              child: Row(
                spacing: t.space.inlineGap,
                children: [
                  StatusDot(null, color: s.color),
                  Expanded(child: Text(s.label, style: t.type.bodyStyle)),
                  Text(
                    '${s.count}',
                    key: Key('ws-count-${s.id}'),
                    style: t.type.bodyStyle,
                  ),
                  Text(
                    '${stats.percentOf(s.id)}%',
                    key: Key('ws-share-${s.id}'),
                    style: muted,
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

/// The next events and due tasks across the workspace, with their project.
class _NextUp extends StatelessWidget {
  const _NextUp({required this.state, required this.stats, required this.now});
  final AppState state;
  final WorkspaceStats stats;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final today = wallDay(wallNow(now));
    return SectionCard(
      key: const Key('ws-upcoming'),
      title: 'Upcoming',
      children: [
        if (stats.upcoming.isEmpty)
          const EmptyState('Nothing coming up', key: Key('ws-upcoming-empty'))
        else
          for (final i in stats.upcoming)
            ItemRow(
              key: Key('ws-upcoming-${i.id}'),
              icon: i.isEvent ? FLucideIcons.calendar : FLucideIcons.listChecks,
              title: i.title,
              note: [dayLabel(i.day, today), ?i.project].join(' · '),
              onPress: () =>
                  i.isEvent ? state.clickEvent(i.uid) : state.clickTask(i.uid),
            ),
      ],
    );
  }
}

/// The Tasks, Calendar and Notes workspace pages: a header and a marked
/// placeholder until they are built.
class WorkspacePlaceholderPage extends StatelessWidget {
  const WorkspacePlaceholderPage({
    super.key,
    required this.state,
    required this.page,
  });
  final AppState state;
  final WorkspacePage page;

  /// 'Tasks', 'Calendar' or 'Notes'.
  static String labelOf(WorkspacePage p) => switch (p) {
    WorkspacePage.tasks => 'Tasks',
    WorkspacePage.calendar => 'Calendar',
    WorkspacePage.notes => 'Notes',
    WorkspacePage.overview => 'Overview',
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      final t = tokensOf(context);
      final n = state.projectIndex.projects().length;
      final what = switch (page) {
        WorkspacePage.tasks => 'task',
        WorkspacePage.calendar => 'event',
        _ => 'note',
      };
      final label = labelOf(page);
      return PageScroll(
        key: Key('ws-page-${page.name}'),
        fab: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: t.space.cardGap,
          children: [
            Text(
              'Every $what across $n ${n == 1 ? 'project' : 'projects'}',
              key: const Key('ws-subtitle'),
              style: t.type.captionStyle.copyWith(color: t.muted),
            ),
            CardBox(
              padding: EdgeInsets.all(t.space.cardInset),
              child: PlaceholderCard(
                name: 'ws-${page.name}',
                title: label,
                willBe: 'Coming soon',
              ),
            ),
          ],
        ),
      );
    },
  );
}
