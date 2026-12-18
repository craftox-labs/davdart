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
    final by = <String, int>{};
    for (final i in workItems(tasks, notes)) {
      final k = WorkspaceStats.foldStatus(i.status);
      by[k] = (by[k] ?? 0) + 1;
    }
    final groups = _group(e);
    for (final g in groups) {
      expect(g.entries.length, by[g.id], reason: g.id);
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

  test(
    'Blocked narrows to blocked items; Doing includes them, like the counts',
    () {
      final e = _entries(
        [mkTask('d1')],
        [_n('b1', 'blocked'), _n('g1', 'doing')],
      );
      List<String> ids(String s) => [
        for (final g in _group(
          e,
          by: TaskGroupBy.none,
          filter: TaskListFilter(statuses: {s}),
        ))
          for (final x in g.entries) x.uid,
      ];
      expect(ids('blocked'), ['b1']);
      expect(ids('doing')..sort(), ['b1', 'g1']);
    },
  );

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

  group('tasks view', () {
    Task asg(String uid, {String? to, String? by, String? parent, int? days}) {
      final k = mkTask(uid, parent: parent, days: days);
      if (to != null) setAssigneeLine(k.extraLines, to);
      if (by != null) stampCreator(k.extraLines, by, 'human');
      return k;
    }

    final all = [
      (spaceId: 'w1', item: asg('m1', to: 'tm', parent: 'a', days: -1)),
      (spaceId: 'w1', item: asg('m2', parent: 'b', days: 2)),
      (spaceId: 'w1', item: asg('o1', to: 'sam', by: 'sam', parent: 'a')),
      (spaceId: 'w2', item: asg('x1', to: 'tm', days: 40)),
      (spaceId: 'w1', item: asg('c1', to: 'tm', parent: 'card1')),
    ];
    List<TaskListEntry> view({String? project}) => tasksViewEntries(
      tasks: all,
      openSpaceId: 'w1',
      projectOf: (_, u) => switch (u) {
        'm1' || 'o1' => 'a',
        'm2' => 'b',
        _ => null,
      },
      cardTitles: const {'card1': 'The card'},
      me: 'tm',
      now: DateTime.now(),
      project: project,
    );
    List<String> ids(List<TaskListEntry> e, TaskListFilter f) => [
      for (final g in groupTaskEntries(
        e,
        by: TaskGroupBy.none,
        filter: f,
        projects: const [],
        statusLabel: (s) => s,
      ))
        for (final x in g.entries) x.uid,
    ];

    test('scope: project keeps its tasks; me and workspace keep all', () {
      expect(view().length, 5);
      expect(view(project: 'a').map((e) => e.uid).toSet(), {'m1', 'o1'});
      expect(view().firstWhere((e) => e.uid == 'x1').spaceId, 'w2');
      expect(view().firstWhere((e) => e.uid == 'm1').spaceId, isNull);
      expect(view().firstWhere((e) => e.uid == 'c1').cardTitle, 'The card');
    });

    test('mine is unassigned or assigned to me; names and created-by', () {
      final e = view();
      expect(
        ids(e, const TaskListFilter(assignee: TaskListFilter.mine)).toSet(),
        {'m1', 'x1', 'c1'},
      );
      expect(
        ids(
          e,
          const TaskListFilter(assignee: TaskListFilter.unassigned),
        ).toSet(),
        {'m2'},
      );
      expect(ids(e, const TaskListFilter(assignee: 'sam')), ['o1']);
      expect(ids(e, const TaskListFilter(createdByMe: true)).toSet(), {
        'm1',
        'm2',
        'x1',
        'c1',
      });
      expect(const TaskListFilter(assignee: 'sam').active, 1);
    });

    test('cards mix into My issues: due, overdue, assignee, Kind filter', () {
      final yday = DateTime.now().subtract(const Duration(days: 1));
      final d =
          '${yday.year}-${yday.month.toString().padLeft(2, '0')}-'
          '${yday.day.toString().padLeft(2, '0')}';
      final card = Note(
        uid: 'k1',
        summary: 'card k1',
        categories: [cardTag],
        description: 'status: todo\ndue: $d\n\nx',
      );
      setAssigneeLine(card.extraLines, 'tm');
      final e = tasksViewEntries(
        tasks: all,
        cards: [(spaceId: 'w2', item: card)],
        openSpaceId: 'w1',
        projectOf: (_, _) => null,
        cardTitles: const {},
        me: 'tm',
        now: DateTime.now(),
      );
      final k = e.firstWhere((x) => x.uid == 'k1');
      expect(
        (k.isCard, k.mine, k.spaceId, k.overdue, k.bucket),
        (true, true, 'w2', true, DueBucket.overdue),
      );
      const mine = TaskListFilter(assignee: TaskListFilter.mine);
      expect(ids(e, mine), contains('k1'));
      expect(ids(e, mine.copyWith(kind: TaskKind.cards)), ['k1']);
      expect(
        ids(e, mine.copyWith(kind: TaskKind.tasks)),
        isNot(contains('k1')),
      );
      expect(mine.copyWith(kind: TaskKind.cards).active, 2);
    });

    test('show done off hides finished; due groups merge upcoming', () {
      final done = mkTask('d1', status: 'COMPLETED');
      final e = tasksViewEntries(
        tasks: [...all, (spaceId: 'w1', item: done)],
        openSpaceId: 'w1',
        projectOf: (_, _) => null,
        cardTitles: const {},
        me: 'tm',
        now: DateTime.now(),
      );
      expect(
        ids(e, const TaskListFilter(showDone: false)),
        isNot(contains('d1')),
      );
      final g = groupTaskEntries(
        e,
        by: TaskGroupBy.due,
        filter: const TaskListFilter(),
        projects: const [],
        statusLabel: (s) => s,
        mergeUpcoming: true,
      );
      expect(g.map((x) => x.id), ['overdue', 'upcoming', 'none', 'done']);
      expect(g[1].entries.map((x) => x.uid), ['m2', 'x1']);
    });
  });
}
