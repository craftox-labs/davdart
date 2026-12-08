import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart';
import '../state/key_nav.dart';
import '../state/task_rules.dart';
import '../state/workspace_stats.dart';
import '../theme/tokens.dart';
import 'key_nav_ui.dart';
import 'parts.dart';
import 'project_overview.dart';
import 'inbox_card.dart';
import 'page_layout.dart';
import 'empty_state.dart';
import 'home_board.dart' show eventKindIcon, kindIcon;
import 'card_link.dart';
import 'grid.dart';
import 'upcoming_card.dart';
import 'section_card.dart';
import 'segmented.dart';
import 'theme.dart';

/// Home: the individual's page, scoped to the open Space and ignoring the
/// project scope. It summarises what concerns the user (four personal tiles,
/// the Inbox, what is assigned to them, their own loose tasks, Tasks by
/// status, Upcoming and recent items); project content stays in the project's
/// own views.
///
/// Everything here is derived from what already exists. The personal lists
/// pass through [AppState.isMine], the single future multi-user seam, and
/// leave out anything inside the Projects container (see
/// [AppState.inProjectsLayer]).
/// One row of Home's Assigned card: [space] is the id of the Space the item
/// lives in ('' without a catalog), [label] the Space name to show beside it
/// (empty with one Space).
typedef _AssignedRow = ({
  String id,
  String uid,
  IconData icon,
  String title,
  String note,
  String space,
  String label,
});

/// The tabs of Home's My tasks card.
enum MyTasksTab { upcoming, overdue, completed }

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.state, this.now});
  final AppState state;

  /// Clock override for tests.
  final DateTime? now;

  /// How many rows a preview shows before 'See all'.
  static const preview = 5;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  MyTasksTab _tab = MyTasksTab.upcoming;
  AppState get state => widget.state;
  DateTime? get now => widget.now;
  static const preview = HomePage.preview;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final t = tokensOf(context);
    final clock = now ?? DateTime.now();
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

    final open = state.personalOpenTasks(clock);
    // The Open and Overdue tiles open the Tasks page.
    void toTasks() => state.guarded(() {
      state.openFolder(null);
      state.showPersonalPage(Section.tasks);
    });

    // --- Personal lists: loose items only, through the "is this mine" seam ---
    bool loose(String uid) => !state.inProjectsLayer(uid);
    final personal = state.personalContainer?.uid;
    final looseTasks = [
      for (final k in open)
        if (loose(k.uid) && state.isMine(k)) k,
    ];
    // My tasks tabs: open and not late, late, and completed (newest first).
    final overdueTasks = [
      for (final k in looseTasks)
        if (isTaskOverdue(k, clock)) k,
    ];
    final upcomingTasks = [
      for (final k in looseTasks)
        if (!isTaskOverdue(k, clock)) k,
    ];
    final completedTasks =
        [
          for (final k in state.tasks)
            if (k.isCompleted && loose(k.uid) && state.isMine(k)) k,
        ]..sort(
          (a, b) => (b.lastModified ?? b.dtstamp).compareTo(
            a.lastModified ?? a.dtstamp,
          ),
        );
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

    // Home is personal: "See all" drops any leftover project scope first and
    // opens the section's page in the main area, so the list matches the
    // heading.
    void seeAll(Section section) => state.guarded(() {
      state.openFolder(null);
      state.showPersonalPage(section);
    });

    // --- Inbox: a capture box and the open items, newest first ---
    final inboxOpen = state.inboxOpen;
    final inboxCard = SectionCard(
      key: const Key('home-inbox'),
      title: inboxOpen.isEmpty ? 'Inbox' : 'Inbox (${inboxOpen.length})',
      action: CardLink(
        key: const Key('home-inbox-all'),
        label: 'See all',
        onPress: () => state.guarded(() {
          state.openFolder(null);
          state.showPersonalPage(Section.inbox);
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
      final overdue = !k.isClosed && isTaskOverdue(k, clock);
      final when = k.isClosed
          ? dayLabel(wallDay(wallNow(k.lastModified ?? k.dtstamp)))
          : day == null
          ? ''
          : overdue
          ? 'Overdue'
          : dayLabel(day);
      return row(
        'home-task-${k.uid}',
        k.uid,
        'tasks',
        (mode) => state.openNote(k.uid, mode: mode),
        ItemRow(
          icon: kindIcon(true),
          title: k.summary,
          note: when.isEmpty ? null : when,
          noteError: overdue,
          onPress: () {
            state.clickTask(k.uid);
          },
        ),
      );
    }

    final tabTasks = switch (_tab) {
      MyTasksTab.upcoming => upcomingTasks,
      MyTasksTab.overdue => overdueTasks,
      MyTasksTab.completed => completedTasks,
    };
    Widget tabsFor({required bool fullWidth}) => Segmented<MyTasksTab>(
      key: const Key('home-tasks-tabs'),
      fullWidth: fullWidth,
      value: _tab,
      onChanged: (v) => setState(() => _tab = v),
      segments: [
        Segment(
          MyTasksTab.upcoming,
          'Upcoming ${upcomingTasks.length}',
          'home-tasks-tab-upcoming',
        ),
        Segment(
          MyTasksTab.overdue,
          'Overdue ${overdueTasks.length}',
          'home-tasks-tab-overdue',
        ),
        Segment(
          MyTasksTab.completed,
          'Completed ${completedTasks.length}',
          'home-tasks-tab-completed',
        ),
      ],
    );
    final seeAllTasks = CardLink(
      key: const Key('home-tasks-all'),
      label: 'See all',
      onPress: () => seeAll(Section.tasks),
    );
    // Wide cards: the tabs sit in the header beside See all, which saves a
    // row; narrower ones give them their own full-width row. [cardWidth] is
    // the width the card gets in the grid.
    Widget tasksCardFor(double cardWidth) {
      final inHeader = cardWidth >= t.sizes.headerTabsMin;
      final tabs = tabsFor(fullWidth: !inHeader);
      return SectionCard(
        key: const Key('home-personal-tasks'),
        title: 'My tasks',
        action: inHeader
            ? Row(
                mainAxisSize: MainAxisSize.min,
                spacing: t.space.cardGap,
                children: [tabs, seeAllTasks],
              )
            : seeAllTasks,
        children: [
          if (!inHeader)
            Padding(
              padding: EdgeInsets.only(bottom: t.space.rowGap),
              child: tabs,
            ),
          if (tabTasks.isEmpty)
            EmptyState(switch (_tab) {
              MyTasksTab.upcoming => 'Nothing coming up',
              MyTasksTab.overdue => 'Nothing overdue',
              MyTasksTab.completed => 'Nothing completed yet',
            }, key: const Key('home-tasks-empty'))
          else
            ...tabTasks.take(preview).map(taskRow),
        ],
      );
    }

    // --- Personal stats: the workspace Overview's numbers, over loose own
    // tasks and events only (no project layer), so the cards below share the
    // same shared widgets ---
    final stats = WorkspaceStats.compute(
      projects: const [],
      tasks: [
        for (final k in state.tasks)
          if (loose(k.uid) && state.isMine(k)) k,
      ],
      notes: looseNotes,
      events: looseEvents,
      projectOf: (_) => null,
      now: clock,
    );
    final upcomingCard = UpcomingCard(
      keyPrefix: 'home-upcoming',
      items: stats.upcoming,
      now: clock,
      action: CardLink(
        key: const Key('home-upcoming-all'),
        label: 'See all',
        onPress: () => seeAll(Section.events),
      ),
      onOpen: (i) =>
          i.isEvent ? state.clickEvent(i.uid) : state.clickTask(i.uid),
      // The card builds its rows later than this page publishes the keyboard
      // rows, so the entries are registered here and the card only wraps.
      wrap: (i, child) => NavRow(
        key: Key('home-upcoming-${i.id}'),
        nav: state.nav,
        list: KeyNav.homeList,
        id: 'home-upcoming-${i.id}',
        child: child,
      ),
    );
    for (final i in stats.upcoming) {
      navRows.add(
        NavEntry(
          'home-upcoming-${i.id}',
          uid: i.uid,
          block: 'calendar',
          open: (mode) => state.openNote(i.uid, mode: mode),
        ),
      );
    }

    // --- Recently modified: loose notes and tasks ---
    final recent = <({DateTime at, String uid, String title, IconData icon})>[
      for (final n in looseNotes)
        (
          at: n.lastModified ?? n.dtstamp,
          uid: n.uid,
          title: n.summary,
          icon: kindIcon(false),
        ),
      for (final k in state.tasks)
        if (loose(k.uid) && state.isMine(k))
          (
            at: k.lastModified ?? k.dtstamp,
            uid: k.uid,
            title: k.summary,
            icon: kindIcon(true),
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

    // Home is personal: the items assigned to me in every Space, each with
    // the name of its Space.
    String spaceLabel(String id) =>
        state.hasManySpaces ? state.spaceName(id) ?? '' : '';
    final taskRows = <_AssignedRow>[
      for (final (:spaceId, item: k) in state.assignedToMeTasksAll)
        (
          id: 'home-assigned-task-${k.uid}',
          uid: k.uid,
          icon: kindIcon(true),
          title: k.summary,
          note: switch (taskDueDay(k)) {
            null => '',
            _ when isTaskOverdue(k, clock) => 'Overdue',
            final day => when(day),
          },
          space: spaceId,
          label: spaceLabel(spaceId),
        ),
    ];
    final eventRows = <_AssignedRow>[
      for (final (:spaceId, item: o) in state.assignedToMeEventsAll(clock))
        (
          id: 'home-assigned-event-${o.event.uid}',
          uid: o.event.uid,
          icon: eventKindIcon,
          title: o.summary,
          note: when(wallDay(o.start)),
          space: spaceId,
          label: spaceLabel(spaceId),
        ),
    ];
    final noteRows = <_AssignedRow>[
      for (final (:spaceId, item: n) in state.assignedToMeNotesAll)
        (
          id: 'home-assigned-note-${n.uid}',
          uid: n.uid,
          icon: kindIcon(false),
          title: n.summary,
          note: when(wallDay(wallNow(n.lastModified ?? n.dtstamp))),
          space: spaceId,
          label: spaceLabel(spaceId),
        ),
    ];

    // Up to two of each kind first (round-robin), then fill the remaining
    // rows from what is left, so one kind cannot starve the others.
    final assigned =
        <_AssignedRow>[];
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
              (mode) => a.space == state.currentSpaceId || a.space.isEmpty
                  ? state.openNote(a.uid, mode: mode)
                  : state.openItemIn(a.space, a.uid, mode: mode),
              ItemRow(
                icon: a.icon,
                title: a.title,
                note: [
                  if (a.note.isNotEmpty) a.note,
                  if (a.label.isNotEmpty) a.label,
                ].join(' · '),
                onPress: () {
                  if (a.space == state.currentSpaceId || a.space.isEmpty) {
                    state.clickNote(a.uid);
                  } else {
                    state.openItemIn(a.space, a.uid);
                  }
                },
              ),
            ),
      ],
    );

    final tiles = StatTiles(
      keyPrefix: 'home-tile',
      tilesKey: const Key('home-tiles'),
      spread: true,
      stats: [
        if (state.supportsTasks)
          StatTileData('open', 'Open tasks', open.length, onPress: toTasks),
        StatTileData(
          'events',
          'Events this week',
          stats.eventsThisWeek,
          onPress: () => seeAll(Section.events),
        ),
        // A plain figure on purpose: the Assigned card sits right below.
        StatTileData('assigned', 'Assigned to me', assignedTotal),
        if (state.supportsTasks)
          StatTileData(
            'overdue',
            'Overdue',
            state.personalOverdue(clock).length,
            onPress: toTasks,
          ),
      ],
    );

    state.nav.homeStacked = true;

    /// Publishes the keyboard rows in the order the cards show: wide puts
    /// Inbox, Assigned and Tasks in the left column and Upcoming, then Recent,
    /// in the right; stacked, one column runs Inbox, Assigned, Tasks, Upcoming,
    /// Recent (Upcoming above Recent).
    void publishNav({required bool wide}) {
      const columns = [
        ['inbox', 'assigned', 'tasks'],
        ['calendar', 'recent'],
      ];
      const stacked = ['inbox', 'assigned', 'tasks', 'calendar', 'recent'];
      state.nav.homeColumns = wide ? columns : const [];
      state.nav.publish(KeyNav.homeList, [
        for (final b in wide ? [for (final c in columns) ...c] : stacked)
          for (final r in navRows)
            if (r.block == b) r,
      ]);
    }

    return PageScroll(
      key: const Key('home-page'),
      fab: true,
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= Tokens.gridBreakpoint;
          final inbox = state.supportsNotes ? inboxCard : null;
          final gap = t.space.cardGap;
          final tasksCard = tasksCardFor(
            wide ? Grid12.columnsWidth(box.maxWidth, gap, 7) : box.maxWidth,
          );
          // The rows register as the cards build, so publish after them.
          publishNav(wide: wide);
          // Same split as the workspace Overview: the tiles and the
          // personal lists in 7 columns, the charts in 5; narrow, one
          // column in that order. Home has no About card.
          return Grid12(
            key: const Key('home-columns'),
            cells: wide
                ? [
                    GridCell(
                      span: 7,
                      child: CardStack(
                        children: [tiles, ?inbox, assignedCard, tasksCard],
                      ),
                    ),
                    GridCell(
                      span: 5,
                      minWidth: t.sizes.sideColumnMin,
                      child: CardStack(children: [upcomingCard, recentCard]),
                    ),
                  ]
                : [
                    // Phone order: Upcoming above Recent.
                    GridCell(
                      span: 12,
                      child: CardStack(
                        children: [
                          tiles,
                          ?inbox,
                          assignedCard,
                          tasksCard,
                          upcomingCard,
                          recentCard,
                        ],
                      ),
                    ),
                  ],
          );
        },
      ),
    );
  }
}
