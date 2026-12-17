import 'package:davdart/davdart.dart';

import 'event_rules.dart';
import 'project_status.dart';
import 'task_rules.dart';

/// A project's derived health in the Portfolio table.
enum ProjectHealth { active, atRisk, completed, empty }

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

/// One Portfolio row: a project's task counts, next due day and health.
class ProjectRow {
  const ProjectRow({
    required this.uid,
    required this.name,
    required this.total,
    required this.done,
    required this.open,
    required this.overdue,
    required this.nextDue,
    this.byStatus = const {},
  });

  /// Counts [items] (already the project's own): the single counting rule of
  /// the Portfolio and the Projects panel.
  factory ProjectRow.of(
    String uid,
    String name,
    Iterable<WorkItem> items,
    DateTime now,
  ) {
    final today = wallDay(wallNow(now));
    var total = 0, done = 0, overdue = 0;
    DateTime? next;
    final by = <String, int>{};
    for (final i in items) {
      total++;
      by[i.status] = (by[i.status] ?? 0) + 1;
      if (i.done) {
        done++;
        continue;
      }
      if (i.overdueAt(now)) overdue++;
      final d = i.due;
      if (d != null &&
          !d.isBefore(today) &&
          (next == null || d.isBefore(next))) {
        next = d;
      }
    }
    return ProjectRow(
      uid: uid,
      name: name,
      total: total,
      done: done,
      open: total - done,
      overdue: overdue,
      nextDue: next,
      byStatus: by,
    );
  }

  final String uid, name;
  final int total, done, open, overdue;

  /// Items per status word as [WorkItem.status] has it.
  final Map<String, int> byStatus;

  /// The earliest due day (today or later) of an open task, or null.
  final DateTime? nextDue;

  double get progress => total == 0 ? 0 : done / total;
  int get percent => (progress * 100).round();

  /// The status the project's tasks give it (shared with the project page).
  ProjectStatus get status => ProjectStatus.of(total: total, finished: done);

  /// Empty without tasks, At risk with any overdue, Completed when every task
  /// is done, else Active.
  ProjectHealth get health => total == 0
      ? ProjectHealth.empty
      : overdue > 0
      ? ProjectHealth.atRisk
      : done == total
      ? ProjectHealth.completed
      : ProjectHealth.active;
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

/// The Workspace Overview's numbers, computed from the workspace's own items.
/// Pure: no state, no clock but [now]. Canceled tasks are left out of every
/// count (as the project page does).
class WorkspaceStats {
  const WorkspaceStats({
    required this.projects,
    required this.completedProjects,
    required this.taskTotal,
    required this.taskOpen,
    required this.taskDone,
    required this.onlyTaskTotal,
    required this.onlyTaskOpen,
    required this.eventsThisWeek,
    required this.byStatus,
    required this.upcoming,
  });

  /// Portfolio rows in the order of the input folders.
  final List<ProjectRow> projects;
  final int completedProjects;
  final int taskTotal, taskOpen, taskDone;

  /// Tasks alone (no cards): what the Tasks page lists.
  final int onlyTaskTotal, onlyTaskOpen;

  /// Event occurrences from today for seven days.
  final int eventsThisWeek;

  /// Tasks per status in [statusOrder], zero counts kept.
  final Map<String, int> byStatus;
  final List<UpcomingItem> upcoming;

  /// Done share of all tasks, whole percent (0 without tasks).
  int get completionRate =>
      taskTotal == 0 ? 0 : (taskDone * 100 / taskTotal).round();

  /// Share of [status] among all tasks, whole percent.
  int percentOf(String status) =>
      taskTotal == 0 ? 0 : ((byStatus[status] ?? 0) * 100 / taskTotal).round();

  /// The fixed status set of the bar, in order (see [foldStatus]).
  static const statusOrder = ['backlog', 'todo', 'doing', 'review', 'done'];

  static const upcomingLimit = 6;

  /// [projects] are the folders (one row each). The work items are the
  /// workspace's [tasks] plus its status notes (a note whose header carries a
  /// status is a board item; the Projects index counts them the same way).
  /// [projectOf] gives the project uid an item sits under (null: none).
  /// [events] are all the workspace's events.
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

    final items = workItems(tasks, notes);
    final rows = <ProjectRow>[
      for (final p in projects)
        ProjectRow.of(
          p.uid,
          p.name,
          items.where((i) => projectOf(i.uid) == p.uid),
          now,
        ),
    ];

    final by = {for (final s in statusOrder) s: 0};
    var total = 0, done = 0, tasksAll = 0, tasksOpen = 0;
    final upcoming = <UpcomingItem>[];
    for (final i in items) {
      total++;
      if (i.task != null) {
        tasksAll++;
        if (!i.done) tasksOpen++;
      }
      final s = foldStatus(i.status);
      by[s] = by[s]! + 1;
      if (i.done) {
        done++;
        continue;
      }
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
    var week = 0;
    for (final e in events) {
      for (final o in e.occurrences(today, to)) {
        if (o.isCancelled) continue;
        week++;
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

    return WorkspaceStats(
      projects: rows,
      completedProjects: rows
          .where((r) => r.health == ProjectHealth.completed)
          .length,
      taskTotal: total,
      taskOpen: total - done,
      taskDone: done,
      onlyTaskTotal: tasksAll,
      onlyTaskOpen: tasksOpen,
      eventsThisWeek: week,
      byStatus: by,
      upcoming: upcoming.take(upcomingLimit).toList(),
    );
  }

  /// The one counting rule for the bar: folds blocked into doing and unknown
  /// words into todo.
  static String foldStatus(String s) =>
      s == 'blocked' ? 'doing' : (statusOrder.contains(s) ? s : 'todo');
}
