import 'package:davdart/davdart.dart';

import 'event_rules.dart' show wallNow;

/// Why a task cannot be completed here yet, or null when it can. Repeating
/// tasks need recurrence handling (advancing the due date, keeping history)
/// that is not built; completing one now would end the whole series.
String? taskCompletionBlocker(Task t) => t.isRecurring
    ? 'This task repeats. Completing repeating tasks is not supported yet.'
    : null;

/// The stored priority number of a bucket name (RFC 5545: 1 high, 5 medium,
/// 9 low), or null for none. The pickers' counterpart is [priorityBucket].
int? priorityOfBucket(String? b) => switch (b) {
  'high' => 1,
  'medium' => 5,
  'low' => 9,
  _ => null,
};

DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);

/// The calendar day a task is due in the viewer's zone (a UTC-flagged date,
/// time of day dropped), or null without a due date.
///
/// All-day and floating dues keep their own date. A `Z` or TZID time is
/// converted to the viewer's zone first (`ICalDate.localDay`).
DateTime? taskDueDay(Task t) => t.due?.localDay;

/// Open and past due at [now].
///
/// - All-day: overdue from the viewer's next local day.
/// - Timed (`Z`, TZID, or floating read in the viewer's zone): compared as an
///   instant.
bool isTaskOverdue(Task t, DateTime now) {
  final d = t.due;
  final w = d?.wall;
  if (t.isClosed || d == null || w == null) return false;
  if (d.allDay) return _day(wallNow(now)).isAfter(w);
  final i = d.toInstant();
  return i != null && now.toUtc().isAfter(i);
}

/// Open and due on the user's current day (see [taskDueDay]).
bool isTaskDueToday(Task t, DateTime now) {
  if (t.isClosed) return false;
  final d = taskDueDay(t);
  return d != null && d == _day(wallNow(now));
}

/// Sort key for due dates: the due day, then the wall clock.
int compareTasks(Task a, Task b, DateTime now) {
  final ao = isTaskOverdue(a, now), bo = isTaskOverdue(b, now);
  if (ao != bo) return ao ? -1 : 1;
  final aw = a.due?.localWall, bw = b.due?.localWall;
  if (aw != null && bw != null) {
    final c = aw.compareTo(bw);
    if (c != 0) return c;
  } else if (aw != null) {
    return -1;
  } else if (bw != null) {
    return 1;
  }
  int pri(Task t) => (t.priority == null || t.priority == 0) ? 10 : t.priority!;
  final p = pri(a).compareTo(pri(b));
  if (p != 0) return p;
  return a.summary.toLowerCase().compareTo(b.summary.toLowerCase());
}

/// [existing] moved to [day], keeping its time of day (an all-day one stays
/// all-day).
ICalDate dueOnDay(DateTime day, ICalDate existing) {
  final d = ICalDate.date(day.year, day.month, day.day);
  if (existing.allDay) return d;
  final l = existing.localWall;
  if (l == null) return d;
  return ICalDate.fromLocalWall(
    DateTime.utc(day.year, day.month, day.day, l.hour, l.minute, l.second),
    existing,
  );
}

/// The due date a start of [start] calls for: [due] itself unless the start
/// falls after it, then the due moves to the start's day.
ICalDate? dueAfterStart(ICalDate? due, ICalDate? start) {
  if (due == null || start == null) return due;
  final s = start.localDay, d = due.localDay;
  if (s == null || d == null || !s.isAfter(d)) return due;
  return dueOnDay(s, due);
}

/// The due value for a picked viewer-zone day. With a timed [existing] value
/// the local time of day stays and the flavour is kept (Z stays Z, a TZID
/// stays in its zone, floating stays floating). Otherwise all-day.
ICalDate dueOfDay(DateTime d, [ICalDate? existing]) {
  final day = ICalDate.date(d.year, d.month, d.day);
  if (existing == null || existing.allDay) return day;
  final l = existing.localWall;
  if (l == null) return day;
  return ICalDate.fromLocalWall(
    DateTime.utc(d.year, d.month, d.day, l.hour, l.minute, l.second),
    existing,
  );
}
