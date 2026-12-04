import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart';
import '../state/workspace_session.dart';
import '../state/workspace_stats.dart';
import '../theme/tokens.dart';
import 'card_box.dart';
import 'count_badge.dart';
import 'chips.dart';
import 'empty_state.dart';
import 'overflow_tip.dart';
import 'page_layout.dart';
import 'parts.dart' show ActionButton, ItemRow;
import 'placeholder_card.dart';
import 'project_overview.dart' show StatTileData, StatTiles;
import 'projects_panel.dart' show ProjectProgressBar, showNewProjectDialog;
import 'section_card.dart';
import 'status_bar.dart';
import 'theme.dart';
import 'workspace_avatar.dart';

/// The workspace's name for headings; 'Workspace' when it has none.
String workspaceTitle(AppState state) {
  final n = state.currentSpaceName?.trim() ?? '';
  return n.isEmpty ? 'Workspace' : n;
}

/// The page title block: [title], a muted [subtitle] and an optional [action]
/// at the right.
class _WorkspaceHeader extends StatelessWidget {
  const _WorkspaceHeader({this.title, required this.subtitle, this.action});

  /// Omitted when the shared page header already names the workspace.
  final String? title;
  final String subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: t.space.inlineGap,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: t.space.rowGap,
            children: [
              if (title != null)
                Text(
                  title!,
                  key: const Key('ws-title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.type.titleStyle,
                ),
              Text(
                subtitle,
                key: const Key('ws-subtitle'),
                style: t.type.captionStyle.copyWith(color: t.muted),
              ),
            ],
          ),
        ),
        ?action,
      ],
    );
  }
}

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
    final name = workspaceTitle(state);
    final tiles = StatTiles(
      keyPrefix: 'ws-tile',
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
      child: LayoutBuilder(
        builder: (context, c) {
          final twoUp = c.maxWidth >= Tokens.wideBreakpoint;
          final header = _WorkspaceHeader(
            subtitle: 'Health of every project in $name',
            action: state.editable
                ? ActionButton(
                    'New project',
                    key: const Key('ws-new-project'),
                    onPress: (ctx) => showNewProjectDialog(ctx, state),
                  )
                : null,
          );
          final portfolio = _Portfolio(state: state, stats: s);
          Widget stack(List<Widget> children) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: t.space.cardGap,
            children: children,
          );
          // Wide: Portfolio, with the header and tiles above it, takes two
          // thirds; the right third runs the full height beside them.
          if (twoUp) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: t.space.cardGap,
              children: [
                Expanded(flex: 2, child: stack([header, tiles, portfolio])),
                Expanded(child: stack([byStatus, upcoming])),
              ],
            );
          }
          return stack([header, tiles, portfolio, byStatus, upcoming]);
        },
      ),
    );
  }
}

/// One row per project: name, open, overdue, progress, next due, status. A
/// press opens the project's tab. On a narrow card each row stacks its cells.
class _Portfolio extends StatelessWidget {
  const _Portfolio({required this.state, required this.stats});
  final AppState state;
  final WorkspaceStats stats;

  static const _health = {
    ProjectHealth.active: 'Active',
    ProjectHealth.atRisk: 'At risk',
    ProjectHealth.completed: 'Completed',
    ProjectHealth.empty: 'Empty',
  };

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) =>
        _card(context, c.maxWidth >= Tokens.tableBreakpoint),
  );

  Widget _card(BuildContext context, bool wide) {
    final t = tokensOf(context);
    final muted = t.type.captionStyle.copyWith(color: t.muted);
    final today = wallDay(wallNow(DateTime.now()));

    Widget chip(ProjectRow r) {
      final label = _health[r.health]!;
      return KeyedSubtree(
        key: Key('ws-health-${r.uid}'),
        child: r.health == ProjectHealth.atRisk
            ? CountBadge(r.overdue, tone: BadgeTone.danger, text: label)
            : TagChip(label),
      );
    }

    Widget progress(ProjectRow r) => Row(
      spacing: t.space.inlineGap,
      children: [
        Expanded(child: ProjectProgressBar(r.progress)),
        Text('${r.percent}%', key: Key('ws-percent-${r.uid}'), style: muted),
      ],
    );

    Widget nameCell(ProjectRow r) => Row(
      spacing: t.space.inlineGap,
      children: [
        WorkspaceAvatar(name: r.name, size: t.icons.tree),
        Expanded(child: OverflowTip(r.name, style: t.type.bodyStyle)),
      ],
    );

    String due(ProjectRow r) =>
        r.nextDue == null ? 'None' : dayLabel(r.nextDue!, today);

    Widget head(String text, int flex) => Expanded(
      flex: flex,
      child: Text(text, style: muted),
    );

    Widget wideRow(ProjectRow r) => Row(
      spacing: t.space.inlineGap,
      children: [
        Expanded(flex: 4, child: nameCell(r)),
        Expanded(
          flex: 1,
          child: Text('${r.open}', key: Key('ws-open-${r.uid}')),
        ),
        Expanded(
          flex: 1,
          child: Text('${r.overdue}', key: Key('ws-overdue-${r.uid}')),
        ),
        Expanded(flex: 3, child: progress(r)),
        Expanded(flex: 2, child: Text(due(r), key: Key('ws-due-${r.uid}'))),
        Expanded(
          flex: 2,
          child: Align(alignment: Alignment.centerLeft, child: chip(r)),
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

    Widget row(ProjectRow r) => FTappable(
      key: Key('ws-project-${r.uid}'),
      behavior: HitTestBehavior.opaque,
      semanticsLabel: r.name,
      onPress: () => state.guarded(() => state.openProjectTab(r.uid)),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: t.space.rowGap),
        child: wide ? wideRow(r) : narrowRow(r),
      ),
    );

    return SectionCard(
      key: const Key('ws-portfolio'),
      title: 'Portfolio',
      children: [
        if (stats.projects.isEmpty)
          const EmptyState('No projects yet', key: Key('ws-portfolio-empty'))
        else ...[
          if (wide)
            Row(
              spacing: t.space.inlineGap,
              children: [
                head('Project', 4),
                head('Open', 1),
                head('Overdue', 1),
                head('Progress', 3),
                head('Next due', 2),
                head('Status', 2),
              ],
            ),
          for (final r in stats.projects) row(r),
        ],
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
              key: Key('ws-upcoming-${i.uid}'),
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
            _WorkspaceHeader(
              title: label,
              subtitle:
                  'Every $what across $n ${n == 1 ? 'project' : 'projects'}',
            ),
            CardBox(
              padding: EdgeInsets.all(t.space.cardPadding),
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
