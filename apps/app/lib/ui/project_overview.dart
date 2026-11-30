import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'activity_section.dart';
import '../state/app_state.dart';
import '../state/event_rules.dart';
import '../state/task_rules.dart';
import '../theme/tokens.dart';
import 'calendar_view.dart';
import 'events_panel.dart';
import 'home_board.dart';
import 'inbox_panel.dart';
import 'markdown_lite.dart';
import 'overflow_tip.dart';
import 'placeholder_card.dart';
import 'section_registry.dart' show projectViews;
import 'sections.dart' show NotesSection;
import 'segmented.dart';
import 'empty_state.dart';
import 'card_box.dart';
import 'comments_section.dart';
import 'note_inline.dart';
import 'parts.dart' show ParentCrumb;
import 'property/property_defs.dart';
import 'property/property_row.dart';
import 'section_card.dart';
import 'section_label.dart';
import 'count_badge.dart';
import 'page_layout.dart';
import 'theme.dart';

/// A project's page in the main area: a switcher across its views (Overview,
/// Board, Notes, Calendar) and, on Overview, a summary built from what
/// already exists (progress, coming up, recent). Everything new is a marked
/// placeholder: About, the details and milestones.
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
    final t = tokensOf(context);
    final clock = now ?? DateTime.now();
    final ix = state.projectIndex;
    final scopeUid = state.scopeUid;
    final projectUid = scopeUid == null
        ? null
        : ix.projectOf(scopeUid)?.uid ?? scopeUid;
    final tab = projectUid == null
        ? ProjectTab.overview
        : state.projectTab(projectUid);
    final counts = projectUid == null
        ? null
        : state.projectTaskCounts(projectUid, clock);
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
      ProjectTab.overview => _OverviewTab(
        state: state,
        clock: clock,
        counts: counts,
      ),
      // The tab bodies keep local state (scroll, filters): the outer key
      // changes with the project so nothing leaks from one project to the
      // next. The inner keys stay stable for tests and callers.
      ProjectTab.board => KeyedSubtree(
        key: ValueKey('proj-board-$projectUid'),
        child: KeyedSubtree(
          key: const Key('proj-board-tab'),
          child: _BoardTab(state: state),
        ),
      ),
      ProjectTab.notes => KeyedSubtree(
        key: ValueKey('proj-notes-$projectUid'),
        child: KeyedSubtree(
          key: const Key('proj-notes-tab'),
          child: NotesSection(state: state, onPick: () {}, scoped: true),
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

    // Wide: the tab pill sits in the page header row (beside the page
    // actions), so the page starts straight with its content; the phone keeps
    // the pill under the title.
    final narrow = narrowLayout(context);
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
        if (narrow) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(
              t.space.pagePaddingH,
              t.space.pagePaddingTop,
              t.space.pagePaddingH,
              0,
            ),
            child: ProjectTabSwitcher(state: state, projectUid: projectUid),
          ),
          SizedBox(height: t.space.rowGap),
        ],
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
    return Segmented<ProjectTab>(
      key: const Key('proj-tabs'),
      value: uid == null ? ProjectTab.overview : state.projectTab(uid),
      fullWidth: narrowLayout(context),
      iconsOnly: iconsOnly,
      onChanged: (v) {
        if (uid != null) state.setProjectTab(uid, v);
      },
      segments: [
        for (final v in projectViews)
          Segment<ProjectTab>(
            ProjectOverviewPage.tabOf(v.id),
            v.label,
            'proj-tab-${v.id}',
            icon: v.icon,
          ),
      ],
    );
  }
}

/// The Overview tab: About, Progress, Coming up, Details, Milestones, Recent.
/// Wide: two columns (the summary and what is coming up left, the details
/// right); narrow: one column in that order.
class _OverviewTab extends StatelessWidget {
  const _OverviewTab({
    required this.state,
    required this.clock,
    required this.counts,
  });
  final AppState state;
  final DateTime clock;
  final ({
    int total,
    int done,
    int open,
    int overdue,
    Map<String, int> byStatus,
  })?
  counts;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final open = state.openTasks(clock);
    final notes = state.notesInScope;
    final allTasks = state.scopedTasks;
    final events = state.scopedEvents;
    final about = _About(state: state, uid: state.scopeUid);
    final inboxItems = state.scopeUid == null
        ? const <InboxItem>[]
        : state.inboxOfProject(
            state.projectIndex.projectOf(state.scopeUid!)?.uid ??
                state.scopeUid!,
          );
    final inbox = inboxItems.isEmpty
        ? null
        : SectionCard(
            key: const Key('proj-inbox'),
            title: 'Inbox (${inboxItems.length})',
            children: [
              for (final i in inboxItems)
                InboxEntry(
                  state: state,
                  item: i,
                  now: clock,
                  prefix: 'proj-inbox',
                ),
            ],
          );
    final progress = _Progress(counts: counts);
    final comingUp = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.cardGap,
      children: [
        _Tasks(state: state, tasks: open, now: clock),
        _Upcoming(state: state, tasks: open, events: events, now: clock),
      ],
    );
    final details = _Details(state: state, uid: state.scopeUid, counts: counts);
    const milestones = PlaceholderCard(
      name: 'project-milestones',
      title: 'Milestones',
      willBe: 'Milestones are not built yet.',
    );
    final recent = _Recent(
      state: state,
      notes: notes,
      tasks: allTasks,
      events: events,
      now: clock,
    );
    return PageScroll(
      key: const Key('overview-page'),
      fab: true,
      child: LayoutBuilder(
        builder: (context, c) {
          final twoUp = c.maxWidth >= Tokens.stackBreakpoint;
          final summary = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: t.space.cardGap,
            children: [about, progress, comingUp, ?inbox],
          );
          final right = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: t.space.cardGap,
            children: [details, milestones, recent],
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: t.space.cardGap,
            children: [
              if (twoUp)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: t.space.cardGap,
                  children: [
                    Expanded(child: summary),
                    Expanded(child: right),
                  ],
                )
              else ...[
                about,
                progress,
                details,
                milestones,
                comingUp,
                ?inbox,
                recent,
              ],
              if (state.scopeUid case final id?)
                CommentsSection(state: state, uid: id),
              if (state.scopeUid case final id?)
                ActivitySection(state: state, uid: id, project: true),
            ],
          );
        },
      ),
    );
  }
}

/// Progress is real and derived: percent, done over total tasks, overdue, and
/// a bar by the fixed status set. The due-date line is the one placeholder.
class _Progress extends StatelessWidget {
  const _Progress({required this.counts});
  final ({
    int total,
    int done,
    int open,
    int overdue,
    Map<String, int> byStatus,
  })?
  counts;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final c = counts;
    final total = c?.total ?? 0;
    final done = c?.done ?? 0;
    final overdue = c?.overdue ?? 0;
    final percent = total == 0 ? 0 : (done * 100 / total).round();
    final by = c?.byStatus ?? const <String, int>{};
    const known = {'backlog', 'todo', 'doing', 'blocked', 'review', 'done'};
    final other = by.entries
        .where((e) => !known.contains(e.key))
        .fold(0, (a, e) => a + e.value);
    final segments = <(String, String, Color, int)>[
      ('backlog', 'Backlog', t.muted, by['backlog'] ?? 0),
      ('todo', 'To Do', t.statusTodo, (by['todo'] ?? 0) + other),
      (
        'doing',
        'In Progress',
        t.statusDoing,
        (by['doing'] ?? 0) + (by['blocked'] ?? 0),
      ),
      ('review', 'Review', t.muted, by['review'] ?? 0),
      ('done', 'Done', t.statusDone, by['done'] ?? 0),
    ];
    final muted = t.type.captionStyle.copyWith(color: t.muted);
    return SectionCard(
      key: const Key('proj-progress'),
      title: 'Progress',
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '$percent%',
              key: const Key('proj-percent'),
              style: t.type.titleStyle,
            ),
            SizedBox(width: t.space.inlineGap),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(bottom: t.space.xxs),
                child: Text(
                  '$done of $total tasks done',
                  key: const Key('proj-done-line'),
                  style: muted,
                ),
              ),
            ),
          ],
        ),
        if (overdue > 0)
          Align(
            alignment: Alignment.centerLeft,
            child: CountBadge(
              overdue,
              key: const Key('proj-overdue-badge'),
              tone: BadgeTone.danger,
              text: '$overdue overdue',
            ),
          ),
        SizedBox(height: t.space.rowGap),
        ClipRRect(
          borderRadius: BorderRadius.circular(t.radii.small),
          child: Row(
            children: [
              for (final s in segments)
                if (s.$4 > 0)
                  Expanded(
                    flex: s.$4,
                    child: Container(
                      key: Key('proj-bar-${s.$1}'),
                      height: t.sizes.progressBar,
                      color: s.$3,
                    ),
                  ),
            ],
          ),
        ),
        SizedBox(height: t.space.rowGap),
        Wrap(
          spacing: t.space.inlineGap,
          runSpacing: t.space.inlineGapTight,
          children: [
            for (final s in segments)
              if (s.$4 > 0)
                Text(
                  '${s.$2} ${s.$4}',
                  key: Key('proj-count-${s.$1}'),
                  style: muted,
                ),
          ],
        ),
        SizedBox(height: t.space.rowGap),
        Text(
          'Days until due needs a project due date.',
          key: const Key('proj-placeholder-due'),
          style: muted,
        ),
      ],
    );
  }
}

/// The project's About: the note's own text, edited in place.
class _About extends StatelessWidget {
  const _About({required this.state, required this.uid});
  final AppState state;
  final String? uid;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final id = uid;
    if (id == null) return const SizedBox.shrink();
    return Column(
      key: const Key('project-about'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.rowGap,
      children: [
        SectionLabel('About'),
        if (!state.editable)
          Text(
            noteInlineValue(state, id),
            key: const Key('project-about-text'),
            style: t.type.bodyStyle,
          )
        else
          NoteInlineText(
            key: const Key('edit-project-about'),
            state: state,
            uid: id,
            multiline: true,
            placeholder: 'Describe the project…',
            textKey: const Key('project-about-text'),
            preview: MarkdownLite.new,
          ),
      ],
    );
  }
}

/// The project's details: Status is derived from its tasks, and the rest are
/// header fields of the project note, edited in place.
class _Details extends StatelessWidget {
  const _Details({
    required this.state,
    required this.uid,
    required this.counts,
  });
  final AppState state;
  final String? uid;
  final ({
    int total,
    int done,
    int open,
    int overdue,
    Map<String, int> byStatus,
  })?
  counts;

  /// The note fields the rows edit, in row order.
  static const fields = ['lead', 'team', 'start', 'due', 'members'];

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final total = counts?.total ?? 0;
    final done = counts?.done ?? 0;
    final status = total == 0
        ? 'No tasks yet'
        : done == total
        ? 'Done'
        : done == 0
        ? 'Not started'
        : 'In progress';
    final id = uid;
    Widget row(String key, String label, Widget value) => PropertyRow(
      key: Key('proj-detail-row-$key'),
      icon: switch (key) {
        'status' => Props.status.icon,
        'lead' => FLucideIcons.circleUser,
        'team' => FLucideIcons.command,
        'start' => Props.start.icon,
        'due' => Props.due.icon,
        _ => FLucideIcons.fileText,
      },
      label: label,
      value: value,
    );
    return Column(
      key: const Key('proj-details'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.rowGap,
      children: [
        const SectionLabel('Details'),
        PropertySection(
          rows: [
            row(
              'status',
              'Status',
              Text(
                status,
                key: const Key('proj-detail-status'),
                style: t.type.bodyStyle,
              ),
            ),
            for (final f in fields)
              row(
                f,
                '${f[0].toUpperCase()}${f.substring(1)}',
                id == null || !state.editable
                    ? Text(
                        noteInlineValue(state, id ?? '', field: f),
                        key: Key('proj-detail-$f'),
                        style: t.type.bodyStyle,
                      )
                    : NoteInlineText(
                        key: Key('edit-proj-detail-$f'),
                        state: state,
                        uid: id,
                        field: f,
                        placeholder: '—',
                        textKey: Key('proj-detail-$f'),
                      ),
              ),
          ],
        ),
      ],
    );
  }
}

/// The project Board tab: the unified board, with its keyboard rows
/// published like Home's board used to.
class _BoardTab extends StatelessWidget {
  const _BoardTab({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      publishBoardNav(state);
      state.nav.homeStacked = false;
      state.nav.homeColumns = const [];
      return HomeBoard(state: state);
    },
  );
}

/// One number for [StatTiles]: [id] is used in its keys.
class StatTileData {
  const StatTileData(this.id, this.label, this.value, {this.onPress});
  final String id, label;
  final int value;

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
  });
  final List<StatTileData> stats;
  final String keyPrefix;
  final Key? tilesKey;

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
          spacing: t.space.inlineGap,
          children: [
            for (final s in pair)
              Expanded(child: _Tile(keyPrefix, s, fill: true)),
            for (var i = pair.length; i < perRow && stats.length > perRow; i++)
              const Expanded(child: SizedBox.shrink()),
          ],
        ),
      );
      return Column(
        key: tilesKey,
        spacing: t.space.rowGap,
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
    return Wrap(
      key: tilesKey,
      spacing: t.space.inlineGap,
      runSpacing: t.space.inlineGap,
      children: [for (final s in stats) _Tile(keyPrefix, s)],
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.keyPrefix, this.stat, {this.fill = false});
  final String keyPrefix;
  final StatTileData stat;

  /// Fills the width it is given (the phone's single row).
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final id = stat.id;
    final card = CardBox(
      key: Key('$keyPrefix-$id'),
      constraints: fill ? null : BoxConstraints(minWidth: t.sizes.tileMin),
      padding: EdgeInsets.symmetric(
        horizontal: t.space.md,
        vertical: t.space.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${stat.value}',
            key: Key('$keyPrefix-$id-value'),
            style: t.type.titleStyle,
          ),
          Text(
            stat.label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.type.captionStyle.copyWith(color: t.muted),
          ),
        ],
      ),
    );
    final go = stat.onPress;
    if (go == null) return card;
    return FTappable(
      key: Key('$keyPrefix-$id-go'),
      behavior: HitTestBehavior.opaque,
      semanticsLabel: stat.label,
      onPress: go,
      // Filling: the card takes the row's height (content stays at the top).
      child: fill ? SizedBox.expand(child: card) : card,
    );
  }
}

/// One block: a small capitalised heading, then a body (or its empty state).
class _Block extends StatelessWidget {
  const _Block({
    required this.id,
    required this.title,
    required this.empty,
    required this.children,
    this.emptyKey,
  });
  final String id, title;

  /// The line shown when [children] is empty.
  final String empty;
  final String? emptyKey;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Column(
      key: Key('overview-$id'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.only(bottom: t.space.rowGap),
          child: Text(
            title.toUpperCase(),
            style: t.type.labelStyle.copyWith(color: t.muted),
          ),
        ),
        if (children.isEmpty)
          EmptyState(empty, key: emptyKey == null ? null : Key(emptyKey!))
        else
          ...children,
      ],
    );
  }
}

/// A plain row: an icon, the title, a quiet second line; a tap opens it.
class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.icon,
    required this.title,
    this.note,
    required this.onPress,
  });
  final IconData icon;
  final String title;
  final String? note;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return FTappable(
      onPress: onPress,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: t.space.xs,
          vertical: t.space.sm,
        ),
        child: Row(
          children: [
            Icon(icon, size: t.icons.md, color: t.muted),
            SizedBox(width: t.space.inlineGap),
            Expanded(
              child: OverflowTip(
                title.isEmpty ? 'Untitled' : title,
                style: t.type.bodyStyle,
              ),
            ),
            if (note != null) ...[
              SizedBox(width: t.space.inlineGap),
              Text(note!, style: t.type.captionStyle.copyWith(color: t.muted)),
            ],
          ],
        ),
      ),
    );
  }
}

/// The project's open tasks, soonest due first (the order [AppState.openTasks]
/// keeps); the first few here, the rest through the Tasks section.
class _Tasks extends StatelessWidget {
  const _Tasks({required this.state, required this.tasks, required this.now});
  final AppState state;
  final List<Task> tasks;
  final DateTime now;

  static const limit = 8;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final today = wallDay(wallNow(now));
    String when(Task k) {
      final day = taskDueDay(k);
      if (day == null) return '';
      final d = day.difference(today).inDays;
      if (isTaskOverdue(k, now)) return 'Overdue';
      return d == 0
          ? 'Today'
          : d == 1
          ? 'Tomorrow'
          : dayLabel(day);
    }

    return _Block(
      id: 'tasks',
      title: 'Tasks',
      empty: 'No open tasks',
      emptyKey: 'overview-tasks-empty',
      children: [
        for (final k in tasks.take(limit))
          _Row(
            key: Key('overview-task-${k.uid}'),
            icon: FLucideIcons.listChecks,
            title: k.summary,
            note: when(k),
            onPress: () => state.clickTask(k.uid),
          ),
        if (tasks.length > limit)
          Padding(
            padding: EdgeInsets.only(top: t.space.rowGap),
            child: FTappable(
              key: const Key('overview-tasks-more'),
              onPress: () {
                final p = state.mainProjectUid;
                if (p != null) state.setProjectTab(p, ProjectTab.board);
              },
              builder: (_, _, _) => Text(
                '+${tasks.length - limit} more on the Board',
                style: t.type.captionStyle.copyWith(color: t.muted),
              ),
            ),
          ),
      ],
    );
  }
}

/// Today, Tomorrow and This week: the agenda's own rows for the project's
/// events and for its tasks with a due date, grouped with [upcomingGroups].
/// The Calendar's tag filters do not narrow the Overview.
class _Upcoming extends StatelessWidget {
  const _Upcoming({
    required this.state,
    required this.tasks,
    required this.events,
    required this.now,
  });
  final AppState state;

  /// The project's open tasks and events; the Calendar's tag filter is not
  /// the Overview's business.
  final List<Task> tasks;
  final List<Event> events;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final groups = upcomingGroups(events, now, 7);
    final today0 = wallDay(wallNow(now));
    final tasks = <String, List<Task>>{'today': [], 'tomorrow': [], 'week': []};
    for (final k in this.tasks) {
      final day = taskDueDay(k);
      if (day == null) continue;
      final d = day.difference(today0).inDays;
      if (d < 0) continue;
      final id = d == 0
          ? 'today'
          : d == 1
          ? 'tomorrow'
          : d < 7
          ? 'week'
          : null;
      if (id != null) tasks[id]!.add(k);
    }
    final children = <Widget>[];
    for (final g in groups) {
      final rows = <Widget>[];
      for (final o in g.items) {
        rows.add(EventRow(state: state, occurrence: o, showDay: true));
      }
      for (final k in tasks[g.id] ?? const <Task>[]) {
        rows.add(TaskDueRow(state: state, task: k, showDay: true));
      }
      if (rows.isEmpty) continue;
      children.add(
        Padding(
          padding: EdgeInsets.only(top: children.isEmpty ? 0 : t.space.rowGap),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                g.label,
                style: t.type.captionStyle.copyWith(color: t.muted),
              ),
              ...rows,
            ],
          ),
        ),
      );
    }
    return _Block(
      id: 'upcoming',
      title: 'Upcoming',
      empty: 'Nothing coming up',
      emptyKey: 'overview-upcoming-empty',
      children: children,
    );
  }
}

/// The most recently changed notes, tasks and events of the project, newest
/// first; who changed them is not kept.
class _Recent extends StatelessWidget {
  const _Recent({
    required this.state,
    required this.notes,
    required this.tasks,
    required this.events,
    required this.now,
  });
  final AppState state;
  final List<Note> notes;
  final List<Task> tasks;
  final List<Event> events;
  final DateTime now;

  static const limit = 6;

  @override
  Widget build(BuildContext context) {
    final items = <({String uid, String title, IconData icon, DateTime at})>[
      for (final n in notes)
        (
          uid: n.uid,
          title: n.summary,
          icon: FLucideIcons.fileText,
          at: n.lastModified ?? n.dtstamp,
        ),
      for (final k in tasks)
        (
          uid: k.uid,
          title: k.summary,
          icon: FLucideIcons.listChecks,
          at: k.lastModified ?? k.dtstamp,
        ),
      for (final e in events)
        (
          uid: e.uid,
          title: e.summary,
          icon: FLucideIcons.calendar,
          at: e.lastModified ?? e.dtstamp,
        ),
    ]..sort((a, b) => b.at.compareTo(a.at));
    final today = wallDay(wallNow(now));
    return _Block(
      id: 'recent',
      title: 'Recent activity',
      empty: 'Nothing changed yet',
      emptyKey: 'overview-recent-empty',
      children: [
        for (final i in items.take(limit))
          _Row(
            key: Key('overview-recent-${i.uid}'),
            icon: i.icon,
            title: i.title,
            note: dayLabel(wallDay(wallNow(i.at)), today),
            onPress: () => state.clickNote(i.uid),
          ),
      ],
    );
  }
}
