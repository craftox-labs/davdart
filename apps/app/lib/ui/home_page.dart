import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart';
import '../state/key_nav.dart';
import '../state/task_rules.dart';
import '../theme/tokens.dart';
import 'calendar_view.dart';
import 'events_panel.dart';
import 'key_nav_ui.dart';
import 'overflow_tip.dart';
import 'parts.dart';
import 'project_overview.dart';
import 'inbox_panel.dart';
import 'page_layout.dart';
import 'empty_state.dart';
import 'section_card.dart';
import 'theme.dart';
import 'view_switcher.dart';

/// Home's view id to its enum: Events is the Calendar view, as on a project
/// page. The labels and icons come from the shared [PageViewSwitcher].
HomeView homeViewOf(String viewId) => switch (viewId) {
  'board' => HomeView.board,
  'events' => HomeView.calendar,
  'notes' => HomeView.notes,
  _ => HomeView.overview,
};

/// Home's four-view switcher: a pill in the page header row on the wide
/// layout (beside the page actions) and under the title on the phone.
class HomeViewSwitcher extends StatelessWidget {
  const HomeViewSwitcher({
    super.key,
    required this.state,
    this.fullWidth = false,
    this.iconsOnly = false,
  });
  final AppState state;
  final bool fullWidth;
  final bool iconsOnly;

  @override
  Widget build(BuildContext context) => PageViewSwitcher<HomeView>(
    value: state.homeView,
    onChanged: state.setHomeView,
    viewOf: homeViewOf,
    keyPrefix: 'home',
    fullWidth: fullWidth,
    iconsOnly: iconsOnly,
  );
}

/// Home: the individual's page, scoped to the open Space and ignoring the
/// project scope. It summarises what concerns the user (the Space's numbers,
/// its projects, their own loose tasks, calendar and recent items); project
/// content stays in the project's own views.
///
/// Everything here is derived from what already exists. The personal lists
/// pass through [AppState.isMine], the single future multi-user seam, and
/// leave out anything inside the Projects container (see
/// [AppState.inProjectsLayer]).
class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.state, this.now});
  final AppState state;

  /// Clock override for tests.
  final DateTime? now;

  /// How many rows a preview shows before 'See all'.
  static const preview = 5;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final t = tokensOf(context);
    final clock = now ?? DateTime.now();
    final ix = state.projectIndex;
    final navRows = <NavEntry>[];

    /// A row that is also one row of Home's keyboard grid.
    Widget row(
      String id,
      String? uid,
      String block,
      Future<void> Function(OpenMode? mode)? open,
      Widget child,
    ) {
      navRows.add(NavEntry(id, uid: uid, block: block, open: open));
      return NavRow(
        key: Key(id),
        nav: state.nav,
        list: KeyNav.homeList,
        id: id,
        child: child,
      );
    }

    // --- Space metrics (the whole Space, whatever the project scope) ---
    // The tiles go to the section that lists them; Projects opens the
    // Projects panel (Home has no projects card of its own).
    final open = state.personalOpenTasks(clock);
    // Each tile opens Tasks with the group it counted expanded.
    void toTasks(Set<String> groups) => state.guarded(() {
      state.openFolder(null);
      state.focusTaskGroups(groups);
      state.openPanel(Section.tasks);
      if (!state.narrow) state.setSidebarCollapsed(false);
    });
    final tiles = StatTiles(
      keyPrefix: 'home-tile',
      tilesKey: const Key('home-tiles'),
      stats: [
        if (state.supportsSection(Section.projects))
          StatTileData(
            'projects',
            'Projects',
            ix.projects().length,
            onPress: () => state.guarded(() async {
              state.openPanel(Section.projects);
              if (!state.narrow) state.setSidebarCollapsed(false);
            }),
          ),
        if (state.supportsTasks) ...[
          StatTileData(
            'open',
            'Open tasks',
            open.length,
            onPress: () => toTasks({'overdue', 'today', 'upcoming', 'no-date'}),
          ),
          StatTileData(
            'overdue',
            'Overdue',
            state.personalOverdue(clock).length,
            onPress: () => toTasks({'overdue'}),
          ),
          StatTileData(
            'done',
            'Done this week',
            state.personalDoneThisWeek(clock).length,
            onPress: () => toTasks({'completed'}),
          ),
        ],
      ],
    );

    // --- Personal lists: loose items only, through the "is this mine" seam ---
    bool loose(String uid) => !state.inProjectsLayer(uid);
    final personal = state.personalContainer?.uid;
    final looseTasks = [
      for (final k in open)
        if (loose(k.uid) && state.isMine(k)) k,
    ];
    final looseNotes = [
      for (final n in state.notes)
        if (!AppState.isFolder(n) &&
            n.uid != personal &&
            loose(n.uid) &&
            state.isMine(n))
          n,
    ];
    final looseEvents = [
      for (final e in state.events)
        if (loose(e.uid) && state.isMine(e)) e,
    ];

    // Home is personal: "See all" drops any leftover project scope first, so
    // the list matches the heading.
    void seeAll(Section section) => state.guarded(() {
      state.openFolder(null);
      state.openPanel(section);
    });

    // --- Inbox: a capture box and the open items, newest first ---
    final inboxOpen = state.inboxOpen;
    final inboxCard = SectionCard(
      key: const Key('home-inbox'),
      title: inboxOpen.isEmpty ? 'Inbox' : 'Inbox (${inboxOpen.length})',
      action: _SeeAll(
        key: const Key('home-inbox-all'),
        label: 'See all',
        onPress: () => state.guarded(() {
          state.openFolder(null);
          state.openPanel(Section.inbox);
        }),
      ),
      children: [
        if (state.inboxEditable)
          Padding(
            padding: EdgeInsets.only(bottom: t.space.rowGap),
            child: InboxCapture(state: state, prefix: 'home-inbox'),
          ),
        if (inboxOpen.isEmpty)
          EmptyState('Nothing to sort', key: const Key('home-inbox-empty'))
        else
          for (final i in inboxOpen.take(preview))
            row(
              'home-inbox-${i.uid}',
              null,
              'inbox',
              (mode) => state.openInboxTarget(i, mode: mode),
              InboxEntry(
                state: state,
                item: i,
                now: clock,
                prefix: 'home-inbox',
              ),
            ),
      ],
    );

    Widget taskRow(Task k) {
      final day = taskDueDay(k);
      final overdue = isTaskOverdue(k, clock);
      final when = day == null
          ? ''
          : overdue
          ? 'Overdue'
          : dayLabel(day);
      return row(
        'home-task-${k.uid}',
        k.uid,
        'tasks',
        (mode) => state.openNote(k.uid, mode: mode),
        FTappable(
          onPress: () {
            state.clickTask(k.uid);
          },
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: t.space.xs,
              vertical: t.space.sm,
            ),
            child: Row(
              children: [
                Icon(FLucideIcons.listChecks, size: t.icons.md, color: t.muted),
                SizedBox(width: t.space.inlineGap),
                Expanded(
                  child: OverflowTip(
                    k.summary.isEmpty ? 'Untitled' : k.summary,
                    style: t.type.bodyStyle,
                  ),
                ),
                if (when.isNotEmpty) ...[
                  SizedBox(width: t.space.inlineGap),
                  Text(
                    when,
                    style: t.type.captionStyle.copyWith(
                      color: overdue ? t.statusBlocked : t.muted,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    final tasksCard = SectionCard(
      key: const Key('home-personal-tasks'),
      title: 'Personal tasks',
      action: _SeeAll(
        key: const Key('home-tasks-all'),
        label: 'See all',
        onPress: () => seeAll(Section.tasks),
      ),
      children: [
        if (looseTasks.isEmpty)
          EmptyState('Nothing loose to do', key: const Key('home-tasks-empty'))
        else
          ...looseTasks.take(preview).map(taskRow),
      ],
    );

    // --- Personal calendar: loose events and loose dated tasks, soonest first ---
    final today0 = wallDay(wallNow(clock));
    final calendarRows =
        <({DateTime at, String id, String uid, Widget child})>[];
    for (final g in upcomingGroups(looseEvents, clock, 7)) {
      for (final o in g.items) {
        calendarRows.add((
          at: o.start,
          id: 'home-cal-${eventRowId(o)}',
          uid: o.event.uid,
          child: EventRow(state: state, occurrence: o, showDay: true),
        ));
      }
    }
    for (final k in looseTasks) {
      final day = taskDueDay(k);
      if (day == null || day.isBefore(today0)) continue;
      calendarRows.add((
        at: day,
        id: 'home-cal-task-${k.uid}',
        uid: k.uid,
        child: TaskDueRow(state: state, task: k, showDay: true),
      ));
    }
    calendarRows.sort((a, b) => a.at.compareTo(b.at));

    final calendarCard = SectionCard(
      key: const Key('home-personal-calendar'),
      title: 'Personal calendar',
      action: _SeeAll(
        key: const Key('home-calendar-all'),
        label: 'See all',
        onPress: () => seeAll(Section.events),
      ),
      children: [
        if (calendarRows.isEmpty)
          EmptyState('Nothing coming up', key: const Key('home-calendar-empty'))
        else
          for (final c in calendarRows.take(preview))
            row(
              c.id,
              c.uid,
              'calendar',
              (mode) => state.openNote(c.uid, mode: mode),
              c.child,
            ),
      ],
    );

    // --- Recently modified: loose notes and tasks ---
    final recent = <({DateTime at, String uid, String title, IconData icon})>[
      for (final n in looseNotes)
        (
          at: n.lastModified ?? n.dtstamp,
          uid: n.uid,
          title: n.summary,
          icon: FLucideIcons.fileText,
        ),
      for (final k in state.tasks)
        if (loose(k.uid) && state.isMine(k))
          (
            at: k.lastModified ?? k.dtstamp,
            uid: k.uid,
            title: k.summary,
            icon: FLucideIcons.listChecks,
          ),
    ]..sort((a, b) => b.at.compareTo(a.at));

    final recentCard = SectionCard(
      key: const Key('home-recent'),
      title: 'Recently modified',
      children: [
        if (recent.isEmpty)
          EmptyState('Nothing changed yet', key: const Key('home-recent-empty'))
        else
          for (final i in recent.take(preview))
            row(
              'home-recent-${i.uid}',
              i.uid,
              'recent',
              (mode) => state.openNote(i.uid, mode: mode),
              ItemRow(
                icon: i.icon,
                title: i.title,
                note: dayLabel(wallDay(wallNow(i.at))),
                onPress: () {
                  state.clickNote(i.uid);
                },
              ),
            ),
      ],
    );

    // --- Assigned to me: explicit assignments anywhere in the workspace ---
    // Unlike the personal lists above, a project's items belong here too: the
    // card answers "what waits on me", not "what have I filed nowhere".
    final assignedToday = wallDay(wallNow(clock));
    String when(DateTime day) {
      return day == assignedToday ? 'Today' : dayLabel(day);
    }

    final taskRows =
        <({String id, String uid, IconData icon, String title, String note})>[
          for (final k in state.assignedToMeTasks)
            (
              id: 'home-assigned-task-${k.uid}',
              uid: k.uid,
              icon: FLucideIcons.listChecks,
              title: k.summary,
              note: switch (taskDueDay(k)) {
                null => '',
                _ when isTaskOverdue(k, clock) => 'Overdue',
                final day => when(day),
              },
            ),
        ];
    final eventRows =
        <({String id, String uid, IconData icon, String title, String note})>[
          for (final o in state.assignedToMeEvents(clock))
            (
              id: 'home-assigned-event-${o.event.uid}',
              uid: o.event.uid,
              icon: FLucideIcons.calendar,
              title: o.summary,
              note: when(wallDay(o.start)),
            ),
        ];
    final noteRows =
        <({String id, String uid, IconData icon, String title, String note})>[
          for (final n in state.assignedToMeNotes)
            (
              id: 'home-assigned-note-${n.uid}',
              uid: n.uid,
              icon: FLucideIcons.fileText,
              title: n.summary,
              note: when(wallDay(wallNow(n.lastModified ?? n.dtstamp))),
            ),
        ];

    // Up to two of each kind first (round-robin), then fill the remaining
    // rows from what is left, so one kind cannot starve the others.
    final assigned =
        <({String id, String uid, IconData icon, String title, String note})>[];
    final byKind = [taskRows, eventRows, noteRows];
    final taken = [0, 0, 0];
    while (assigned.length < preview) {
      var added = false;
      for (var k = 0; k < byKind.length; k++) {
        if (assigned.length >= preview) break;
        final list = byKind[k];
        if (taken[k] >= list.length || taken[k] >= 2) continue;
        assigned.add(list[taken[k]++]);
        added = true;
      }
      if (!added) break;
    }
    if (assigned.length < preview) {
      for (var k = 0; k < byKind.length; k++) {
        final list = byKind[k];
        while (taken[k] < list.length && assigned.length < preview) {
          assigned.add(list[taken[k]++]);
        }
      }
    }

    final assignedTotal = taskRows.length + eventRows.length + noteRows.length;
    final assignedCard = SectionCard(
      key: const Key('home-assigned'),
      title: assignedTotal == 0
          ? 'Assigned to me'
          : 'Assigned to me ($assignedTotal)',
      children: [
        if (assigned.isEmpty)
          EmptyState(
            'Nothing assigned to you',
            key: const Key('home-assigned-empty'),
          )
        else
          for (final a in assigned.take(preview))
            row(
              a.id,
              a.uid,
              'assigned',
              (mode) => state.openNote(a.uid, mode: mode),
              ItemRow(
                icon: a.icon,
                title: a.title,
                note: a.note,
                onPress: () {
                  state.clickNote(a.uid);
                },
              ),
            ),
      ],
    );

    state.nav.homeStacked = true;

    /// Publishes the keyboard rows in the order the cards show: wide puts
    /// Inbox, Assigned and Recent in the left column and Tasks, Calendar in
    /// the right.
    void publishNav({required bool wide}) {
      const columns = [
        ['inbox', 'assigned', 'recent'],
        ['tasks', 'calendar'],
      ];
      state.nav.homeColumns = wide ? columns : const [];
      final order = [for (final c in columns) ...c];
      final rows = wide
          ? [
              for (final b in order)
                for (final r in navRows)
                  if (r.block == b) r,
            ]
          : navRows;
      state.nav.publish(KeyNav.homeList, rows);
    }

    // Only the visible view publishes rows: the calendar grid has no keyboard
    // cursor of its own yet; the Board publishes its cards itself; Notes
    // clears the overview grid.
    if (state.homeView == HomeView.calendar ||
        state.homeView == HomeView.notes) {
      state.nav.homeColumns = const [];
      state.nav.publish(KeyNav.homeList, const []);
      if (state.homeView == HomeView.notes) state.nav.homeStacked = false;
    }

    Widget viewBody() {
      switch (state.homeView) {
        case HomeView.calendar:
          // Keyed by Space: a Space switch starts on today again, as a
          // project's tab does per project.
          return CalendarView(
            key: ValueKey('home-calendar-${state.currentSpaceId ?? 'default'}'),
            state: state,
            now: now,
          );
        case HomeView.board:
          return KeyedSubtree(
            key: ValueKey('home-board-${state.currentSpaceId ?? 'default'}'),
            child: BoardViewBody(
              key: const Key('home-board-tab'),
              state: state,
              wholeSpace: true,
            ),
          );
        case HomeView.notes:
          return KeyedSubtree(
            key: ValueKey('home-notes-${state.currentSpaceId ?? 'default'}'),
            child: NotesViewBody(
              key: const Key('home-notes-tab'),
              state: state,
              workspace: true,
            ),
          );
        case HomeView.overview:
          return PageScroll(
            key: const Key('home-page'),
            fab: true,
            child: LayoutBuilder(
              builder: (context, box) {
                publishNav(wide: box.maxWidth >= Tokens.stackBreakpoint);
                final inbox = state.supportsNotes ? inboxCard : null;
                // Wide: the tiles across the top, then Inbox and Recent on
                // the left, Tasks and Calendar on the right. The phone
                // keeps one column: Inbox, Tasks, Calendar, Recent.
                if (box.maxWidth >= Tokens.stackBreakpoint) {
                  Widget column(List<Widget> cards) => Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: t.space.cardGap,
                      children: cards,
                    ),
                  );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: t.space.cardGap,
                    children: [
                      if (tiles.stats.isNotEmpty) tiles,
                      Row(
                        key: const Key('home-columns'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: t.space.cardGap,
                        children: [
                          column([?inbox, assignedCard, recentCard]),
                          column([tasksCard, calendarCard]),
                        ],
                      ),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: t.space.cardGap,
                  children: [
                    if (tiles.stats.isNotEmpty) tiles,
                    ?inbox,
                    assignedCard,
                    tasksCard,
                    calendarCard,
                    recentCard,
                  ],
                );
              },
            ),
          );
      }
    }

    // Wide: the view switcher sits in the page header row (beside the page
    // actions), so this page starts straight with its content; the phone
    // keeps the pill under the title.
    final narrow = narrowLayout(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (narrow) ...[
          Padding(
            padding: EdgeInsets.fromLTRB(
              t.space.pagePaddingH,
              t.space.pagePaddingTop,
              t.space.pagePaddingH,
              0,
            ),
            child: HomeViewSwitcher(state: state, fullWidth: true),
          ),
          SizedBox(height: t.space.rowGap),
        ],
        Expanded(child: viewBody()),
      ],
    );
  }
}

class _SeeAll extends StatelessWidget {
  const _SeeAll({super.key, required this.label, required this.onPress});
  final String label;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return FTappable(
      behavior: HitTestBehavior.opaque,
      onPress: onPress,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: narrowLayout(context) ? t.sizes.touchTarget : 0,
        ),
        child: Center(
          widthFactor: 1,
          child: Text(
            label,
            style: t.type.captionStyle.copyWith(color: t.accent),
          ),
        ),
      ),
    );
  }
}
