import 'dart:async';

import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/home_calendar_rules.dart';
import '../state/event_rules.dart';
import '../state/note_drag.dart';
import '../state/task_list_rules.dart' show DueBucket;
import '../state/task_rules.dart';
import 'chips.dart';
import 'dot_badge.dart';
import 'drag_drop.dart';
import 'empty_state.dart';
import 'event_menu.dart';
import 'overflow_tip.dart';
import 'section_card.dart';
import 'section_label.dart';
import 'app_row.dart';
import 'task_parts.dart' show dueDayLabel;
import 'theme.dart';
import 'workspace_avatar.dart';

/// The key of an agenda row: `event-row-<uid>`, with `@<yyyymmddThhmm>` of
/// the start added for a repeating event (each of its occurrences has a row;
/// an override moved onto another instance's day still differs by time). An
/// occurrence replaced by an override and the one it was moved onto cannot
/// share a start, but an exact tie gets the original instance id added.
String eventRowId(EventOccurrence o) {
  if (!o.event.isRecurring) return 'event-row-${o.event.uid}';
  final s = o.start;
  String t(int n) => n.toString().padLeft(2, '0');
  final at = '${s.year}${t(s.month)}${t(s.day)}T${t(s.hour)}${t(s.minute)}';
  final id = o.isOverride ? '#${o.recurrenceId?.value ?? ''}' : '';
  return 'event-row-${o.event.uid}@$at$id';
}

/// The key of an event's row on the calendar's agenda.
Key eventRowKey(EventOccurrence o) => Key(eventRowId(o));

/// One row of an agenda: an event occurrence, or a task due on [day]. Both
/// kinds share [AgendaRow], so an agenda never grows a second row shape.
class AgendaEntry {
  AgendaEntry.event(EventOccurrence this.occurrence)
    : task = null,
      day = wallDay(occurrence.start);

  /// A task, and the day it is due (a task with a time is due on that day).
  AgendaEntry.task(Task this.task, DateTime due)
    : occurrence = null,
      day = wallDay(due);

  final EventOccurrence? occurrence;
  final Task? task;

  /// The day the row stands on: an event's start day, a task's due day.
  final DateTime day;

  bool get isEvent => occurrence != null;
  String get uid => occurrence?.event.uid ?? task!.uid;
  String get title => occurrence?.summary ?? task!.summary;
  DateTime get start => occurrence?.start ?? task!.due?.localWall ?? day;
  bool get allDay => occurrence?.allDay ?? task!.due?.allDay ?? false;
}

/// A run of the agenda under one heading: Overdue, Today, Tomorrow or Upcoming.
class AgendaSection {
  const AgendaSection(this.id, this.label, this.rows);
  final String id;
  final String label;
  final List<AgendaEntry> rows;
}

/// The agenda's groups from [now]: Overdue, Today, Tomorrow and Upcoming (the
/// rest of [days]), empty groups left out.
///
/// The rows are the ones an occurrence starts on (a multi-day event is not
/// repeated on every day it covers) plus open tasks on their due day; a task
/// due before today is still open and has its own Overdue group. Closed tasks, tasks
/// without a due date and past events stay out: the calendar itself shows
/// those. [events] and [tasks] are the caller's already-narrowed source, so a
/// searched or filtered calendar feeds a searched or filtered agenda.
List<AgendaSection> agendaSections({
  required Iterable<Event> events,
  required Iterable<Task> tasks,
  required DateTime now,
  int days = 30,
}) {
  final today = wallDay(wallNow(now));
  final limit = today.add(Duration(days: days));
  final rows = <AgendaEntry>[
    for (final g in upcomingGroups(events, now, days))
      for (final o in g.items) AgendaEntry.event(o),
    for (final k in tasks)
      if (!k.isClosed)
        for (final due in [?taskDueDay(k)])
          if (!due.isAfter(limit)) AgendaEntry.task(k, due),
  ]..sort(_byRow);
  final out = <AgendaSection>[];
  for (final (id, label) in [
    ('overdue', DueBucket.overdue.label),
    ('today', DueBucket.today.label),
    ('tomorrow', 'Tomorrow'),
    ('upcoming', 'Upcoming'),
  ]) {
    final run = [
      for (final r in rows)
        if (_bucketOf(r.day, today) == id) r,
    ];
    if (run.isNotEmpty) out.add(AgendaSection(id, label, run));
  }
  return out;
}

/// Which group a row on [day] belongs to, from [today].
String _bucketOf(DateTime day, DateTime today) {
  final d = day.difference(today).inDays;
  return d < 0
      ? 'overdue'
      : d == 0
      ? 'today'
      : (d == 1 ? 'tomorrow' : 'upcoming');
}

/// Row order in a group: by day, all-day first, then by start, then by title.
int _byRow(AgendaEntry a, AgendaEntry b) {
  final byDay = a.day.compareTo(b.day);
  if (byDay != 0) return byDay;
  if (a.allDay != b.allDay) return a.allDay ? -1 : 1;
  final byStart = a.start.compareTo(b.start);
  if (byStart != 0) return byStart;
  return a.title.compareTo(b.title);
}

/// The key of an [AgendaEntry]'s row on the calendar page's agenda.
Key agendaRowKey(AgendaEntry e) {
  final o = e.occurrence;
  return Key('agenda-${o == null ? 'task-${e.uid}' : eventRowId(o)}');
}

/// The calendar page's agenda: Today, Tomorrow and Upcoming as rows of one
/// [SectionCard]. It stands beside or below the month grid (the calendar page
/// places it) and reads the same search and Filter as the grid, so the two
/// never disagree. Past is left out, and it never pins the picked day: the
/// day card is the picked day's own surface.
class AgendaCard extends StatelessWidget {
  const AgendaCard({
    super.key,
    required this.state,
    required this.events,
    required this.tasks,
    required this.now,
    this.days = 30,
    this.feed,
  });

  final AppState state;

  /// Home's Calendar source, when the rows belong to several workspaces.
  final HomeCalendarFeed? feed;

  /// The calendar's own source, already narrowed by its search and Filter.
  final List<Event> events;
  final List<Task> tasks;

  /// The moment the agenda starts from (the calendar's own clock).
  final DateTime now;

  /// How many days the agenda runs for.
  final int days;

  @override
  Widget build(BuildContext context) {
    final sections = agendaSections(
      events: events,
      tasks: tasks,
      now: now,
      days: days,
    );
    // An overdue task needs its day: "Due" alone would not say when.
    final today = wallDay(wallNow(now));
    return SectionCard(
      key: const Key('calendar-agenda'),
      title: 'Agenda',
      children: [
        if (sections.isEmpty)
          EmptyState(
            EmptyText.nothingComingUp,
            key: const Key('calendar-agenda-empty'),
          )
        else
          for (final s in sections) ...[
            SectionLabel(s.label, upper: false, textKey: Key('agenda-${s.id}')),
            for (final e in s.rows)
              AgendaRow(
                key: agendaRowKey(e),
                state: state,
                feed: feed,
                entry: e,
                now: now,
                showDay: s.id == 'upcoming' || e.day.isBefore(today),
              ),
          ],
      ],
    );
  }
}

/// The one agenda row: an event occurrence or a task due that day, in the same
/// shape — the time (or "All day" / "Due") in a fixed column, the item's
/// project mark, the title, then a second line (an event's location, or the
/// task's own marker) with the unseen dot, the assignee and the repeat mark at
/// the end. A cancelled event is struck through; a task's time turns red while
/// it is overdue. An event drags onto a Space and opens its menu on a right
/// click; either kind opens on a press.
///
/// The calendar page's agenda and its picked-day card both build their rows
/// from it.
class AgendaRow extends StatelessWidget {
  const AgendaRow({
    super.key,
    required this.state,
    required this.entry,
    this.showDay = false,
    this.onOpen,
    this.feed,
    this.now,
  });

  final AppState state;

  /// The calendar's own clock (the wall day names a month relative to it);
  /// null: the real one.
  final DateTime? now;

  /// Home's Calendar source: the row opens in, and takes the colour of, its
  /// own workspace.
  final HomeCalendarFeed? feed;
  final AgendaEntry entry;

  /// Shows the row's day above its time (the Upcoming groups, and a picked
  /// day's card).
  final bool showDay;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final o = entry.occurrence;
    final task = entry.task;
    final uid = entry.uid;
    final muted = t.type.captionStyle.copyWith(color: t.muted);
    final cancelled = o?.isCancelled ?? false;
    final overdue = task != null && isTaskOverdue(task, DateTime.now());
    final selected =
        state.peekUid == uid ||
        state.mainEventUid == uid ||
        state.selectedTaskUid == uid;
    final workspaceName = state.hasManySpaces
        ? state.spaceName(feed?.spaceOf[uid] ?? '')
        : null;
    // The shared due-day wording: the month once it is not this month.
    final dayText = dueDayLabel(entry.day, now ?? DateTime.now());

    final space = feed?.spaceOf[uid];
    final otherSpace =
        space != null && space.isNotEmpty && space != state.currentSpaceId;

    final otherAssignee = o == null ? null : assigneeOf(o.event.extraLines);

    void press() {
      unawaited(
        state.clickItemIn(feed?.spaceOf[uid], uid, event: entry.isEvent),
      );
      onOpen?.call();
    }

    final row = AppRow(
      selected: selected,
      onPress: press,
      child: Row(
        // Phone: the time, mark, title and repeat mark share one centre line
        // (the rows are touch height), as the other list rows do.
        crossAxisAlignment: narrowLayout(context)
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: t.sizes.eventTime,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (showDay)
                  // A day in another year carries the year: wrap in the
                  // fixed lead column rather than ellipsize it, so the
                  // title column keeps its width and its alignment.
                  OverflowTip(
                    dayText,
                    textKey: Key(
                      '${entry.isEvent ? 'event' : 'task'}-day-$uid',
                    ),
                    style: muted,
                    maxLines: 2,
                    overflow: TextOverflow.clip,
                  ),
                OverflowTip(
                  entry.isEvent
                      ? (o!.allDay ? 'All day' : timeLabel(o.start))
                      : (task!.due != null && !task.due!.allDay
                            ? timeLabel(task.due!.localDay ?? entry.day)
                            : 'Due'),
                  textKey: Key('${entry.isEvent ? 'event' : 'task'}-time-$uid'),
                  style: overdue ? muted.copyWith(color: t.dangerTone) : muted,
                ),
              ],
            ),
          ),
          SizedBox(width: t.space.cardGap),
          Expanded(
            child: Row(
              crossAxisAlignment: narrowLayout(context)
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.start,
              children: [
                _ProjectMark(state: state, feed: feed, uid: uid),
                SizedBox(width: t.space.inlineGapTight),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      OverflowTip(
                        entry.title.isEmpty ? '(no title)' : entry.title,
                        style: entry.isEvent && cancelled
                            ? t.type.strikethrough.copyWith(color: t.muted)
                            : null,
                      ),
                      if (entry.isEvent) ...[
                        if (o!.location.isNotEmpty)
                          OverflowTip(
                            o.location,
                            textKey: Key('event-location-$uid'),
                            style: muted,
                          ),
                      ] else
                        const _TaskMark(),
                      // Home's rows come from several workspaces: the name
                      // is the key to the colour mark.
                      if (feed != null && workspaceName != null)
                        OverflowTip(
                          workspaceName,
                          textKey: Key('agenda-workspace-$uid'),
                          style: muted,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (entry.isEvent) ...[
            // Unseen marks are the open Space's alone; another Space's row
            // reads its assignee from the item itself.
            if (!otherSpace) UnseenDot(state: state, uid: uid),
            if (!otherSpace)
              AssigneeLabel(state: state, uid: uid)
            else if (otherAssignee != null)
              AssigneeLabel(state: state, uid: uid, name: otherAssignee),
          ],
          if (o?.event.isRecurring ?? false) ...[
            SizedBox(width: t.space.inlineGap),
            Padding(
              padding: EdgeInsets.only(
                top: narrowLayout(context) ? 0 : t.space.lineNudge,
              ),
              child: Icon(
                FLucideIcons.repeat,
                key: Key('event-repeat-$uid'),
                size: t.icons.sm,
                color: t.muted,
              ),
            ),
          ],
        ],
      ),
    );

    // Another workspace's event has no menu or drag from here.
    if (!entry.isEvent || feed != null) return row;
    return EventContextMenu(
      state: state,
      uid: uid,
      onOpen: onOpen,
      child: NoteDraggable(
        uid: uid,
        source: NoteDragSource.list,
        label: entry.title,
        child: row,
      ),
    );
  }
}

/// A task's second line: the kind mark, so a due task reads as one.
class _TaskMark extends StatelessWidget {
  const _TaskMark();

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final muted = t.type.captionStyle.copyWith(color: t.muted);
    return Row(
      children: [
        Icon(FLucideIcons.listChecks, size: t.icons.sm, color: t.muted),
        SizedBox(width: t.space.inlineGapTight),
        Text('Task', style: muted),
      ],
    );
  }
}

/// The agenda row's leading mark: a dot in the item's project colour before
/// its title, with the gutter kept (but empty) when the item is outside any
/// project, so the titles of a day's rows stay in one column whichever
/// project they belong to.
class _ProjectMark extends StatelessWidget {
  const _ProjectMark({required this.state, required this.uid, this.feed});

  final AppState state;
  final HomeCalendarFeed? feed;
  final String uid;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final colour = feed == null
        ? projectColourOf(state, t, uid)
        : feedColourOf(state, feed!, t, uid);
    return SizedBox(
      width: t.sizes.calendarDot,
      child: colour == null
          ? null
          : StatusDot(null, color: colour.solid, size: t.sizes.calendarDot),
    );
  }
}
