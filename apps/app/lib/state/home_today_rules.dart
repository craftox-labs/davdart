import 'package:davdart/davdart.dart';

import 'event_rules.dart';
import 'task_list_rules.dart';
import 'workspace_stats.dart' show UpcomingItem;

/// How many projects the Today dock shows.
const dockLimit = 8;

/// What the Today page lists, from the viewer's own items and every visible
/// event: [overdue] (oldest first), [today] (one agenda, untimed first, then
/// by time) and [next] (tomorrow through day seven, by day then time).
class TodayPlan {
  const TodayPlan({
    required this.overdue,
    required this.today,
    required this.next,
    required this.dueToday,
  });
  final List<TaskListEntry> overdue;
  final List<UpcomingItem> today, next;

  /// Items (not events) due today, the summary line's count.
  final int dueToday;
}

/// Splits [entries] (the My issues rows, see [tasksViewEntries]) and [events]
/// into the Today page's sections. Only entries assigned to the viewer
/// ([TaskListEntry.mine]) count; finished ones never do. [openSpaceId] names
/// the Space of an entry without one; [spaceLabel] gives the label a row
/// shows for a Space ('' for none).
TodayPlan planToday({
  required Iterable<TaskListEntry> entries,
  required Iterable<({String spaceId, Event item})> events,
  required String openSpaceId,
  required String Function(String spaceId) spaceLabel,
  required DateTime now,
  int days = 7,
}) {
  final today = wallDay(wallNow(now));
  final mine = [
    for (final e in entries)
      if (e.mine && e.bucket != DueBucket.done) e,
  ];
  UpcomingItem itemOf(TaskListEntry e) {
    final space = e.spaceId ?? openSpaceId;
    final label = spaceLabel(space);
    return UpcomingItem(
      uid: e.uid,
      title: e.title,
      isEvent: false,
      isCard: e.isCard,
      day: e.due!,
      at: e.due!,
      spaceId: space,
      project: label.isEmpty ? null : label,
    );
  }

  final overdue = [
    for (final e in mine)
      if (e.bucket == DueBucket.overdue) e,
  ]..sort(compareTaskEntries);
  final todayItems = <UpcomingItem>[
    for (final e in mine)
      if (e.bucket == DueBucket.today) itemOf(e),
  ];
  final next = <UpcomingItem>[
    for (final e in mine)
      if (e.bucket == DueBucket.week) itemOf(e),
  ];
  final dueToday = todayItems.length;
  final to = today.add(Duration(days: days + 1));
  for (final (:spaceId, item: ev) in events) {
    final label = spaceLabel(spaceId);
    for (final o in ev.occurrences(today, to)) {
      if (o.isCancelled) continue;
      final day = wallDay(o.start);
      final i = UpcomingItem(
        uid: ev.uid,
        title: o.summary,
        isEvent: true,
        day: day,
        at: o.start,
        timed: !ev.allDay,
        spaceId: spaceId,
        project: label.isEmpty ? null : label,
      );
      if (day.isAfter(today)) {
        next.add(i);
      } else {
        todayItems.add(i);
      }
    }
  }
  int byWhen(UpcomingItem a, UpcomingItem b) {
    final c = a.day.compareTo(b.day);
    if (c != 0) return c;
    // Untimed (tasks, cards, all-day events) lead; then by start.
    if (a.timed != b.timed) return a.timed ? 1 : -1;
    final t = a.at.compareTo(b.at);
    if (t != 0) return t;
    if (a.isEvent != b.isEvent) return a.isEvent ? -1 : 1;
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

  return TodayPlan(
    overdue: overdue,
    today: todayItems..sort(byWhen),
    next: next..sort(byWhen),
    dueToday: dueToday,
  );
}

/// A project of the dock: the Space it lives in and its uid.
typedef DockKey = ({String spaceId, String uid});

/// The dock's order: [pins] first (in pin order), then the recents of every
/// Space interleaved by rank (each Space's newest first, then second...),
/// skipping pinned and repeated ones. Only [live] keys count (a project that
/// is gone leaves the dock). At most [limit].
List<DockKey> dockOrder({
  required List<DockKey> pins,
  required Map<String, List<String>> recents,
  required bool Function(DockKey) live,
  int limit = dockLimit,
}) {
  final out = <DockKey>[];
  void add(DockKey k) {
    if (out.length < limit && live(k) && !out.contains(k)) out.add(k);
  }

  pins.forEach(add);
  final rank = recents.values.fold<int>(
    0,
    (m, l) => l.length > m ? l.length : m,
  );
  for (var r = 0; r < rank; r++) {
    for (final e in recents.entries) {
      if (r < e.value.length) add((spaceId: e.key, uid: e.value[r]));
    }
  }
  return out;
}
