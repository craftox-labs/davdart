import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';

import 'page_header.dart' show PageSwitcherRow;

import 'package:forui/forui.dart';

import 'about_card.dart';
import 'activity_section.dart' show showHistoryDialog;
import 'card_link.dart';
import 'details_card.dart';
import '../state/app_state.dart';
import '../state/event_rules.dart';
import '../state/portfolio_rules.dart';
import '../state/project_status.dart';
import '../state/workspace_stats.dart';
import 'calendar_view.dart';
import 'grid.dart';
import 'home_board.dart';
import 'notes_list_page.dart';
import 'card_box.dart';
import 'comments_section.dart' show showCommentDialog;
import 'note_inline.dart' show noteInlineValue;
import 'parts.dart' show ItemRow, ParentCrumb;
import 'property/property_defs.dart';
import 'section_card.dart' show CardHeader, tilePadding;
import 'page_layout.dart';
import 'status_breakdown_card.dart';
import 'status_update_card.dart';
import 'recent_activity_card.dart';
import 'progress_bar.dart';
import 'chips.dart' show HealthPill, StatusPill;
import 'tasks_view.dart';
import '../state/task_list_rules.dart' show TasksScope;
import 'upcoming_card.dart';
import 'theme.dart';
import 'view_switcher.dart';

/// A project's page in the main area: a switcher across its views (Overview,
/// Board, Notes, Calendar) and, on Overview, a self-contained summary of the
/// project built on the shared dashboard cards.
///
/// The page needs a real project in scope; [AppState.section] is
/// [Section.overview] for every tab, so the switcher never changes the side
/// panel. Board is the unified board (already scoped by [AppState.scopeUid]);
/// Notes and Calendar reuse the panels' scoped lists.
class ProjectOverviewPage extends StatelessWidget {
  const ProjectOverviewPage({super.key, required this.state, this.now});
  final AppState state;

  /// Clock override for tests.
  final DateTime? now;

  static ProjectTab tabOf(String viewId) => switch (viewId) {
    'board' => ProjectTab.board,
    'tasks' => ProjectTab.tasks,
    'notes' => ProjectTab.notes,
    'events' => ProjectTab.calendar,
    _ => ProjectTab.overview,
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final clock = now ?? DateTime.now();
    final ix = state.projectIndex;
    final scopeUid = state.scopeUid;
    final projectUid = scopeUid == null
        ? null
        : ix.projectOf(scopeUid)?.uid ?? scopeUid;
    final tab = projectUid == null
        ? ProjectTab.overview
        : state.projectTab(projectUid);
    // Inside a folder of the project (the Notes tree drilled into one) the
    // page keeps the way back up: the item pages' own crumb, to the folder's
    // parent (the project itself one level down).
    final scopeParent = scopeUid == null || projectUid == null
        ? null
        : scopeUid == projectUid
        ? null
        : state.tree.find(scopeUid)?.parent?.note;
    final scopeParentTitle = scopeParent == null
        ? null
        : scopeParent.summary.isEmpty
        ? 'Untitled'
        : scopeParent.summary;

    Widget tabBody() => switch (tab) {
      // Keyed by project like the other tabs: the About editor, the Details
      // drafts and the comment thread's Show all never carry over.
      ProjectTab.overview => KeyedSubtree(
        key: ValueKey('proj-overview-$projectUid'),
        child: _OverviewTab(state: state, clock: clock),
      ),
      // The tab bodies keep local state (scroll, filters): the outer key
      // changes with the project so nothing leaks from one project to the
      // next. The inner keys stay stable for tests and callers.
      ProjectTab.board => KeyedSubtree(
        key: ValueKey('proj-board-$projectUid'),
        child: KeyedSubtree(
          key: const Key('proj-board-tab'),
          child: BoardViewBody(state: state),
        ),
      ),
      ProjectTab.tasks => KeyedSubtree(
        key: ValueKey('proj-tasks-$projectUid'),
        child: KeyedSubtree(
          key: const Key('proj-tasks-tab'),
          child: TasksView(
            state: state,
            scope: TasksScope.project,
            projectUid: projectUid!,
            now: now,
          ),
        ),
      ),
      ProjectTab.notes => KeyedSubtree(
        key: ValueKey('proj-notes-$projectUid'),
        child: KeyedSubtree(
          key: const Key('proj-notes-tab'),
          child: NotesViewBody(state: state),
        ),
      ),
      ProjectTab.calendar => KeyedSubtree(
        key: ValueKey('proj-calendar-$projectUid'),
        child: KeyedSubtree(
          key: const Key('proj-calendar-tab'),
          child: CalendarView(state: state, scoped: true),
        ),
      ),
    };

    return Column(
      key: const Key('proj-page'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tab == ProjectTab.notes && scopeParent != null)
          ParentCrumb(
            fullWidth: true,
            label: scopeParentTitle!,
            onOpen: () => state.openFolder(scopeParent.uid),
          ),
        // Phone: the pill under the title; wide: centred in the header row.
        if (narrowLayout(context))
          PageSwitcherRow(
            child: ProjectTabSwitcher(state: state, projectUid: projectUid),
          ),
        Expanded(child: tabBody()),
      ],
    );
  }
}

/// A project page's Overview | Board | Notes | Calendar switcher: a pill in
/// the page header row on the wide layout (beside the page actions) and under
/// the title on the phone.
class ProjectTabSwitcher extends StatelessWidget {
  const ProjectTabSwitcher({
    super.key,
    required this.state,
    required this.projectUid,
    this.iconsOnly = false,
  });
  final AppState state;

  /// The project whose page this is (null: no project in scope).
  final String? projectUid;
  final bool iconsOnly;

  @override
  Widget build(BuildContext context) {
    final uid = projectUid;
    return PageViewSwitcher<ProjectTab>(
      value: uid == null ? ProjectTab.overview : state.projectTab(uid),
      onChanged: (v) {
        if (uid != null) state.setProjectTab(uid, v);
      },
      viewOf: ProjectOverviewPage.tabOf,
      keyPrefix: 'proj',
      fullWidth: narrowLayout(context),
      iconsOnly: iconsOnly,
    );
  }
}

/// The Overview tab, self-contained and on the workspace Overview's shared
/// cards, scoped to the project (its tasks, status notes and events, sub-folders
/// included): the stat tiles, About, Tasks by status, Upcoming and Comments in
/// 7 columns, Details and Recent in 5. Below the grid breakpoint all stack in
/// that order.
class _OverviewTab extends StatelessWidget {
  const _OverviewTab({required this.state, required this.clock});
  final AppState state;
  final DateTime clock;

  /// The project's own numbers: [WorkspaceStats] over just its items, with no
  /// project rows (so Upcoming does not repeat the project's name per row).
  WorkspaceStats _stats(String? project) {
    final ix = state.projectIndex;
    final p = project;
    return WorkspaceStats.compute(
      projects: const [],
      tasks: [
        for (final k in state.tasks)
          if (p != null && state.taskIsUnder(k, p)) k,
      ],
      notes: [
        for (final n in state.notes)
          if (p != null && ix.projectOf(n.uid)?.uid == p) n,
      ],
      events: [
        for (final e in state.events)
          if (p != null && state.eventIsUnder(e, p)) e,
      ],
      projectOf: (_) => null,
      now: clock,
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final uid = state.scopeUid;
    final project = uid == null
        ? null
        : state.projectIndex.projectOf(uid)?.uid ?? uid;
    final s = _stats(project);
    final notes = state.notesInScope;
    final allTasks = state.scopedTasks;
    final events = state.scopedEvents;
    final about = uid == null
        ? const SizedBox.shrink()
        : AboutCard(
            keyPrefix: 'project-about',
            text: noteInlineValue(state, uid),
            editable: state.editable,
            onSave: (text) async {
              if (!await state.setNoteText(uid, text)) {
                state.reportNotSaved(state.error ?? 'could not save');
              }
            },
          );
    final items = workItems(
      [
        for (final k in state.tasks)
          if (project != null && state.taskIsUnder(k, project)) k,
      ],
      [
        for (final n in state.notes)
          if (project != null &&
              state.projectIndex.projectOf(n.uid)?.uid == project)
            n,
      ],
    );
    final cards = cardsByStatus(items);
    final cardTotal = cards.values.fold(0, (a, b) => a + b);
    final updates = project == null
        ? const <Note>[]
        : updatesOf(project, state.updateNotes);
    final latest = updates.isEmpty ? null : updates.first;
    final missing = updateMissing(latest, clock, hasOpenWork: s.taskOpen > 0);
    final header = DetailsCard(
      state: state,
      uid: uid,
      keyPrefix: 'proj-detail',
      title: 'Project',
      now: clock,
      rows: [
        DetailSpec.widget(
          'status',
          'Status',
          Props.status.icon,
          Align(
            alignment: Alignment.centerLeft,
            child: StatusPill(
              ProjectStatus.of(total: s.taskTotal, finished: s.taskDone),
              key: const Key('proj-detail-status'),
            ),
          ),
        ),
        DetailSpec.widget(
          'health',
          'Health',
          FLucideIcons.heartPulse,
          Align(
            alignment: Alignment.centerLeft,
            child: HealthPill(
              latest == null ? null : healthOf(latest),
              key: const Key('proj-detail-health'),
            ),
          ),
        ),
        DetailSpec.date('start', 'Start', Props.start.icon, 'start'),
        DetailSpec.date('due', 'Due', Props.due.icon, 'due'),
        DetailSpec.widget(
          'progress',
          'Cards',
          FLucideIcons.listChecks,
          Row(
            spacing: t.space.inlineGap,
            children: [
              Expanded(
                child: ProjectProgressBar(
                  cardTotal == 0 ? 0 : (cards['done'] ?? 0) / cardTotal,
                  key: const Key('proj-detail-bar'),
                ),
              ),
              Text(
                cardTotal == 0 ? '—' : '${cards['done'] ?? 0}/$cardTotal',
                key: const Key('proj-detail-cards'),
                style: t.type.captionStyle.copyWith(color: t.muted),
              ),
            ],
          ),
        ),
      ],
    );
    final updateCard = uid == null
        ? const SizedBox.shrink()
        : StatusUpdateCard(
            state: state,
            projectUid: uid,
            now: clock,
            missing: missing,
          );
    final boardProgress = StatusBreakdownCard(
      keyPrefix: 'proj',
      title: 'Board progress',
      byStatus: cards,
      total: cardTotal,
      empty: 'No cards yet',
    );
    final upcoming = UpcomingCard(
      keyPrefix: 'overview-upcoming',
      items: s.upcoming,
      now: clock,
      onOpen: (i) =>
          i.isEvent ? state.clickEvent(i.uid) : state.clickTask(i.uid),
    );
    final recent = _Recent(
      state: state,
      project: project,
      notes: notes,
      tasks: allTasks,
      events: events,
      now: clock,
    );
    // The workspace Overview's grid: 7 columns beside 5, stacked below the
    // grid breakpoint, one card gap everywhere. Narrow order: header, About,
    // Status update, Board progress, Upcoming, Activity.
    return PageScroll(
      key: const Key('overview-page'),
      fab: true,
      child: Grid12(
        cells: [
          GridCell(
            span: 7,
            child: CardStack(
              children: [header, about, updateCard, boardProgress],
            ),
          ),
          GridCell(
            span: 5,
            minWidth: t.sizes.sideColumnMin,
            child: CardStack(children: [upcoming, recent]),
          ),
        ],
      ),
    );
  }
}

/// The Board body of a project page or Home's workspace view: the unified
/// board, with its keyboard rows published, and no Home overview grid.
class BoardViewBody extends StatelessWidget {
  const BoardViewBody({
    super.key,
    required this.state,
    this.wholeSpace = false,
  });
  final AppState state;

  /// Home's workspace Board ignores the folder scope; a project's Board
  /// keeps the open project.
  final bool wholeSpace;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      publishBoardNav(state, wholeSpace: wholeSpace);
      state.nav.homeStacked = false;
      state.nav.homeColumns = const [];
      return HomeBoard(state: state, wholeSpace: wholeSpace);
    },
  );
}

/// The Notes body of a project page or Home's workspace view: the shared
/// [NotesListPage], scoped to the open project (or folder) or to the whole
/// Space.
class NotesViewBody extends StatelessWidget {
  const NotesViewBody({super.key, required this.state, this.workspace = false});
  final AppState state;
  final bool workspace;

  @override
  Widget build(BuildContext context) => NotesListPage(
    key: ValueKey('notes-list-${workspace ? '' : state.scopeUid}'),
    state: state,
    scope: workspace || state.scopeUid == null
        ? const NotesScope.workspace()
        : NotesScope.folder(state.scopeUid!),
  );
}

/// One number for [StatTiles]: [id] is used in its keys.
class StatTileData {
  const StatTileData(
    this.id,
    this.label,
    this.value, {
    this.onPress,
    this.valueText,
    this.caption,
  });
  final String id, label;
  final int value;

  /// Shown instead of [value] (a percent, say); [value] still names the figure.
  final String? valueText;

  /// A muted line under the label ('3 completed').
  final String? caption;

  /// Where a press on the tile goes (its section); null is a plain figure.
  final VoidCallback? onPress;
}

/// The metric tiles shared by the project Overview and Home: a row on a wide
/// card, wrapped on a phone. [keyPrefix] keeps each page's keys distinct
/// (`overview-tile-<id>`, `home-tile-<id>`).
class StatTiles extends StatelessWidget {
  const StatTiles({
    super.key,
    required this.stats,
    this.keyPrefix = 'overview-tile',
    this.tilesKey,
    this.spread = false,
  });
  final List<StatTileData> stats;
  final String keyPrefix;
  final Key? tilesKey;

  /// Large tiles that share the full width equally (the workspace Overview's
  /// strip); the phone's grid is the same either way.
  final bool spread;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    // Phone: all the tiles share one row, equal width.
    if (narrowLayout(context)) {
      // Up to three tiles share one row; four sit two by two. Equal height,
      // content at the top.
      final perRow = stats.length <= 3 ? 3 : 2;
      Widget row(List<StatTileData> pair) => IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: t.space.cardGap,
          children: [
            for (final s in pair)
              Expanded(
                child: _Tile(
                  keyPrefix,
                  s,
                  fill: true,
                  large: spread,
                  expand: true,
                ),
              ),
            for (var i = pair.length; i < perRow && stats.length > perRow; i++)
              const Expanded(child: SizedBox.shrink()),
          ],
        ),
      );
      return Column(
        key: tilesKey,
        spacing: t.space.cardGap,
        children: [
          for (var i = 0; i < stats.length; i += perRow)
            row(
              stats.sublist(
                i,
                i + perRow > stats.length ? stats.length : i + perRow,
              ),
            ),
        ],
      );
    }
    if (spread) {
      // Equal tiles on the grid: 12 / n columns each (n divides 12).
      assert(12 % stats.length == 0, 'spread tiles need 1, 2, 3, 4, 6 or 12');
      final span = 12 ~/ stats.length;
      return KeyedSubtree(
        key: tilesKey,
        child: Grid12(
          collapse: false,
          cells: [
            for (final s in stats)
              GridCell(
                span: span,
                child: _Tile(keyPrefix, s, fill: true, large: true),
              ),
          ],
        ),
      );
    }
    return Wrap(
      key: tilesKey,
      spacing: t.space.cardGap,
      runSpacing: t.space.cardGap,
      children: [for (final s in stats) _Tile(keyPrefix, s)],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(
    this.keyPrefix,
    this.stat, {
    this.fill = false,
    this.large = false,
    this.expand = false,
  });
  final String keyPrefix;
  final StatTileData stat;

  /// Taller, with the figure in the display size.
  final bool large;

  /// Fills the width it is given (the phone's single row).
  final bool fill;

  /// Also fills the height it is given (needs a bounded height).
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final id = stat.id;
    Widget card({bool lit = false}) => CardBox(
      key: Key('$keyPrefix-$id'),
      constraints: fill ? null : BoxConstraints(minWidth: t.sizes.tileMin),
      padding: tilePadding(context),
      // Hover or keyboard focus on a pressable tile: the accent border.
      selected: lit,
      child: _body(context),
    );
    final go = stat.onPress;
    if (go == null) return card();
    return FTappable(
      key: Key('$keyPrefix-$id-go'),
      behavior: HitTestBehavior.opaque,
      semanticsLabel: 'Open ${stat.label}',
      onPress: go,
      builder: (context, states, _) {
        final c = card(
          lit:
              states.contains(FTappableVariant.hovered) ||
              states.contains(FTappableVariant.focused),
        );
        // Expanding: the card takes the row's height (its content stays at
        // the top). Only where the height is bounded (the phone's
        // equal-height row), not in a Grid12 cell, which measures without a
        // height.
        return expand ? SizedBox.expand(child: c) : c;
      },
    );
  }

  /// The tile's content, compact and top-aligned: the title, then the figure,
  /// then the caption (only where the tile has one), each one
  /// [SpaceTokens.rowGap] below the line above it.
  ///
  /// A grid row stretches its cells with a *least* height (see `Grid12`), not
  /// a tight one, so a [Column] that sizes to its content sits at the top of
  /// the cell and any extra height the row gives lands at the tile's bottom,
  /// never between the title and the figure.
  ///
  /// The one gap for both steps keeps a row's figures on the same line without
  /// reserving a caption line: the title-to-figure gap is the same in every
  /// tile.
  Widget _body(BuildContext context) {
    final t = tokensOf(context);
    final id = stat.id;
    final caption = stat.caption;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // The same header as every card (CardHeader), then the figure.
        CardHeader(stat.label, key: Key('$keyPrefix-$id-title'), tall: false),
        SizedBox(height: t.space.tileGap),
        Text(
          stat.valueText ?? '${stat.value}',
          key: Key('$keyPrefix-$id-value'),
          style: large ? t.type.displayStyle : t.type.titleStyle,
        ),
        if (caption != null) ...[
          SizedBox(height: t.space.tileGap),
          Text(
            caption,
            key: Key('$keyPrefix-$id-caption'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.type.captionStyle.copyWith(color: t.muted),
          ),
        ],
      ],
    );
  }
}

/// What changed in the project, newest first, as one feed: its activity log
/// (who did it, what, when), the project's comments, and items with no log
/// entry (older data) by their last-modified time, so the card is never
/// emptier than the plain modified list was. Built on the shared
/// [RecentActivityCard]; the header's History opens the full dialog and
/// Comment writes a project comment.
class _Recent extends StatelessWidget {
  const _Recent({
    required this.state,
    required this.project,
    required this.notes,
    required this.tasks,
    required this.events,
    required this.now,
  });
  final AppState state;
  final String? project;
  final List<Note> notes;
  final List<Task> tasks;
  final List<Event> events;
  final DateTime now;

  static const limit = 6;

  @override
  Widget build(BuildContext context) {
    final p = project;
    // Every entry, so an item is known to have activity however old it is.
    final all = p == null
        ? const <ActivityEntry>[]
        : state.activityUnder(p, limit: 1 << 20);
    final logged = {for (final e in all) e.uid, for (final e in all) ...e.uids};
    final today = wallDay(wallNow(now));
    final extras = <RecentExtra>[];
    void fallback(String uid, String title, IconData icon, DateTime at) {
      if (logged.contains(uid)) return;
      extras.add((
        at: at,
        row: ItemRow(
          key: Key('overview-recent-$uid'),
          icon: icon,
          title: title,
          note: dayLabel(wallDay(wallNow(at)), today),
          onPress: () => state.clickNote(uid),
        ),
      ));
    }

    for (final n in notes) {
      fallback(
        n.uid,
        n.summary,
        FLucideIcons.fileText,
        n.lastModified ?? n.dtstamp,
      );
    }
    for (final k in tasks) {
      fallback(
        k.uid,
        k.summary,
        FLucideIcons.listChecks,
        k.lastModified ?? k.dtstamp,
      );
    }
    for (final e in events) {
      fallback(
        e.uid,
        e.summary,
        FLucideIcons.calendar,
        e.lastModified ?? e.dtstamp,
      );
    }
    if (p != null) {
      for (final c in state.commentsFor(p)) {
        final at = c.created ?? c.modified ?? DateTime.utc(1970);
        extras.add((
          at: at,
          row: ItemRow(
            key: Key('overview-recent-comment-${c.uid}'),
            icon: FLucideIcons.messageSquare,
            title: '${c.author.isEmpty ? 'Someone' : c.author}: ${c.body}',
            note: relativeTime(at.toLocal(), now),
            onPress: () => state.clickNote(p),
          ),
        ));
      }
    }
    return RecentActivityCard(
      keyPrefix: 'overview-recent',
      state: state,
      entries: all,
      extras: extras,
      now: now,
      limit: limit,
      action: p == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              spacing: tokensOf(context).space.cardGap,
              children: [
                if (state.editable)
                  CardLink(
                    key: const Key('overview-recent-comment'),
                    label: 'Comment',
                    onPress: () => showCommentDialog(
                      context,
                      state,
                      p,
                      state.findItem(p) is Note
                          ? (state.findItem(p) as Note).summary
                          : '',
                    ),
                  ),
                CardLink(
                  key: const Key('overview-recent-history'),
                  label: 'History',
                  onPress: () => showHistoryDialog(context, state, p),
                ),
              ],
            ),
    );
  }
}
