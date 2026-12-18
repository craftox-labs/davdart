import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart';
import '../state/home_today_rules.dart';
import '../state/key_nav.dart';
import '../state/task_list_rules.dart';
import '../state/workspace_stats.dart' show UpcomingItem;
import '../theme/tokens.dart';
import 'app_row.dart';
import 'card_link.dart';
import 'empty_state.dart';
import 'grid.dart';
import 'hairline.dart';
import 'home_board.dart' show eventKindIcon, kindIcon;
import 'inbox_card.dart';
import 'inbox_page.dart' show InboxRow;
import 'key_nav_ui.dart';
import 'page_layout.dart';
import 'parts.dart';
import 'project_overview.dart' show StatTileData, StatTiles;
import 'section_card.dart';
import 'segmented.dart';
import 'theme.dart';
import 'upcoming_card.dart';
import 'dock_project_row.dart';

/// Home > Today: "what should I do now?" for the individual, across every
/// Space. A summary (date and three tiles), then Overdue, Today (items due and
/// events as one agenda), the newest Inbox items, the next seven days and a
/// dock of pinned and recent projects. It has no storage of its own; project content stays
/// in the project's own views.
class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.state, this.now});
  final AppState state;

  /// Clock override for tests.
  final DateTime? now;

  /// How many Inbox items the Inbox card previews.
  static const inboxPreview = 3;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  AppState get state => widget.state;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    final t = tokensOf(context);
    final clock = widget.now ?? DateTime.now();
    final today = wallDay(wallNow(clock));
    final navRows = <NavEntry>[];
    final openId = state.currentSpaceId ?? '';
    bool here(String space) => space == openId || space.isEmpty;
    String spaceLabel(String id) =>
        state.hasManySpaces ? state.spaceName(id) ?? '' : '';

    // One cross-Space entry list (tasks and cards), as My issues builds it.
    final entries = tasksViewEntries(
      tasks: state.allTasksAll,
      cards: state.allCardsAll,
      openSpaceId: openId,
      projectOf: (_, _) => null,
      cardTitles: const {},
      me: state.meName,
      now: clock,
    );
    final plan = planToday(
      entries: entries,
      events: state.allEventsAll,
      openSpaceId: openId,
      spaceLabel: spaceLabel,
      now: clock,
    );

    Future<void> open(String space, String uid, OpenMode? mode) => here(space)
        ? state.openNote(uid, mode: mode)
        : state.openItemIn(space, uid, mode: mode);

    void press(String space, String uid, {bool event = false}) {
      if (!here(space)) {
        state.openItemIn(space, uid);
      } else if (event) {
        state.clickEvent(uid);
      } else {
        state.clickNote(uid);
      }
    }

    /// A row that is also one row of Home's keyboard grid.
    Widget row(
      String id,
      String? uid,
      String block,
      Future<void> Function(OpenMode? mode)? openIt,
      Widget child,
    ) {
      navRows.add(NavEntry(id, uid: uid, block: block, open: openIt));
      return NavRow(
        key: Key(id),
        nav: state.nav,
        list: KeyNav.homeList,
        id: id,
        child: child,
      );
    }

    // --- Summary: the date, and what asks for attention ---
    final summary = Column(
      key: const Key('home-summary'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.cardGap,
      children: [
        Text(
          dayLabel(today, clock),
          key: const Key('home-date'),
          style: t.type.captionStyle.copyWith(color: t.muted),
        ),
        StatTiles(
          keyPrefix: 'home-tile',
          stats: [
            StatTileData(
              'overdue',
              'Overdue',
              plan.overdue.length,
              onPress: () => state.showMyIssues(due: DueBucket.overdue),
            ),
            StatTileData(
              'today',
              'Due today',
              plan.dueToday,
              onPress: () => state.showMyIssues(due: DueBucket.today),
            ),
            StatTileData(
              'inbox',
              'Inbox',
              state.inboxCount,
              onPress: () => state.guarded(() {
                state.openFolder(null);
                state.showInbox();
              }),
            ),
          ],
        ),
      ],
    );

    // --- Overdue: mine, oldest first, each with a Move to today action ---
    final overdueCard = plan.overdue.isEmpty
        ? null
        : SectionCard(
            key: const Key('home-overdue'),
            title: 'Overdue (${plan.overdue.length})',
            children: [
              for (final e in plan.overdue)
                row(
                  'home-overdue-${e.uid}',
                  e.uid,
                  'overdue',
                  (mode) => open(e.spaceId ?? openId, e.uid, mode),
                  ItemRow(
                    icon: kindIcon(e.isTask, card: e.isCard),
                    title: e.title,
                    note: [
                      dayLabel(e.due!, clock),
                      spaceLabel(e.spaceId ?? openId),
                    ].where((s) => s.isNotEmpty).join(' · '),
                    noteError: true,
                    onPress: () => press(e.spaceId ?? openId, e.uid),
                    // Another Space's item is read-only from here.
                    trailing:
                        e.spaceId == null && state.editable && e.due != today
                        ? KeyedSubtree(
                            key: Key('home-overdue-today-${e.uid}'),
                            child: SmallAction(
                              label: 'Move to today',
                              onPress: () =>
                                  state.moveDueToToday(e.uid, now: clock),
                            ),
                          )
                        : null,
                  ),
                ),
            ],
          );

    // --- Today: items due and events, one agenda ---
    Widget itemRow(UpcomingItem i) {
      final space = i.spaceId ?? openId;
      return row(
        'home-today-${i.id}',
        i.uid,
        'today',
        (mode) => open(space, i.uid, mode),
        ItemRow(
          icon: i.isEvent ? eventKindIcon : kindIcon(!i.isCard, card: i.isCard),
          title: i.title,
          note: [
            if (i.isEvent) i.timed ? timeLabel(i.at) : 'All day',
            ?i.project,
          ].join(' · '),
          onPress: () => press(space, i.uid, event: i.isEvent),
        ),
      );
    }

    final todayCard = SectionCard(
      key: const Key('home-today'),
      title: 'Today',
      children: [
        if (plan.today.isEmpty)
          EmptyState(EmptyText.nothingToday, key: const Key('home-today-empty'))
        else
          for (final i in plan.today) itemRow(i),
      ],
    );

    // --- Inbox: the capture box and the newest open items ---
    final newest = state.inboxOpen.take(HomePage.inboxPreview).toList();
    final inboxCard = SectionCard(
      key: const Key('home-inbox'),
      title: 'Inbox',
      action: CardLink(
        key: const Key('home-inbox-all'),
        label: 'See all',
        onPress: () => state.guarded(() {
          state.openFolder(null);
          state.showInbox();
        }),
      ),
      children: [
        if (state.inboxEditable)
          InboxCapture(state: state, prefix: 'home-inbox'),
        if (newest.isEmpty)
          EmptyState(
            EmptyText.nothingToSort,
            key: const Key('home-inbox-empty'),
          )
        else
          for (final (n, i) in newest.indexed) ...[
            if (n > 0) const HairlineRule(),
            InboxRow(
              key: ValueKey('home-inbox-row-${i.uid}'),
              state: state,
              item: i,
              now: clock,
              wide: false,
              showProject: false,
              navList: KeyNav.homeList,
            ),
          ],
      ],
    );
    for (final i in newest) {
      navRows.add(
        NavEntry(
          InboxRow.navIdOf(i.uid),
          uid: i.uid,
          block: 'inbox',
          open: (mode) async {
            if (state.narrow) {
              state.openInboxDetail(i.uid);
            } else {
              await state.openInboxTarget(i, mode: mode);
            }
          },
        ),
      );
    }

    // --- Next 7 days: mine and events, by day ---
    final nextCard = UpcomingCard(
      keyPrefix: 'home-next',
      title: 'Next 7 days',
      groupByDay: true,
      items: plan.next,
      now: clock,
      action: CardLink(
        key: const Key('home-next-all'),
        label: 'See all',
        onPress: () => state.showMyIssues(),
      ),
      onOpen: (i) => press(i.spaceId ?? openId, i.uid, event: i.isEvent),
      // The card builds its rows later than this page publishes the keyboard
      // rows, so the entries are registered here and the card only wraps.
      wrap: (i, child) => NavRow(
        key: Key('home-next-${i.id}'),
        nav: state.nav,
        list: KeyNav.homeList,
        id: 'home-next-${i.id}',
        child: child,
      ),
    );
    for (final i in plan.next) {
      navRows.add(
        NavEntry(
          'home-next-${i.id}',
          uid: i.uid,
          block: 'next',
          open: (mode) => open(i.spaceId ?? openId, i.uid, mode),
        ),
      );
    }

    // --- Projects: pinned first, then recent, across Spaces ---
    final dock = state.dockProjects(clock);
    Widget dockRow(DockProject p) => row(
      'home-project-${p.spaceId}-${p.uid}',
      null,
      'projects',
      (_) => state.openProjectIn(p.spaceId, p.uid),
      AppRow(
        compact: true,
        onPress: () => state.openProjectIn(p.spaceId, p.uid),
        child: DockProjectRow(p: p, workspace: spaceLabel(p.spaceId)),
      ),
    );
    final projectsCard = SectionCard(
      key: const Key('home-projects'),
      title: 'Projects',
      children: [
        if (dock.isEmpty)
          EmptyState(
            EmptyText.noProjectsOpened,
            key: const Key('home-projects-empty'),
          )
        else
          for (final p in dock) dockRow(p),
      ],
    );

    state.nav.homeStacked = true;

    /// Publishes the keyboard rows in the order the cards show: wide puts
    /// Overdue, Today and Inbox in the left column and Next 7 days and
    /// Projects in the right (the summary, above the left column, has no rows); stacked,
    /// one column runs in that order.
    void publishNav({required bool wide}) {
      const columns = [
        ['overdue', 'today', 'inbox'],
        ['next', 'projects'],
      ];
      const stacked = ['overdue', 'today', 'inbox', 'next', 'projects'];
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
          publishNav(wide: wide);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: t.space.cardGap,
            children: [
              // Phone: the summary stays on top; wide: it heads the left column.
              if (!wide) summary,
              Grid12(
                key: const Key('home-columns'),
                cells: wide
                    ? [
                        GridCell(
                          span: 7,
                          child: CardStack(
                            children: [
                              summary,
                              ?overdueCard,
                              todayCard,
                              ?inbox,
                            ],
                          ),
                        ),
                        GridCell(
                          span: 5,
                          minWidth: t.sizes.sideColumnMin,
                          child: CardStack(children: [nextCard, projectsCard]),
                        ),
                      ]
                    : [
                        GridCell(
                          span: 12,
                          child: CardStack(
                            children: [
                              ?overdueCard,
                              todayCard,
                              ?inbox,
                              nextCard,
                              projectsCard,
                            ],
                          ),
                        ),
                      ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Home's Today | My issues | Calendar | Inbox switcher, placed by [PageSwitcherRow]. The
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
      const Segment(
        MyWorkTab.calendar,
        'Calendar',
        'mywork-tab-calendar',
        icon: FLucideIcons.calendar,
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
