import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/workspace_stats.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

WorkspaceStats _compute(
  List<Task> tasks,
  List<Event> events, {
  List<Note> notes = const [],
  List<String> projects = const ['a', 'b', 'c'],
}) {
  final parents = <String, String?>{
    for (final t in tasks) t.uid: t.parentUid,
    for (final e in events) e.uid: e.parentUid,
    for (final n in notes) n.uid: n.parentUid,
  };
  return WorkspaceStats.compute(
    projects: [for (final p in projects) (uid: p, name: 'P-$p')],
    tasks: tasks,
    notes: notes,
    events: events,
    projectOf: (uid) => projects.contains(parents[uid]) ? parents[uid] : null,
    now: DateTime.now(),
  );
}

void main() {
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() => LocalZone.use(null));

  test('counts, completion rate and per-project health', () {
    final s = _compute([
      mkTask('a1', parent: 'a', days: 2),
      mkTask('a2', parent: 'a', days: -1),
      mkTask('b1', parent: 'b', status: 'COMPLETED'),
      mkTask('b2', parent: 'b', status: 'COMPLETED'),
      mkTask('x', parent: 'a', status: 'CANCELLED'),
      mkTask('loose'),
    ], []);
    expect(s.projects.length, 3);
    expect(s.taskTotal, 5);
    expect(s.taskDone, 2);
    expect(s.taskOpen, 3);
    expect(s.completionRate, 40);
    final a = s.projects[0], b = s.projects[1], c = s.projects[2];
    expect((a.total, a.open, a.overdue), (2, 2, 1));
    expect(a.health, ProjectHealth.atRisk);
    expect(a.nextDue, isNotNull);
    expect((b.percent, b.health), (100, ProjectHealth.completed));
    expect((c.total, c.health), (0, ProjectHealth.empty));
    expect(c.percent, 0);
    expect(s.completedProjects, 1);
  });

  test(
    'a card due counts as overdue, next due and upcoming; tile counts tasks',
    () {
      final now = DateTime.now();
      String day(int n) {
        final d = now.add(Duration(days: n));
        return '${d.year}-${d.month.toString().padLeft(2, '0')}-'
            '${d.day.toString().padLeft(2, '0')}';
      }

      Note card(String uid, int n) => Note(
        uid: uid,
        summary: uid,
        parentUid: 'a',
        description: 'status: todo\ndue: ${day(n)}\n\nx',
      );
      final s = _compute(
        [mkTask('t1', parent: 'a')],
        [],
        notes: [card('k1', -2), card('k2', 3)],
      );
      expect(s.projects[0].overdue, 1);
      expect(s.projects[0].nextDue, isNotNull);
      expect(s.upcoming.map((u) => u.uid), contains('k2'));
      expect((s.taskTotal, s.onlyTaskTotal, s.onlyTaskOpen), (3, 1, 1));
      // A card with no status line counts, in the board's first column.
      final bare = Note(
        uid: 'k3',
        summary: 'k3',
        parentUid: 'a',
        categories: [cardTag],
      );
      final s2 = _compute([], [], notes: [bare]);
      expect((s2.taskTotal, s2.projects[0].byStatus['backlog']), (1, 1));
    },
  );

  test('an open project without overdue is active', () {
    final s = _compute([
      mkTask('a1', parent: 'a', days: 3),
      mkTask('a2', parent: 'a', status: 'COMPLETED'),
    ], []);
    expect(s.projects[0].health, ProjectHealth.active);
    expect(s.projects[0].percent, 50);
  });

  test('status counts fold blocked into doing and unknown into todo', () {
    final s = _compute([
      mkTask('1', status: 'COMPLETED'),
      mkTask('2'),
      mkTask('3', description: 'status: blocked\n\nx'),
      mkTask('4', description: 'status: waiting\n\nx'),
    ], []);
    expect(s.byStatus.values.fold(0, (a, b) => a + b), 4);
    expect(s.byStatus['done'], 1);
    expect(s.percentOf('done'), 25);
    expect(WorkspaceStats.statusOrder, contains('doing'));
  });

  test('status notes count as work items alongside tasks', () {
    Note n(String uid, String? parent, String status) => Note(
      uid: uid,
      summary: uid,
      parentUid: parent,
      description: 'status: $status\n\nx',
    );
    final s = _compute(
      [mkTask('t', parent: 'a')],
      [],
      notes: [
        n('n1', 'a', 'doing'),
        n('n2', 'a', 'done'),
        n('n3', 'b', 'review'),
        n('n4', null, 'backlog'),
        n('n5', 'a', 'canceled'),
        Note(uid: 'plain', summary: 'plain', parentUid: 'a'),
      ],
    );
    expect(s.taskTotal, 5);
    expect(s.taskDone, 1);
    expect(s.projects[0].total, 3);
    expect(s.projects[0].done, 1);
    expect(s.projects[1].total, 1);
    expect(s.byStatus['review'], 1);
    expect(s.byStatus['backlog'], 1);
    expect(s.byStatus['doing'], 1);
  });

  test('no tasks gives zeros, not a division error', () {
    final s = _compute([], []);
    expect(s.completionRate, 0);
    expect(s.percentOf('done'), 0);
    expect(s.upcoming, isEmpty);
    expect(s.eventsThisWeek, 0);
  });

  test('events this week and upcoming mix events and due tasks', () {
    final s = _compute(
      [
        mkTask('t1', parent: 'a', days: 3),
        mkTask('t2', parent: 'a', days: -2),
        mkTask('t3', parent: 'a', days: 1, status: 'COMPLETED'),
      ],
      [mkEvent('e1', parent: 'b', days: 1), mkEvent('e2', days: 20)],
    );
    expect(s.eventsThisWeek, 1);
    expect([for (final i in s.upcoming) i.uid], ['e1', 't1']);
    expect(s.upcoming[0].project, 'P-b');
    expect(s.upcoming[1].project, 'P-a');
  });

  test('upcoming is limited to six, soonest first', () {
    final s = _compute([
      for (var i = 0; i < 9; i++) mkTask('t$i', days: 9 - i),
    ], []);
    expect(s.upcoming.length, WorkspaceStats.upcomingLimit);
    expect(s.upcoming.first.uid, 't8');
  });
}
