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

  test('status notes count as work items beside tasks', () {
    final n = Note(
      uid: 'n',
      summary: 'n',
      parentUid: 'a',
      description: 'status: doing\n\nx',
    );
    final items = workItems([mkTask('t', parent: 'a', days: -1)], [n]);
    final row = ProjectRow.of('a', 'A', items, DateTime.now());
    expect((row.total, row.open, row.done, row.overdue), (2, 2, 0, 1));
    expect(WorkspaceStats.foldStatus('blocked'), 'doing');
    expect(WorkspaceStats.foldStatus('weird'), 'todo');
  });

  test('upcoming mix events and due tasks', () {
    final s = _compute(
      [
        mkTask('t1', parent: 'a', days: 3),
        mkTask('t2', parent: 'a', days: -2),
        mkTask('t3', parent: 'a', days: 1, status: 'COMPLETED'),
      ],
      [mkEvent('e1', parent: 'b', days: 1), mkEvent('e2', days: 20)],
    );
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
