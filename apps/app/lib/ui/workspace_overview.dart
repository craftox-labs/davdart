import 'hairline.dart';

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart';
import '../state/portfolio_rules.dart';
import '../state/workspace_session.dart';
import '../state/workspace_stats.dart';
import '../theme/tokens.dart';
import 'about_card.dart';
import 'card_link.dart';
import 'grid.dart';
import 'chips.dart';
import 'empty_state.dart';
import 'home_board.dart' show kindIcon;
import 'page_layout.dart';
import 'parts.dart' show ActionButton, ItemRow;
import 'progress_bar.dart';
import 'recent_activity_card.dart';
import 'section_card.dart';
import 'section_label.dart';
import 'section_registry.dart' show workspaceOverviewIcon;
import 'segmented.dart';
import 'table_head.dart';
import 'upcoming_card.dart';
import 'theme.dart';
import 'workspace_avatar.dart';

/// The Workspace Overview, "how are my projects doing?": the Portfolio (health
/// from each project's latest status update, card progress, the project's own
/// due day), what needs attention (overdue, unassigned, outside projects), the
/// workspace's recent activity, Upcoming and About.
class WorkspaceOverviewPage extends StatelessWidget {
  const WorkspaceOverviewPage({super.key, required this.state, this.now});
  final AppState state;

  /// Clock override for tests.
  final DateTime? now;

  /// Rows each Needs attention list shows before its See all.
  static const attentionLimit = 5;

  /// Rows of the workspace activity card.
  static const activityLimit = 8;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => _build(context),
  );

  WorkspaceStats _stats(DateTime clock) {
    final ix = state.projectIndex;
    return WorkspaceStats.compute(
      projects: [
        for (final p in ix.projects()) (uid: p.uid, name: projectName(p)),
      ],
      tasks: state.tasks,
      notes: state.notes,
      events: state.events,
      projectOf: (uid) => ix.projectOf(uid)?.uid,
      now: clock,
    );
  }

  /// "Outside projects": the workspace has notes, tasks or events outside
  /// every project; one press files them all into General (one Undo).
  Widget _looseSection() {
    final n = state.looseItemUids.length;
    return Column(
      key: const Key('ws-loose'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Outside projects', upper: false),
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

  /// Overdue and unassigned items across projects, each list capped with a
  /// See all (the workspace Tasks page) where one exists, then the loose card.
  Widget _attention(
    List<WorkItem> items,
    Map<String, String> names,
    DateTime clock,
  ) {
    final ix = state.projectIndex;
    final a = attentionOf(
      items: items,
      projectOf: (uid) => ix.projectOf(uid)?.uid,
      assigneeOf: (uid) {
        final item = state.findItem(uid);
        return item == null ? null : state.assigneeOfItem(item);
      },
      now: clock,
    );
    final today = wallDay(wallNow(clock));
    final tasksPage = state.supportsTasks;
    final loose = state.editable && state.looseItemUids.isNotEmpty;
    Widget row(String prefix, WorkItem i, {required bool overdue}) {
      final project = names[ix.projectOf(i.uid)?.uid];
      return ItemRow(
        key: Key('$prefix-${i.uid}'),
        icon: kindIcon(i.task != null, card: i.task == null),
        title: i.title,
        note: [
          if (i.due != null) dayLabel(i.due!, today),
          ?project,
        ].join(' · '),
        noteError: overdue,
        onPress: () =>
            i.task != null ? state.clickTask(i.uid) : state.clickNote(i.uid),
      );
    }

    Widget list(
      String id,
      String title,
      List<WorkItem> all, {
      required bool overdue,
    }) => Column(
      key: Key('ws-$id'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionLabel(
          '$title (${all.length})',
          upper: false,
          action: tasksPage && all.length > attentionLimit
              ? CardLink(
                  key: Key('ws-$id-all'),
                  label: 'See all',
                  onPress: () => state.guarded(
                    () => state.showWorkspacePage(WorkspacePage.tasks),
                  ),
                )
              : null,
        ),
        for (final i in all.take(attentionLimit))
          row('ws-$id', i, overdue: overdue),
      ],
    );
    return SectionCard(
      key: const Key('ws-attention'),
      title: 'Needs attention',
      children: [
        if (a.isEmpty && !loose)
          const EmptyState(
            EmptyText.nothingNeedsAttention,
            key: Key('ws-attention-empty'),
          ),
        if (a.overdue.isNotEmpty)
          list('overdue', 'Overdue', a.overdue, overdue: true),
        if (a.unassigned.isNotEmpty)
          list('unassigned', 'Unassigned', a.unassigned, overdue: false),
        if (loose) _looseSection(),
      ],
    );
  }

  Widget _build(BuildContext context) {
    final t = tokensOf(context);
    final clock = now ?? DateTime.now();
    final s = _stats(clock);
    final ix = state.projectIndex;
    final items = workItems(state.tasks, state.notes);
    final portfolio = buildPortfolio(
      projects: ix.projects(),
      items: items,
      updates: state.updateNotes,
      projectOf: (uid) => ix.projectOf(uid)?.uid,
      now: clock,
    );
    final names = {for (final p in portfolio) p.uid: p.name};
    final upcoming = UpcomingCard(
      keyPrefix: 'ws-upcoming',
      items: s.upcoming,
      now: clock,
      onOpen: (i) =>
          i.isEvent ? state.clickEvent(i.uid) : state.clickTask(i.uid),
    );
    final activity = RecentActivityCard(
      keyPrefix: 'ws-activity',
      title: 'Activity',
      state: state,
      entries: state.workspaceActivity(limit: activityLimit),
      now: clock,
      limit: activityLimit,
      markUnseen: true,
    );
    return PageScroll(
      key: const Key('ws-overview'),
      fab: true,
      // Wide: the Portfolio and Needs attention in 7 columns beside Activity,
      // Upcoming and About in 5; narrow, all stack in that order. One gap
      // (cardGap) everywhere: between cards and stacked columns.
      child: Grid12(
        cells: [
          GridCell(
            span: 7,
            child: CardStack(
              children: [
                _Portfolio(
                  key: _portfolioKey,
                  state: state,
                  entries: portfolio,
                  now: clock,
                ),
                _attention(items, names, clock),
              ],
            ),
          ),
          GridCell(
            span: 5,
            minWidth: t.sizes.sideColumnMin,
            child: CardStack(
              children: [
                activity,
                upcoming,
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
              ],
            ),
          ),
        ],
      ),
    );
  }
}

final _portfolioKey = GlobalKey();

/// One row per project: name, health, card progress, open, overdue and the
/// project's own due day. A press opens the project's tab. On a narrow card
/// each row stacks its cells.
class _Portfolio extends StatelessWidget {
  const _Portfolio({
    super.key,
    required this.state,
    required this.entries,
    required this.now,
  });
  final AppState state;
  final List<PortfolioEntry> entries;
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

    // The health pill; a stale project (open work, no recent update) adds a
    // quiet "stale" after it.
    Widget chip(PortfolioEntry r) => KeyedSubtree(
      key: Key('ws-health-${r.uid}'),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: t.space.inlineGap,
        children: [
          Flexible(child: HealthPill(r.health)),
          if (r.stale && r.health != null)
            Text(staleLabel, key: Key('ws-stale-${r.uid}'), style: muted),
        ],
      ),
    );

    Widget progress(PortfolioEntry r) => Row(
      spacing: t.space.inlineGap,
      children: [
        Expanded(child: ProjectProgressBar(r.cardProgress)),
        SizedBox(
          width: t.sizes.tablePercent,
          child: Text(
            r.cardsTotal == 0 ? '—' : '${r.cardsDone}/${r.cardsTotal}',
            key: Key('ws-percent-${r.uid}'),
            style: muted,
            maxLines: 1,
          ),
        ),
      ],
    );

    Widget nameCell(PortfolioEntry r) =>
        AvatarTitle(r.name, look: state.projectLookOf(r.uid), text: r.name);

    String due(PortfolioEntry r) =>
        r.due == null ? '—' : dayLabel(r.due!, today);

    // The fixed columns, as the header and the rows both lay them out.
    Widget col(double width, Widget child) =>
        SizedBox(width: width, child: child);

    Widget wideRow(PortfolioEntry r) => Row(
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
          Text('${r.row.open}', key: Key('ws-open-${r.uid}')),
        ),
        col(
          t.sizes.tableColOverdue,
          Text(
            '${r.row.overdue}',
            key: Key('ws-overdue-${r.uid}'),
            style: t.type.bodyStyle.copyWith(
              color: r.row.overdue > 0 ? t.dangerTone : t.muted,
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
            style: r.due == null
                ? t.type.bodyStyle.copyWith(color: t.muted)
                : null,
          ),
        ),
      ],
    );

    Widget narrowRow(PortfolioEntry r) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.rowGap,
      children: [
        // At large text the health wraps under the name rather than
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
            '${r.row.open} open',
            if (r.row.overdue > 0) '${r.row.overdue} overdue',
            'due ${due(r)}',
          ].join(' · '),
          key: Key('ws-summary-${r.uid}'),
          style: muted,
        ),
      ],
    );

    Widget rule() => const HairlineRule();

    Widget row(PortfolioEntry r) => FTappable(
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
        if (entries.isEmpty)
          // A load that failed never reaches applyNotes: show its error
          // instead of a blank card. Otherwise nothing is known to be empty
          // before the first load has finished.
          if (state.error != null && !state.notesLoaded)
            EmptyState(state.error!, error: true)
          else if (state.notesLoaded)
            const EmptyState(
              EmptyText.noProjects,
              key: Key('ws-portfolio-empty'),
            )
          else
            const SizedBox.shrink()
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide) ...[
                TableHeadRow(
                  cells: [
                    const TableHeadCell('Project'),
                    TableHeadCell('Health', width: t.sizes.tableColStatus),
                    TableHeadCell('Cards', width: t.sizes.tableColProgress),
                    TableHeadCell('Open', width: t.sizes.tableColCount),
                    TableHeadCell('Overdue', width: t.sizes.tableColOverdue),
                    TableHeadCell('Due', width: t.sizes.tableColDate),
                  ],
                ),
              ],
              for (final (i, r) in entries.indexed) ...[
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
/// 'Overview' or 'Home'.
String workspacePageLabel(WorkspacePage p) => switch (p) {
  WorkspacePage.tasks => 'Tasks',
  WorkspacePage.calendar => 'Calendar',
  WorkspacePage.overview => 'Overview',
  WorkspacePage.myWork => 'Home',
};

/// The glyph of workspace page [p], the one the rail entries use too.
IconData workspacePageIcon(WorkspacePage p) => switch (p) {
  WorkspacePage.tasks => FLucideIcons.listChecks,
  WorkspacePage.calendar => FLucideIcons.calendar,
  WorkspacePage.overview => workspaceOverviewIcon,
  WorkspacePage.myWork => FLucideIcons.house,
};

/// A workspace page's Overview | Tasks | Calendar switcher, placed by
/// [PageSwitcherRow]. A page the Space's collection cannot hold is not
/// offered.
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
    if (state.supportsTasks) WorkspacePage.tasks,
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
