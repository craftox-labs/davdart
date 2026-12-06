import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart';
import '../state/task_rules.dart';
import '../state/key_nav.dart';
import 'agenda_card.dart';
import 'collapsible_section.dart';
import 'day_card.dart';
import 'key_nav_ui.dart';
import 'event_menu.dart';
import 'panel_tags_drawer.dart';
import 'parts.dart';
import 'side_panel.dart';
import 'empty_state.dart';
import 'task_menu.dart';
import 'task_parts.dart';
import 'page_layout.dart';
import 'theme.dart';

/// The Events side panel section: an agenda of the Space's events. Today and
/// Tomorrow, Upcoming (the rest of the next 30 days, recurring events
/// expanded) and a collapsible Past (the last 30 days). A row opens the event
/// like a note (peek or main, per the open setting). [onPick] runs after an
/// open, to close the narrow sheet.
class EventsPanel extends StatelessWidget {
  const EventsPanel({
    super.key,
    required this.state,
    this.onPick,
    this.now,
    this.scoped = false,
  });
  final AppState state;
  final VoidCallback? onPick;

  /// A project tab's Calendar shows the open scope's events; the Personal
  /// section (the default) shows the individual's own.
  final bool scoped;

  /// Clock override for tests.
  final DateTime? now;

  static const upcomingDays = 30;
  static const pastDays = 30;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final clock = now ?? DateTime.now();
        final groups = scoped
            ? state.upcomingOccurrences(clock, upcomingDays)
            : state.upcomingPersonalOccurrences(clock, upcomingDays);
        List<EventOccurrence> of(Set<String> ids) => [
          for (final g in groups)
            if (ids.contains(g.id)) ...g.items,
        ];
        final sections = <(String, String, List<EventOccurrence>)>[
          ('today', 'Today', of({'today'})),
          ('tomorrow', 'Tomorrow', of({'tomorrow'})),
          ('upcoming', 'Upcoming', of({'week', 'later'})),
          (
            'past',
            'Past',
            scoped
                ? state.pastOccurrences(clock, pastDays)
                : state.pastPersonalOccurrences(clock, pastDays),
          ),
        ];
        // Dated tasks ride along in the agenda as markers (the Calendar is
        // events first; a full grid comes later).
        final today0 = wallDay(wallNow(clock));
        final tasks = <String, List<Task>>{
          'today': [],
          'tomorrow': [],
          'upcoming': [],
          'past': [],
        };
        // The Tasks panel's tag filter and the scope apply here too (the
        // Calendar's own tag filter is for events).
        final taskSource = scoped
            ? state.filteredTasks
            : state.filteredPersonalTasks;
        for (final k in taskSource) {
          if (k.isClosed) continue;
          final day = taskDueDay(k);
          if (day == null) continue;
          final days = day.difference(today0).inDays;
          if (days.abs() > upcomingDays) continue;
          final group = days < 0
              ? 'past'
              : days == 0
              ? 'today'
              : days == 1
              ? 'tomorrow'
              : 'upcoming';
          tasks[group]!.add(k);
        }
        final shown = sections.any(
          (s) => s.$3.isNotEmpty || tasks[s.$1]!.isNotEmpty,
        );
        // Home's picked day (the day the grid beside this panel circles) is
        // pinned above the agenda: its loose events and dated tasks, and its
        // own add buttons. The rows are a quick look and stay out of the
        // panel's keyboard list, which the agenda below already fills.
        final homeDay = scoped ? null : state.homeDay;
        // Picking today pins nothing: the Today section below is the same
        // rows, so it becomes the selection instead of a copy of itself.
        final dayIsToday = homeDay != null && homeDay == today0;
        final selectedSection = dayIsToday ? 'today' : null;

        /// The collapsed state of agenda section [id] while a day is picked:
        /// a hand toggle wins, else the selection is open and the rest are
        /// shut. Null (no day picked) leaves the saved prefs in charge.
        bool? collapsedFor(String id) {
          if (homeDay == null) return null;
          return state.calendarSectionCollapsed[id] ?? id != selectedSection;
        }

        /// Whether agenda section [id] is shut, for the keyboard list.
        bool hidden(String id) =>
            collapsedFor(id) ??
            state.prefs?.read('davdart.events.$id.collapsed.v1') == 'true';

        // The Home Calendar's own search and Filter narrow the pinned day
        // too: the grid and this pin stand side by side, so the pin must not
        // list an item the grid's filter dropped.
        final calFilter = state.homeCalendarFilter;
        final pinned = homeDay == null || dayIsToday
            ? null
            : bucketByDay(
                // The individual's loose events (those assigned to others
                // too, labelled) and own loose tasks (see AppState.isMine).
                events: [
                  for (final e in state.events)
                    if (!state.inProjectsLayer(e.uid) &&
                        calFilter.matchesEvent(e))
                      e,
                ],
                tasks: [
                  for (final k in state.tasks)
                    if (!state.inProjectsLayer(k.uid) &&
                        state.isMine(k) &&
                        calFilter.matchesTask(k))
                      k,
                ],
                from: homeDay,
                to: homeDay.add(const Duration(days: 1)),
              )[homeDay];
        final pinnedAdds = <Widget>[
          if (homeDay != null && state.eventsEditable)
            IconAction(
              compact: true,
              key: const Key('calendar-day-add-event'),
              tooltip: 'New event',
              icon: FLucideIcons.calendarPlus,
              onPress: () async {
                final uid = await showNewEventDialog(
                  context,
                  state,
                  day: homeDay,
                  personal: true,
                );
                if (uid == null) return;
                await state.clickEvent(uid);
                onPick?.call();
              },
            ),
          if (homeDay != null && state.tasksEditable)
            IconAction(
              compact: true,
              key: const Key('calendar-day-add-task'),
              tooltip: 'New task',
              icon: FLucideIcons.listPlus,
              onPress: () => showNewTaskDialog(
                context,
                state,
                due: dueOfDay(homeDay),
                personal: true,
              ),
            ),
        ];
        final dayBlock = homeDay == null || dayIsToday
            ? null
            : Padding(
                padding: EdgeInsets.only(top: t.space.cardGap),
                child: DayCard(
                  key: const Key('calendar-day-pin'),
                  state: state,
                  label: dayLabel(homeDay, clock),
                  bucket: pinned,
                  emptyKey: const Key('calendar-day-pin-empty'),
                  emptyPadding: EdgeInsets.all(t.space.md),
                  eventRowKey: (o) => Key('calendar-pin-${eventRowId(o)}'),
                  taskRowKey: (k) => Key('calendar-pin-task-${k.task.uid}'),
                  action: pinnedAdds.isEmpty
                      ? null
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: pinnedAdds,
                        ),
                  onOpen: onPick,
                ),
              );
        state.nav.publish('events', [
          for (final s in sections) ...[
            for (final o in s.$3)
              NavEntry(
                eventRowId(o),
                uid: o.event.uid,
                hidden: () => hidden(s.$1),
                open: (mode) async {
                  await state.openNote(o.event.uid, mode: mode);
                  onPick?.call();
                },
              ),
            for (final k in tasks[s.$1]!)
              NavEntry(
                'task-row-${k.uid}',
                uid: k.uid,
                hidden: () => hidden(s.$1),
                open: (mode) async {
                  await state.openTask(k.uid, mode: mode);
                  onPick?.call();
                },
              ),
          ],
        ]);
        return SidePanelFrame(
          key: const Key('events-panel'),
          title: const SidePanelTitle('Events'),
          actions: state.eventsEditable
              ? IconAction(
                  compact: true,
                  key: const Key('new-event'),
                  tooltip: 'New event',
                  icon: FLucideIcons.plus,
                  onPress: () async {
                    final uid = await showNewEventDialog(
                      context,
                      state,
                      personal: !scoped,
                    );
                    if (uid == null) return;
                    await state.clickEvent(uid);
                    onPick?.call();
                  },
                )
              : null,
          body: PanelTagsDrawer(
            keyPrefix: 'events-tags',
            tags: state.eventTags,
            selected: state.eventTagFilter,
            onSelect: state.setEventTagFilter,
            expanded: state.eventTagsExpanded,
            onExpandedChange: state.setEventTagsOpen,
            body: ListView(
              key: const Key('events-view'),
              scrollCacheExtent: navCacheExtent,
              padding: pagePadding(context),
              children: [
                ?dayBlock,
                // Nothing to list at all: no events and no dated tasks
                // (either would be shown below).
                if ((scoped
                            ? state.filteredEvents
                            : state.filteredPersonalEvents)
                        .isEmpty &&
                    tasks.values.every((l) => l.isEmpty))
                  EmptyState(
                    'No events yet',
                    key: const Key('events-empty'),
                    padding: EdgeInsets.all(t.space.md),
                  )
                else if (!shown)
                  EmptyState(
                    'Nothing in sight',
                    key: const Key('events-none'),
                    padding: EdgeInsets.all(t.space.md),
                  ),
                for (final s in sections)
                  if (s.$3.isNotEmpty ||
                      tasks[s.$1]!.isNotEmpty ||
                      s.$1 == selectedSection)
                    Padding(
                      padding: EdgeInsets.only(top: t.space.cardGap),
                      child: CollapsibleSection(
                        id: 'events-${s.$1}',
                        title: s.$2,
                        upper: false,
                        count: s.$3.length + tasks[s.$1]!.length,
                        prefs: state.prefs,
                        prefKey: 'davdart.events.${s.$1}.collapsed.v1',
                        headerPadding: EdgeInsets.all(t.space.xs),
                        collapsed: collapsedFor(s.$1),
                        onChanged: homeDay == null
                            ? null
                            : (v) => state.setCalendarSectionCollapsed(s.$1, v),
                        highlight: s.$1 == selectedSection,
                        trailing:
                            s.$1 == selectedSection && pinnedAdds.isNotEmpty
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: pinnedAdds,
                              )
                            : null,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (final o in s.$3)
                              NavRow(
                                key: ValueKey('nav-${eventRowId(o)}'),
                                nav: state.nav,
                                list: 'events',
                                id: eventRowId(o),
                                child: AgendaRow(
                                  key: eventRowKey(o),
                                  state: state,
                                  entry: AgendaEntry.event(o),
                                  showDay: s.$1 == 'upcoming' || s.$1 == 'past',
                                  onOpen: onPick,
                                ),
                              ),
                            for (final k in tasks[s.$1]!)
                              NavRow(
                                key: ValueKey('nav-task-row-${k.uid}'),
                                nav: state.nav,
                                list: 'events',
                                id: 'task-row-${k.uid}',
                                child: AgendaRow(
                                  key: Key('task-row-${k.uid}'),
                                  state: state,
                                  entry: AgendaEntry.task(k, taskDueDay(k)!),
                                  showDay: s.$1 == 'upcoming' || s.$1 == 'past',
                                  onOpen: onPick,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
          ),
        );
      },
    );
  }
}
