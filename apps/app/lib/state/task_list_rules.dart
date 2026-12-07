import 'package:davdart/davdart.dart';

import 'event_rules.dart';
import 'tag_rules.dart';
import 'task_rules.dart';
import 'text_search.dart';
import 'workspace_stats.dart';

/// How the workspace Tasks page groups its rows.
enum TaskGroupBy {
  status('Status'),
  project('Project'),
  due('Due'),
  none('None');

  const TaskGroupBy(this.label);
  final String label;
}

/// When a row falls due, for the Due filter and group. A finished item is
/// [done] whatever its date.
enum DueBucket {
  overdue('Overdue'),
  today('Today'),
  week('Next 7 days'),
  later('Later'),
  none('No date'),
  done('Completed');

  const DueBucket(this.label);
  final String label;
}

/// One row of the Tasks page: a [WorkItem] (the Overview's own item set) with
/// what the row shows. [status] is the folded status of the Overview's
/// "Tasks by status", so the group counts match it.
class TaskListEntry {
  const TaskListEntry({
    required this.item,
    required this.status,
    required this.projectUid,
    required this.due,
    required this.overdue,
    required this.bucket,
    required this.priority,
    this.note,
  });
  final WorkItem item;
  final Note? note;
  final String status;

  /// The project the item sits under; null when it is in none.
  final String? projectUid;

  /// The due day (a task's), or null.
  final DateTime? due;
  final bool overdue;
  final DueBucket bucket;

  /// The RFC 5545 priority (1 is highest), or null.
  final int? priority;

  String get uid => item.uid;
  String get title => item.title;
  Task? get task => item.task;
  bool get isTask => item.task != null;

  /// The user-facing tags of the item, whether it is a task or a status note.
  List<String> get tags =>
      plainTags(task?.categories ?? note?.categories ?? const []);
}

/// The Tasks page's filter. An empty set filters nothing; [projects] holds a
/// project uid, or [noProject] for the items in none; [tags] holds tag names
/// and keeps an item carrying any of them.
class TaskListFilter {
  const TaskListFilter({
    this.query = '',
    this.statuses = const {},
    this.projects = const {},
    this.tags = const {},
    this.due = const {},
  });
  static const noProject = '';

  final String query;
  final Set<String> statuses;
  final Set<String> projects;
  final Set<String> tags;
  final Set<DueBucket> due;

  /// How many of the four menu filters are on (the search is not one).
  int get active =>
      (statuses.isEmpty ? 0 : 1) +
      (projects.isEmpty ? 0 : 1) +
      (tags.isEmpty ? 0 : 1) +
      (due.isEmpty ? 0 : 1);

  TaskListFilter copyWith({
    String? query,
    Set<String>? statuses,
    Set<String>? projects,
    Set<String>? tags,
    Set<DueBucket>? due,
  }) => TaskListFilter(
    query: query ?? this.query,
    statuses: statuses ?? this.statuses,
    projects: projects ?? this.projects,
    tags: tags ?? this.tags,
    due: due ?? this.due,
  );

  bool matches(TaskListEntry e) {
    if (!matchesSearch(query, title: e.title)) return false;
    if (statuses.isNotEmpty && !statuses.contains(e.status)) return false;
    if (projects.isNotEmpty && !projects.contains(e.projectUid ?? noProject)) {
      return false;
    }
    if (!keepsTags(tags, e.tags)) return false;
    return due.isEmpty || due.contains(e.bucket);
  }
}

/// A group of rows under a heading; [id] keys it ('todo', a project uid, ...).
class TaskGroup {
  const TaskGroup(this.id, this.label, this.entries);
  final String id, label;
  final List<TaskListEntry> entries;
}

/// Every board item of the workspace: its tasks and its status notes, the
/// set the Home board and the Overview count (see [workItems]).
List<TaskListEntry> taskListEntries({
  required Iterable<Task> tasks,
  required Iterable<Note> notes,
  required String? Function(String uid) projectOf,
  required DateTime now,
}) {
  final today = wallDay(wallNow(now));
  final byUid = {for (final n in notes) n.uid: n};
  return [
    for (final i in workItems(tasks, notes))
      () {
        final t = i.task;
        final day = t == null ? null : taskDueDay(t);
        final closed = i.done || (t?.isClosed ?? false);
        final overdue = !closed && t != null && isTaskOverdue(t, now);
        final bucket = closed
            ? DueBucket.done
            : day == null
            ? DueBucket.none
            : overdue
            ? DueBucket.overdue
            : day == today
            ? DueBucket.today
            : day.difference(today).inDays <= 7
            ? DueBucket.week
            : DueBucket.later;
        return TaskListEntry(
          item: i,
          note: byUid[i.uid],
          status: WorkspaceStats.foldStatus(i.status),
          projectUid: projectOf(i.uid),
          // A finished task has no due date (as on the Overview).
          due: closed ? null : day,
          overdue: overdue,
          bucket: bucket,
          priority: t != null
              ? t.priority
              : PlanItem.fromNote(byUid[i.uid]!).priority,
        );
      }(),
  ];
}

/// Rows in page order: earliest due first (none last), then by title.
int compareTaskEntries(TaskListEntry a, TaskListEntry b) {
  final x = a.due, y = b.due;
  if (x != y) {
    if (x == null) return 1;
    if (y == null) return -1;
    final c = x.compareTo(y);
    if (c != 0) return c;
  }
  return a.title.toLowerCase().compareTo(b.title.toLowerCase());
}

/// [entries] filtered by [filter] and split into groups by [by]; empty groups
/// are left out. [projects] fixes the order of the project groups; [statusLabel]
/// names a status group.
List<TaskGroup> groupTaskEntries(
  Iterable<TaskListEntry> entries, {
  required TaskGroupBy by,
  required TaskListFilter filter,
  required List<({String uid, String name})> projects,
  required String Function(String status) statusLabel,
}) {
  final rows = entries.where(filter.matches).toList()..sort(compareTaskEntries);
  if (by == TaskGroupBy.none) {
    return rows.isEmpty ? const [] : [TaskGroup('all', 'All', rows)];
  }
  final keyed = <(String, String)>[
    ...switch (by) {
      TaskGroupBy.status => [
        for (final s in WorkspaceStats.statusOrder) (s, statusLabel(s)),
      ],
      TaskGroupBy.project => [
        for (final p in projects) (p.uid, p.name),
        (TaskListFilter.noProject, 'No project'),
      ],
      _ => [for (final b in DueBucket.values) (b.name, b.label)],
    },
  ];
  String idOf(TaskListEntry e) => switch (by) {
    TaskGroupBy.status => e.status,
    TaskGroupBy.project => e.projectUid ?? TaskListFilter.noProject,
    _ => e.bucket.name,
  };
  return [
    for (final (id, label) in keyed)
      if (rows.any((e) => idOf(e) == id))
        TaskGroup(id, label, [
          for (final e in rows)
            if (idOf(e) == id) e,
        ]),
  ];
}
