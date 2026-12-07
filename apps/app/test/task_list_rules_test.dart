import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/task_list_rules.dart';
import 'package:davdart_app/state/workspace_stats.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Note _n(String uid, String status, {String? parent, String? priority}) => Note(
  uid: uid,
  summary: 'note $uid',
  parentUid: parent,
  description:
      'status: $status\n${priority == null ? '' : 'priority: $priority\n'}\nx',
);

List<TaskListEntry> _entries(List<Task> tasks, List<Note> notes) {
  final parents = {
    for (final t in tasks) t.uid: t.parentUid,
    for (final n in notes) n.uid: n.parentUid,
  };
  return taskListEntries(
    tasks: tasks,
    notes: notes,
    projectOf: (u) => const ['a', 'b'].contains(parents[u]) ? parents[u] : null,
    now: DateTime.now(),
  );
}

List<TaskGroup> _group(
  List<TaskListEntry> e, {
  TaskGroupBy by = TaskGroupBy.status,
  TaskListFilter filter = const TaskListFilter(),
}) => groupTaskEntries(
  e,
  by: by,
  filter: filter,
  projects: const [(uid: 'a', name: 'Alpha'), (uid: 'b', name: 'Beta')],
  statusLabel: (s) => s,
);

void main() {
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() => LocalZone.use(null));

  final tasks = [
    mkTask('t1', parent: 'a', days: -1),
    mkTask('t2', parent: 'a', days: 0, priority: 1),
    mkTask('t3', parent: 'b', days: 3),
    mkTask('t4', days: 30),
    mkTask('t5', parent: 'b', status: 'COMPLETED', days: -5),
    mkTask('t6', parent: 'a', status: 'CANCELLED'),
  ];
  final notes = [
    _n('n1', 'doing', parent: 'a', priority: 'high'),
    _n('n2', 'backlog', parent: 'b'),
    Note(uid: 'plain', summary: 'plain', parentUid: 'a'),
  ];

  test('entries are the Overview item set and status counts match it', () {
    final e = _entries(tasks, notes);
    expect(e.length, 7);
    final stats = WorkspaceStats.compute(
      projects: const [(uid: 'a', name: 'A'), (uid: 'b', name: 'B')],
      tasks: tasks,
      notes: notes,
      events: const [],
      projectOf: (_) => null,
      now: DateTime.now(),
    );
    final groups = _group(e);
    for (final g in groups) {
      expect(g.entries.length, stats.byStatus[g.id], reason: g.id);
    }
    expect(groups.map((g) => g.id), ['backlog', 'todo', 'doing', 'done']);
  });

  test('due buckets and overdue', () {
    final e = {for (final x in _entries(tasks, notes)) x.uid: x};
    expect(e['t1']!.bucket, DueBucket.overdue);
    expect(e['t1']!.overdue, isTrue);
    expect(e['t2']!.bucket, DueBucket.today);
    expect(e['t3']!.bucket, DueBucket.week);
    expect(e['t4']!.bucket, DueBucket.later);
    expect(e['t5']!.bucket, DueBucket.done);
    expect(e['t5']!.overdue, isFalse);
    expect(e['t5']!.due, isNull); // finished: no due date
    expect(e['n1']!.bucket, DueBucket.none);
    expect(e['n1']!.priority, 1);
    expect(e['t2']!.priority, 1);
  });

  test('filters combine; search matches the title', () {
    final e = _entries(tasks, notes);
    List<String> ids(TaskListFilter f) => [
      for (final g in _group(e, by: TaskGroupBy.none, filter: f))
        for (final x in g.entries) x.uid,
    ];
    expect(ids(const TaskListFilter(query: 'NOTE')), ['n1', 'n2']);
    expect(ids(const TaskListFilter(projects: {'b'})).toSet(), {
      't3',
      't5',
      'n2',
    });
    expect(ids(const TaskListFilter(projects: {TaskListFilter.noProject})), [
      't4',
    ]);
    expect(
      ids(const TaskListFilter(statuses: {'todo'}, due: {DueBucket.overdue})),
      ['t1'],
    );
    expect(const TaskListFilter(statuses: {'todo'}).active, 1);
  });

  test('a tag filter keeps items carrying any selected tag', () {
    final tagged = [
      mkTask('x1', tags: ['urgent', 'home']),
      mkTask('x2', tags: ['home']),
      mkTask('x3', tags: ['status-todo', 'work']),
      mkTask('x4'),
    ];
    final noted = [
      Note(
        uid: 'y1',
        summary: 'note y1',
        description: 'status: todo\n\nx',
        categories: ['urgent'],
      ),
    ];
    final e = _entries(tagged, noted);
    List<String> ids(TaskListFilter f) => [
      for (final g in _group(e, by: TaskGroupBy.none, filter: f))
        for (final x in g.entries) x.uid,
    ];
    expect(ids(const TaskListFilter()).toSet(), {'x1', 'x2', 'x3', 'x4', 'y1'});
    expect(ids(const TaskListFilter(tags: {'urgent'})).toSet(), {'x1', 'y1'});
    expect(ids(const TaskListFilter(tags: {'urgent', 'work'})).toSet(), {
      'x1',
      'x3',
      'y1',
    });
    expect(ids(const TaskListFilter(tags: {'home'})).toSet(), {'x1', 'x2'});
    expect(ids(const TaskListFilter(tags: {'missing'})), isEmpty);
    // The app's own markers are not tags: they are neither offered nor matched.
    expect(ids(const TaskListFilter(tags: {'status-todo'})), isEmpty);
    expect({for (final x in e) ...x.tags}, {'urgent', 'home', 'work'});
    expect(const TaskListFilter(tags: {'home'}).active, 1);
    expect(
      const TaskListFilter(tags: {'home'}).copyWith(tags: const {}).tags,
      isEmpty,
    );
  });

  test('groups by project, due and none; rows sort by due then title', () {
    final e = _entries(tasks, notes);
    final byProject = _group(e, by: TaskGroupBy.project);
    expect(byProject.map((g) => g.id), ['a', 'b', '']);
    expect(byProject.last.label, 'No project');
    expect(byProject.first.entries.map((x) => x.uid), ['t1', 't2', 'n1']);
    final byDue = _group(e, by: TaskGroupBy.due);
    expect(byDue.map((g) => g.id), [
      'overdue',
      'today',
      'week',
      'later',
      'none',
      'done',
    ]);
    expect(_group(e, by: TaskGroupBy.none).single.entries.length, 7);
  });
}
