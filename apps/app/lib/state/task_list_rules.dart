import 'package:davdart/davdart.dart';

import 'event_rules.dart';
import 'tag_rules.dart';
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

/// Which kinds the Tasks view lists: the Kind filter. Only the My issues view
/// (scope me) mixes cards in.
enum TaskKind {
  all('All'),
  tasks('Tasks'),
  cards('Cards');

  const TaskKind(this.label);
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
    this.assignee,
    this.mine = true,
    this.createdByMe = true,
    this.cardTitle,
    this.spaceId,
  });
  final WorkItem item;
  final Note? note;
  final String status;

  /// Blocked's own Status filter choice. The filter matches this or
  /// [status], so Doing (like the counts and group headers) includes blocked
  /// items while Blocked narrows to them alone.
  String get filterStatus => item.status == 'blocked' ? 'blocked' : status;

  /// The project the item sits under; null when it is in none.
  final String? projectUid;

  /// The due day (a task's), or null.
  final DateTime? due;
  final bool overdue;
  final DueBucket bucket;

  /// The RFC 5545 priority (1 is highest), or null.
  final int? priority;

  /// Who the task is assigned to, or null. Set by [tasksViewEntries].
  final String? assignee;

  /// Whether the task is assigned to the viewer (unassigned is not mine here).
  final bool mine;

  /// Whether the viewer made the task (a task with no recorded creator counts
  /// as the viewer's own).
  final bool createdByMe;

  /// The title of the card the task hangs under, or null.
  final String? cardTitle;

  /// The Space the task lives in (the My work view lists every Space's), or
  /// null for the open one.
  final String? spaceId;

  TaskListEntry withView({
    String? assignee,
    required bool mine,
    required bool createdByMe,
    String? cardTitle,
    String? spaceId,
  }) => TaskListEntry(
    item: item,
    status: status,
    projectUid: projectUid,
    due: due,
    overdue: overdue,
    bucket: bucket,
    priority: priority,
    note: note,
    assignee: assignee,
    mine: mine,
    createdByMe: createdByMe,
    cardTitle: cardTitle,
    spaceId: spaceId,
  );

  String get uid => item.uid;
  String get title => item.title;
  Task? get task => item.task;
  bool get isTask => item.task != null;

  /// A card: a status note, no task behind it.
  bool get isCard => item.task == null;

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
    this.assignee,
    this.createdByMe = false,
    this.showDone = true,
    this.kind = TaskKind.all,
  });
  static const noProject = '';

  /// [assignee] value for "assigned to me" (the app's mine rule); a name
  /// cannot start with `@`, so it never clashes with one.
  static const mine = '@mine';

  /// [assignee] value for tasks with no assignee.
  static const unassigned = '@none';

  final String query;
  final Set<String> statuses;
  final Set<String> projects;
  final Set<String> tags;
  final Set<DueBucket> due;

  /// Whose tasks: null for everyone's, [mine], or an assignee name.
  final String? assignee;

  /// Keep only what the viewer created.
  final bool createdByMe;

  /// Whether finished tasks are listed.
  final bool showDone;

  /// Tasks, cards or both.
  final TaskKind kind;

  /// How many of the menu filters are on (the search and Show done are not).
  int get active =>
      (assignee == null ? 0 : 1) +
      (createdByMe ? 1 : 0) +
      (kind == TaskKind.all ? 0 : 1) +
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
    String? assignee,
    bool clearAssignee = false,
    bool? createdByMe,
    bool? showDone,
    TaskKind? kind,
  }) => TaskListFilter(
    query: query ?? this.query,
    statuses: statuses ?? this.statuses,
    projects: projects ?? this.projects,
    tags: tags ?? this.tags,
    due: due ?? this.due,
    assignee: clearAssignee ? null : assignee ?? this.assignee,
    createdByMe: createdByMe ?? this.createdByMe,
    showDone: showDone ?? this.showDone,
    kind: kind ?? this.kind,
  );

  bool matches(TaskListEntry e) {
    if (!matchesSearch(query, title: e.title)) return false;
    if (!showDone && e.bucket == DueBucket.done) return false;
    if (createdByMe && !e.createdByMe) return false;
    if (kind == TaskKind.tasks && e.isCard) return false;
    if (kind == TaskKind.cards && !e.isCard) return false;
    final who = assignee;
    if (who != null &&
        (who == mine
            ? !e.mine
            : who == unassigned
            ? e.assignee != null
            : e.assignee != who)) {
      return false;
    }
    if (statuses.isNotEmpty &&
        !statuses.contains(e.filterStatus) &&
        !statuses.contains(e.status)) {
      return false;
    }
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
        final day = i.due;
        final closed = i.done || (t?.isClosed ?? false);
        final overdue = !closed && i.overdueAt(now);
        final bucket = closed
            ? DueBucket.done
            : day == null
            ? DueBucket.none
            // A timed item whose hour has passed today is due today, not
            // overdue (it still reads as past due on its row).
            : day == today
            ? DueBucket.today
            : overdue
            ? DueBucket.overdue
            : day.difference(today).inDays <= upcomingDays
            ? DueBucket.week
            : DueBucket.later;
        return TaskListEntry(
          item: i,
          note: byUid[i.uid],
          status: WorkspaceStats.foldStatus(i.status),
          projectUid: projectOf(i.uid),
          // A finished item has no due date (as on the Overview).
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
  bool mergeUpcoming = false,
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
      _ => [
        for (final b in DueBucket.values)
          if (!mergeUpcoming || b != DueBucket.later)
            if (mergeUpcoming && b == DueBucket.week)
              (upcomingId, 'Upcoming')
            else
              (b.name, b.label),
      ],
    },
  ];
  String idOf(TaskListEntry e) => switch (by) {
    TaskGroupBy.status => e.status,
    TaskGroupBy.project => e.projectUid ?? TaskListFilter.noProject,
    _ =>
      mergeUpcoming &&
              (e.bucket == DueBucket.later || e.bucket == DueBucket.week)
          ? upcomingId
          : e.bucket.name,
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

/// The id of the merged week and later group of a due grouping.
const upcomingId = 'upcoming';

/// The Tasks view's scope: the tasks of every Space, of the open workspace, or
/// of one project.
enum TasksScope { me, workspace, project }

/// The rows of the Tasks view: [tasks], plus [cards] (the My issues view),
/// each with who it is assigned to, whether the viewer made it, its card's title and its
/// Space. [tasks] come with their Space id; [projectOf] gives the project of
/// a task of Space `spaceId`; [cardTitles] maps
/// a card's uid to its title. [project] (project scope) keeps that project's
/// tasks only. [me] is the viewer's name.
List<TaskListEntry> tasksViewEntries({
  required Iterable<({String spaceId, Task item})> tasks,
  required String openSpaceId,
  required String? Function(String spaceId, String uid) projectOf,
  required Map<String, String> cardTitles,
  required String me,
  required DateTime now,
  String? project,
  Iterable<({String spaceId, Note item})> cards = const [],
}) {
  final spaceOf = {
    for (final t in tasks) t.item.uid: t.spaceId,
    for (final c in cards) c.item.uid: c.spaceId,
  };
  final byUid = {for (final t in tasks) t.item.uid: t.item};
  final lines = {
    for (final t in tasks) t.item.uid: t.item.extraLines,
    for (final c in cards) c.item.uid: c.item.extraLines,
  };
  final base = taskListEntries(
    tasks: [for (final t in tasks) t.item],
    notes: [for (final c in cards) c.item],
    projectOf: (uid) => projectOf(spaceOf[uid] ?? openSpaceId, uid),
    now: now,
  );
  return [
    for (final e in base)
      if (project == null || e.projectUid == project)
        e.withView(
          assignee: assigneeOf(lines[e.uid]!),
          mine: assigneeOf(lines[e.uid]!) == me,
          createdByMe: !createdByOther(lines[e.uid]!, me),
          cardTitle: cardTitles[byUid[e.uid]?.parentUid],
          spaceId: spaceOf[e.uid] == openSpaceId ? null : spaceOf[e.uid],
        ),
  ];
}
