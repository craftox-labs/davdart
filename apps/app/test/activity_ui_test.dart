import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/activity_log.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Note _folder(
  String uid,
  String name, {
  String? parent,
  bool container = false,
}) => Note(
  uid: uid,
  summary: name,
  parentUid: parent,
  categories: [folderTag, if (container) projectsTag],
);

final _seed = [
  _folder('c', 'Projects', container: true),
  _folder('p', 'Alpha', parent: 'c'),
  Note(uid: 'n1', summary: 'Alpha note', description: 'Body', parentUid: 'p'),
];

Future<AppState> _open(WidgetTester t, {Size? size}) async {
  final s = await pumpTasksApp(
    t,
    notes: _seed,
    tasks: [mkTask('t1', summary: 'Job', parent: 'p')],
    events: [mkEvent('ev', summary: 'Kickoff', days: 1, parent: 'p')],
    size: size ?? const Size(1280, 900),
  );
  s.actorName = 'tm';
  return s;
}

void main() {
  testWidgets('task page: Activity is folded, rows show actor, sentence, '
      'time; revert works', (t) async {
    final s = await _open(t);
    await s.openTask('t1');
    await t.pumpAndSettle();
    expect(_k('activity-t1'), findsOneWidget);
    await t.runAsync(() => s.setTaskStatus('t1', 'doing'));
    await t.pumpAndSettle();
    final e = s.activityFor('t1').single;
    expect(e.sentence, contains('tm changed status from'));
    expect(e.sentence, endsWith('to doing'));
    expect(e.actor, 'tm');
    // folded by default: no rows yet
    expect(_k('activity-sentence-${e.id}'), findsNothing);
    await t.tap(_k('activity-t1-toggle'));
    await t.pumpAndSettle();
    expect(find.text(e.sentence), findsOneWidget);
    expect(find.text('just now'), findsOneWidget);
    expect(_k('activity-revert-${e.id}'), findsOneWidget);
    final before = e.changes.single.oldValue;
    await t.tap(_k('activity-revert-${e.id}'));
    await t.pumpAndSettle();
    expect(s.tasks.single.boardStatus, before);
    final r = s.activityFor('t1').first;
    expect(r.action, 'revert');
    expect(r.revertOf, e.id);
    expect(t.takeException(), isNull);
  });

  testWidgets('revert of a field changed since asks first, then overrides', (
    t,
  ) async {
    final s = await _open(t);
    await s.openTask('t1');
    await t.runAsync(() => s.setTaskStatus('t1', 'doing'));
    final first = s.activityFor('t1').single;
    await t.runAsync(() => s.setTaskStatus('t1', 'blocked'));
    await t.pumpAndSettle();
    await t.tap(_k('activity-t1-toggle'));
    await t.pumpAndSettle();
    await t.tap(_k('activity-revert-${first.id}'));
    await t.pumpAndSettle();
    expect(find.text('Changed since'), findsOneWidget);
    expect(find.textContaining('status is now blocked'), findsOneWidget);
    expect(s.tasks.single.boardStatus, 'blocked');
    await t.tap(find.text('Revert anyway'));
    await t.pumpAndSettle();
    expect(s.tasks.single.boardStatus, first.changes.single.oldValue);
  });

  testWidgets('note and event pages have the section', (t) async {
    final s = await _open(t);
    await s.openNote('n1');
    await t.pumpAndSettle();
    expect(_k('activity-n1'), findsOneWidget);
    await s.openEvent('ev');
    await t.pumpAndSettle();
    expect(_k('activity-ev'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('note changes are logged (title, tags) and bulk is one line', (
    t,
  ) async {
    final s = await _open(t);
    await t.runAsync(() => s.updateNote('n1', title: 'Renamed'));
    await t.runAsync(() => s.updateNoteTags('n1', ['x']));
    final es = s.activityFor('n1');
    expect(es.map((e) => e.sentence), [
      'tm added tags x',
      'tm renamed this from "Alpha note" to "Renamed"',
    ]);
  });

  test('activityDiff: one item, bulk, delete with children', () {
    final a = Task(uid: 'a', summary: 'A', status: 'NEEDS-ACTION');
    final b = Task(uid: 'b', summary: 'B', status: 'NEEDS-ACTION');
    var n = 0;
    String id() => 'i${n++}';
    final now = DateTime.utc(2026, 11, 29);
    final one = activityDiff(
      [a, b],
      [a.copyWith(summary: 'A2'), b],
      actor: 'tm',
      newId: id,
      now: now,
    );
    expect(one.single.sentence, 'tm renamed this from "A" to "A2"');
    final bulk = activityDiff(
      [a, b],
      [a.copyWith(summary: 'A2'), b.copyWith(summary: 'B2')],
      actor: 'tm',
      newId: id,
      now: now,
    );
    expect(bulk, hasLength(1));
    expect(bulk.single.sentence, 'tm changed title on 2 items');
    expect(bulk.single.uids, ['a', 'b']);
    final kid = Task(uid: 'k', summary: 'K', parentUid: 'a');
    final del = activityDiff(
      [a, kid],
      [kid.copyWith(clearParent: true)],
      actor: 'tm',
      newId: id,
      now: now,
    );
    expect(
      del.single.sentence,
      'tm deleted this task and moved 1 child(ren) up',
    );
    expect(activityDiff([a], [a], actor: 'tm', newId: id, now: now), isEmpty);
  });

  test('store round trip through prefs, capped', () {
    final prefs = MemoryStorage();
    final s = PrefsActivityStore(prefs, 'sp');
    ActivityEntry e(int i) => ActivityEntry(
      id: 'e$i',
      time: DateTime.utc(2026, 11, 29),
      actor: 'tm',
      actorKind: 'human',
      uid: 'u',
      itemKind: 'task',
      title: 'T',
      action: 'create',
    );
    for (var i = 0; i < PrefsActivityStore.cap + 5; i++) {
      s.addNow(e(i));
    }
    final again = PrefsActivityStore(prefs, 'sp');
    expect(again.recent(limit: 1000), hasLength(PrefsActivityStore.cap));
    expect(again.recent(limit: 1).single.id, 'e${PrefsActivityStore.cap + 4}');
  });

  testWidgets('project Overview: feed over the project with named sentences, '
      'phone too', (t) async {
    final s = await _open(t, size: const Size(390, 844));
    await t.runAsync(() => s.setTaskStatus('t1', 'doing'));
    await s.activateTab(null);
    s.openProjectTab('p');
    await t.pumpAndSettle();
    expect(_k('activity-p'), findsOneWidget);
    await t.ensureVisible(_k('activity-p-toggle'));
    await t.tap(_k('activity-p-toggle'));
    await t.pumpAndSettle();
    expect(find.textContaining('on "Job"'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
