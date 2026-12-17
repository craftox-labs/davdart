import 'package:davdart/davdart.dart';

import 'event_rules.dart';
import 'project_status.dart';
import 'task_rules.dart';

/// One unit of work: a task, or a note whose header carries a status (a board
/// item). The one definition behind the Portfolio, the Projects panel and the
/// project page; canceled ones never become items.
class WorkItem {
  const WorkItem({
    required this.uid,
    required this.title,
    required this.status,
    this.task,
    this.noteDue,
  });
  final String uid, title;

  /// The canonical status word, or the raw word when it is not one of them.
  final String status;

  /// The task behind the item; null for a status note.
  final Task? task;

  /// A status note's (card's) due day from its header, or null.
  final DateTime? noteDue;

  bool get done => status == 'done';
  bool overdueAt(DateTime now) {
    if (done) return false;
    final t = task;
    if (t != null) return isTaskOverdue(t, now);
    final d = noteDue;
    return d != null && d.isBefore(wallDay(wallNow(now)));
  }

  /// The due day of an open task or card, or null.
  DateTime? get due => done
      ? null
      : task == null
      ? noteDue
      : task!.isClosed
      ? null
      : taskDueDay(task!);
}

/// The work items of [tasks] and [notes] (structural notes and status-less
/// non-card notes are not items; canceled ones are left out).
List<WorkItem> workItems(Iterable<Task> tasks, Iterable<Note> notes) => [
  for (final t in tasks)
    WorkItem(
      uid: t.uid,
      title: t.summary,
      status: canonicalStatus(t.boardStatus) ?? t.boardStatus,
      task: t,
    ),
  for (final n in notes)
    if (!isStructuralNote(n))
      // A card with no status line counts in the board's first column.
      if (PlanItem.fromNote(n).status ??
              (isCard(n) ? allowedStatuses.first : null)
          case final w?)
        WorkItem(
          uid: n.uid,
          title: n.summary,
          status: canonicalStatus(w) ?? w,
          noteDue: PlanItem.fromNote(n).due,
        ),
].where((i) => i.status != 'canceled').toList();

/// A project's work counts: all items, done, open and overdue.
class ProjectRow {
  const ProjectRow({
    required this.uid,
    required this.name,
    required this.total,
    required this.done,
    required this.open,
    required this.overdue,
  });

  /// Counts [items] (already the project's own): the single counting rule of
  /// the Portfolio and the project page.
  factory ProjectRow.of(
    String uid,
    String name,
    Iterable<WorkItem> items,
    DateTime now,
  ) {
    var total = 0, done = 0, overdue = 0;
    for (final i in items) {
      total++;
      if (i.done) {
        done++;
      } else if (i.overdueAt(now)) {
        overdue++;
      }
    }
    return ProjectRow(
      uid: uid,
      name: name,
      total: total,
      done: done,
      open: total - done,
      overdue: overdue,
    );
  }

  final String uid, name;
  final int total, done, open, overdue;

  /// The status the project's items give it.
  ProjectStatus get status => ProjectStatus.of(total: total, finished: done);
}

/// A task due or an event starting soon, across the workspace.
class UpcomingItem {
  const UpcomingItem({
    required this.uid,
    required this.title,
    required this.isEvent,
    required this.day,
    required this.at,
    this.timed = false,
    this.project,
    this.isCard = false,
    this.spaceId,
  });
  final String uid, title;

  /// A card (a status note), not a task.
  final bool isCard;

  /// The Space the item lives in, when the list spans Spaces.
  final String? spaceId;

  /// Unique among the items of one list: a recurring event has one item per
  /// occurrence, so the uid alone repeats.
  String get id => '${isEvent ? 'e' : 't'}-$uid-${at.toIso8601String()}';

  /// The occurrence's start (a task's due day).
  final DateTime at;
  final bool isEvent;

  /// The wall day (UTC-flagged midnight).
  final DateTime day;

  /// True for an event with a start time (not all-day); [at] is then its
  /// wall-clock start.
  final bool timed;

  /// The project's name; null for an item outside any project.
  final String? project;
}

/// What is coming up across a project or the workspace: due tasks and cards
/// and event occurrences from today for seven days, soonest first. Pure: no
/// state, no clock but [now]; canceled items are left out.
class WorkspaceStats {
  const WorkspaceStats({required this.upcoming});
  final List<UpcomingItem> upcoming;

  /// The fixed status set of the bars, in order (see [foldStatus]).
  static const statusOrder = ['backlog', 'todo', 'doing', 'review', 'done'];

  static const upcomingLimit = 6;

  /// [projects] name the projects an item sits under ([projectOf] gives the
  /// project uid, null: none). [events] are all the workspace's events.
  factory WorkspaceStats.compute({
    required Iterable<({String uid, String name})> projects,
    required Iterable<Task> tasks,
    required Iterable<Note> notes,
    required Iterable<Event> events,
    required String? Function(String uid) projectOf,
    required DateTime now,
  }) {
    final today = wallDay(wallNow(now));
    final names = {for (final p in projects) p.uid: p.name};
    String? projectNameOf(String uid) => names[projectOf(uid)];

    final upcoming = <UpcomingItem>[];
    for (final i in workItems(tasks, notes)) {
      final d = i.due;
      if (d != null && !d.isBefore(today)) {
        upcoming.add(
          UpcomingItem(
            uid: i.uid,
            title: i.title,
            isEvent: false,
            day: d,
            at: d,
            project: projectNameOf(i.uid),
          ),
        );
      }
    }

    final to = today.add(const Duration(days: 7));
    for (final e in events) {
      for (final o in e.occurrences(today, to)) {
        if (o.isCancelled) continue;
        upcoming.add(
          UpcomingItem(
            uid: e.uid,
            title: o.summary,
            isEvent: true,
            day: wallDay(o.start),
            at: o.start,
            timed: !e.allDay,
            project: projectNameOf(e.uid),
          ),
        );
      }
    }
    upcoming.sort((a, b) {
      final c = a.day.compareTo(b.day);
      if (c != 0) return c;
      // By start time within a day: tasks and all-day events (midnight) lead.
      final t = a.at.compareTo(b.at);
      if (t != 0) return t;
      if (a.isEvent != b.isEvent) return a.isEvent ? -1 : 1;
      return a.title.compareTo(b.title);
    });
    return WorkspaceStats(upcoming: upcoming.take(upcomingLimit).toList());
  }

  /// The one counting rule for the bars: folds blocked into doing and unknown
  /// words into todo.
  static String foldStatus(String s) =>
      s == 'blocked' ? 'doing' : (statusOrder.contains(s) ? s : 'todo');
}
