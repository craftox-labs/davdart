import 'dart:async';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/activity_section.dart' show showHistoryDialog;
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

  testWidgets('entries written by another client show up (CLI or agent)', (
    t,
  ) async {
    final task = mkTask('t1', summary: 'Job', parent: 'p');
    addActivityEntry(
      task.extraLines,
      ActivityEntry(
        id: 'x1',
        time: DateTime.now().toUtc().subtract(const Duration(minutes: 5)),
        actor: 'claude',
        actorKind: 'agent',
        uid: 't1',
        itemKind: 'task',
        title: 'Job',
        action: 'change',
        changes: const [ActivityChange('status', 'todo', 'doing')],
      ),
    );
    final s = await pumpTasksApp(t, notes: _seed, tasks: [task]);
    s.actorName = 'tm';
    await s.openTask('t1');
    await t.pumpAndSettle();
    await t.tap(_k('activity-t1-toggle'));
    await t.pumpAndSettle();
    expect(find.text('claude changed status from todo to doing'), findsOne);
    expect(find.textContaining('5 min ago'), findsOneWidget);
    expect(_k('activity-mark-x1'), findsOneWidget);
  });

  testWidgets('a long change shows why there is no Revert', (t) async {
    final s = await _open(t);
    await s.openNote('n1');
    await t.runAsync(() => s.updateNote('n1', text: 'x' * 1500));
    await t.pumpAndSettle();
    await t.ensureVisible(_k('activity-n1-toggle'));
    await t.tap(_k('activity-n1-toggle'));
    await t.pumpAndSettle();
    expect(find.text('too long to revert here'), findsOneWidget);
    expect(find.text('Revert'), findsNothing);
  });

  testWidgets('many items: the feed filters by uid first, trail is memoised, '
      'a folded section does no work', (t) async {
    final many = [
      for (var i = 0; i < 1600; i++) mkTask('m$i', summary: 'T$i', parent: 'p'),
    ];
    addActivityEntry(
      many[7].extraLines,
      ActivityEntry(
        id: 'x7',
        time: DateTime.utc(2026, 11, 29),
        actor: 'claude',
        actorKind: 'agent',
        uid: 'm7',
        itemKind: 'task',
        title: 'T7',
        action: 'change',
        changes: const [ActivityChange('status', 'todo', 'doing')],
      ),
    );
    final s = await pumpTasksApp(t, notes: _seed, tasks: many);
    final sw = Stopwatch()..start();
    for (var i = 0; i < 200; i++) {
      expect(s.activityFor('m7').single.id, 'x7');
    }
    expect(sw.elapsedMilliseconds, lessThan(1500));
    expect(s.activityFor('m8'), isEmpty);
    expect(s.activityUnder('p').map((e) => e.id), ['x7']);
    // folded: opening the page builds no rows and works nothing out
    await s.openTask('m7');
    await t.pumpAndSettle();
    expect(_k('activity-sentence-x7'), findsNothing);
    await t.ensureVisible(_k('activity-m7-toggle'));
    await t.tap(_k('activity-m7-toggle'));
    await t.pumpAndSettle();
    expect(_k('activity-sentence-x7'), findsOneWidget);
    expect(find.bySemanticsLabel('agent'), findsWidgets);
  });

  testWidgets('project Overview: feed over the project with named sentences, '
      'phone too', (t) async {
    final s = await _open(t, size: const Size(390, 844));
    await t.runAsync(() => s.setTaskStatus('t1', 'doing'));
    await s.activateTab(null);
    s.openProjectTab('p');
    await t.pumpAndSettle();
    // The edit log is off the Overview page; the project's History dialog
    // (from its menu) carries it.
    expect(_k('activity-p'), findsNothing);
    unawaited(showHistoryDialog(t.element(_k('proj-page')), s, 'p'));
    await t.pumpAndSettle();
    expect(
      find.descendant(
        of: _k('history-p'),
        matching: find.textContaining('on "Job"'),
      ),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });
}
