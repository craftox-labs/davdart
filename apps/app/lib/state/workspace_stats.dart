import 'package:davdart/davdart.dart';

import 'event_rules.dart';
import 'task_rules.dart';

/// A project's derived health in the Portfolio table.
enum ProjectHealth { active, atRisk, completed, empty }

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
  });
  final String uid, name;
  final int total, done, open, overdue;

  /// The earliest due day (today or later) of an open task, or null.
  final DateTime? nextDue;

  double get progress => total == 0 ? 0 : done / total;
  int get percent => (progress * 100).round();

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
    this.project,
  });
  final String uid, title;
  final bool isEvent;

  /// The wall day (UTC-flagged midnight).
  final DateTime day;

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
    required this.eventsThisWeek,
    required this.byStatus,
    required this.upcoming,
  });

  /// Portfolio rows in the order of the input folders.
  final List<ProjectRow> projects;
  final int completedProjects;
  final int taskTotal, taskOpen, taskDone;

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

  /// The fixed status set of the bar: blocked folds into doing, unknown words
  /// into todo.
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

    // One shape for both kinds: status word, due day, overdue.
    final items =
        <
              ({
                String uid,
                String title,
                String status,
                DateTime? due,
                bool overdue,
                bool isTask,
              })
            >[
              for (final t in tasks)
                (
                  uid: t.uid,
                  title: t.summary,
                  status: canonicalStatus(t.boardStatus) ?? 'todo',
                  due: t.isClosed ? null : taskDueDay(t),
                  overdue: isTaskOverdue(t, now),
                  isTask: true,
                ),
              for (final n in notes)
                if (!isStructuralNote(n))
                  if (PlanItem.fromNote(n).status case final w?)
                    (
                      uid: n.uid,
                      title: n.summary,
                      status: canonicalStatus(w) ?? 'todo',
                      due: null,
                      overdue: false,
                      isTask: false,
                    ),
            ]
            .where((i) => i.status != 'canceled')
            .toList();

    final rows = <ProjectRow>[];
    for (final p in projects) {
      var total = 0, done = 0, overdue = 0;
      DateTime? next;
      for (final i in items) {
        if (projectOf(i.uid) != p.uid) continue;
        total++;
        if (i.status == 'done') {
          done++;
          continue;
        }
        if (i.overdue) overdue++;
        final d = i.due;
        if (d != null &&
            !d.isBefore(today) &&
            (next == null || d.isBefore(next))) {
          next = d;
        }
      }
      rows.add(
        ProjectRow(
          uid: p.uid,
          name: p.name,
          total: total,
          done: done,
          open: total - done,
          overdue: overdue,
          nextDue: next,
        ),
      );
    }

    final by = {for (final s in statusOrder) s: 0};
    var total = 0, done = 0;
    final upcoming = <UpcomingItem>[];
    for (final i in items) {
      total++;
      final s = _fold(i.status);
      by[s] = by[s]! + 1;
      if (s == 'done') {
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
            project: projectNameOf(e.uid),
          ),
        );
      }
    }
    upcoming.sort((a, b) {
      final c = a.day.compareTo(b.day);
      if (c != 0) return c;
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
      eventsThisWeek: week,
      byStatus: by,
      upcoming: upcoming.take(upcomingLimit).toList(),
    );
  }

  /// Folds blocked into doing and unknown words into todo.
  static String _fold(String s) =>
      s == 'blocked' ? 'doing' : (statusOrder.contains(s) ? s : 'todo');
}
