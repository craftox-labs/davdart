import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart';
import '../state/key_nav.dart';
import '../state/task_rules.dart';
import '../state/workspace_stats.dart' show UpcomingItem;
import '../theme/tokens.dart';
import 'key_nav_ui.dart';
import 'parts.dart';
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

/// Home: the individual's page, across every Space. The Inbox, what is
/// assigned to the user, the assigned items coming due, and what changed
/// recently. It has no storage or personal lists of its own; project content
/// stays in the project's own views.
///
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

    // --- Inbox: the capture box and the count of open items; the items
    // themselves are read and handled on the Inbox page ---
    final inboxCount = state.inboxCount;
    final inboxCard = SectionCard(
      key: const Key('home-inbox'),
      title: 'Inbox',
      children: [
        if (state.inboxEditable)
          InboxCapture(state: state, prefix: 'home-inbox'),
        Align(
          alignment: Alignment.centerLeft,
          child: CardLink(
            key: const Key('home-inbox-all'),
            label: inboxCount == 0 ? 'Nothing to sort' : '$inboxCount open',
            onPress: () => state.guarded(() {
              state.openFolder(null);
              state.showInbox();
            }),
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
    final assigned = <_AssignedRow>[];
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
            EmptyText.nothingAssigned,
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

    // --- Upcoming: assigned items coming due, across Spaces ---
    final today = wallDay(wallNow(clock));
    final spaceOfUpcoming = <String, String>{};
    final upcomingAll = <UpcomingItem>[];
    for (final (:spaceId, item: k) in state.assignedToMeTasksAll) {
      final d = taskDueDay(k);
      if (d == null || d.isBefore(today)) continue;
      final i = UpcomingItem(
        uid: k.uid,
        title: k.summary,
        isEvent: false,
        day: d,
        at: d,
        project: spaceLabel(spaceId).isEmpty ? null : spaceLabel(spaceId),
      );
      spaceOfUpcoming[i.id] = spaceId;
      upcomingAll.add(i);
    }
    for (final (:spaceId, item: o) in state.assignedToMeEventsAll(clock)) {
      final day = wallDay(o.start);
      if (day.isBefore(today)) continue;
      final i = UpcomingItem(
        uid: o.event.uid,
        title: o.summary,
        isEvent: true,
        day: day,
        at: o.start,
        timed: !o.event.allDay,
        project: spaceLabel(spaceId).isEmpty ? null : spaceLabel(spaceId),
      );
      spaceOfUpcoming[i.id] = spaceId;
      upcomingAll.add(i);
    }
    upcomingAll.sort((a, b) {
      final c = a.day.compareTo(b.day);
      if (c != 0) return c;
      final t = a.at.compareTo(b.at);
      if (t != 0) return t;
      if (a.isEvent != b.isEvent) return a.isEvent ? -1 : 1;
      return a.title.compareTo(b.title);
    });
    final upcoming = upcomingAll.take(6).toList();
    bool here(String space) => space == state.currentSpaceId || space.isEmpty;
    final upcomingCard = UpcomingCard(
      keyPrefix: 'home-upcoming',
      items: upcoming,
      now: clock,
      onOpen: (i) {
        final space = spaceOfUpcoming[i.id] ?? '';
        if (here(space)) {
          i.isEvent ? state.clickEvent(i.uid) : state.clickTask(i.uid);
        } else {
          state.openItemIn(space, i.uid);
        }
      },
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
    for (final i in upcoming) {
      final space = spaceOfUpcoming[i.id] ?? '';
      navRows.add(
        NavEntry(
          'home-upcoming-${i.id}',
          uid: i.uid,
          block: 'calendar',
          open: (mode) => here(space)
              ? state.openNote(i.uid, mode: mode)
              : state.openItemIn(space, i.uid, mode: mode),
        ),
      );
    }

    // --- Recently modified: notes and tasks across Spaces ---
    final recent = state.recentItemsAll.take(preview).toList();
    final recentCard = SectionCard(
      key: const Key('home-recent'),
      title: 'Recently modified',
      children: [
        if (recent.isEmpty)
          EmptyState(
            EmptyText.nothingChanged,
            key: const Key('home-recent-empty'),
          )
        else
          for (final r in recent)
            row(
              'home-recent-${r.uid}',
              r.uid,
              'recent',
              (mode) => here(r.spaceId)
                  ? state.openNote(r.uid, mode: mode)
                  : state.openItemIn(r.spaceId, r.uid, mode: mode),
              ItemRow(
                icon: kindIcon(r.isTask),
                title: r.title,
                note: [
                  dayLabel(wallDay(wallNow(r.at))),
                  if (spaceLabel(r.spaceId).isNotEmpty) spaceLabel(r.spaceId),
                ].join(' · '),
                onPress: () {
                  if (here(r.spaceId)) {
                    state.clickNote(r.uid);
                  } else {
                    state.openItemIn(r.spaceId, r.uid);
                  }
                },
              ),
            ),
      ],
    );

    state.nav.homeStacked = true;

    /// Publishes the keyboard rows in the order the cards show: wide puts
    /// Inbox and Assigned in the left column and Upcoming, then Recent, in
    /// the right; stacked, one column runs Inbox, Assigned, Upcoming, Recent.
    void publishNav({required bool wide}) {
      const columns = [
        ['inbox', 'assigned'],
        ['calendar', 'recent'],
      ];
      const stacked = ['inbox', 'assigned', 'calendar', 'recent'];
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
          // The rows register as the cards build, so publish after them.
          publishNav(wide: wide);
          return Grid12(
            key: const Key('home-columns'),
            cells: wide
                ? [
                    GridCell(
                      span: 7,
                      child: CardStack(children: [?inbox, assignedCard]),
                    ),
                    GridCell(
                      span: 5,
                      minWidth: t.sizes.sideColumnMin,
                      child: CardStack(children: [upcomingCard, recentCard]),
                    ),
                  ]
                : [
                    GridCell(
                      span: 12,
                      child: CardStack(
                        children: [
                          ?inbox,
                          assignedCard,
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

/// Home's Today | My issues | Inbox switcher, placed by [PageSwitcherRow]. The
/// Inbox tab carries the open-item count.
class MyWorkSwitcher extends StatelessWidget {
  const MyWorkSwitcher({
    super.key,
    required this.state,
    this.fullWidth = false,
    this.iconsOnly = false,
  });
  final AppState state;
  final bool fullWidth, iconsOnly;

  @override
  Widget build(BuildContext context) => Segmented<MyWorkTab>(
    key: const Key('mywork-tabs'),
    value: state.myWorkTab,
    onChanged: state.setMyWorkTab,
    fullWidth: fullWidth,
    iconsOnly: iconsOnly,
    segments: [
      const Segment(
        MyWorkTab.today,
        'Today',
        'mywork-tab-today',
        icon: FLucideIcons.house,
      ),
      const Segment(
        MyWorkTab.tasks,
        'My issues',
        'mywork-tab-tasks',
        icon: FLucideIcons.listChecks,
      ),
      Segment(
        MyWorkTab.inbox,
        'Inbox',
        'mywork-tab-inbox',
        icon: FLucideIcons.inbox,
        count: state.inboxCount == 0 ? null : state.inboxCount,
      ),
    ],
  );
}
