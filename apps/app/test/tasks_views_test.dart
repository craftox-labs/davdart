import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Note _f(String uid, String name, {String? parent, bool container = false}) =>
    Note(
      uid: uid,
      summary: name,
      parentUid: parent,
      categories: [folderTag, if (container) projectsTag],
    );

final _notes = [
  _f('c', 'Projects', container: true),
  _f('a', 'Alpha', parent: 'c'),
  _f('b', 'Beta', parent: 'c'),
  Note(
    uid: 'card1',
    summary: 'Ship it',
    parentUid: 'a',
    categories: [cardTag],
    description: 'status: doing\n\nx',
  ),
];

Task _t(String uid, {String? parent, String? to, int? days}) {
  final k = mkTask(uid, parent: parent, days: days);
  if (to != null) setAssigneeLine(k.extraLines, to);
  return k;
}

void main() {
  setUp(() {
    LocalZone.use('Asia/Bangkok');
  });
  tearDown(() {
    LocalZone.use(null);
  });

  testWidgets('a new task is assigned to its creator, unless said otherwise', (
    t,
  ) async {
    final s = await pumpTasksApp(t, notes: _notes);
    final mine = (await t.runAsync(() => s.addTask('Mine', parentUid: 'a')))!;
    final other = (await t.runAsync(
      () => s.addTask('Other', parentUid: 'a', assignee: 'sam'),
    ))!;
    final none = (await t.runAsync(
      () => s.addTask('None', parentUid: 'a', assignToMe: false),
    ))!;
    expect(s.assigneeOfItem(s.taskById(mine)!), s.meName);
    expect(s.assigneeOfItem(s.taskById(other)!), 'sam');
    expect(s.assigneeOfItem(s.taskById(none)!), isNull);
    // The last filing destination is what My work's New task starts from.
    expect(s.lastTaskParentIn(s.currentSpaceId), 'a');
    expect(s.lastTaskParentIn('elsewhere'), isNull);
    // Written with the task: the creator's own task opens no inbox reminder.
    expect(s.inboxCount, 0);
  });

  testWidgets('project Tasks tab lists only that project, with its card', (
    t,
  ) async {
    final s = await pumpTasksApp(
      t,
      notes: _notes,
      size: const Size(1700, 900),
      tasks: [
        _t('a1', parent: 'a', days: 1),
        _t('a2', parent: 'card1'),
        _t('b1', parent: 'b'),
      ],
    );
    await s.activateTab(null);
    s.openProjectTab('a');
    s.setProjectTab('a', ProjectTab.tasks);
    await t.pumpAndSettle();
    expect(_k('proj-page-tasks'), findsOneWidget);
    expect(_k('wt-row-a1'), findsOneWidget);
    expect(_k('wt-row-b1'), findsNothing);
    expect(_k('wt-card-a2'), findsOneWidget);
    expect(_k('wt-project-a1'), findsNothing);
    expect(_k('proj-tab-tasks'), findsOneWidget);
    // No cards or notes here.
    expect(_k('wt-row-card1'), findsNothing);
  });

  testWidgets('My work Tasks tab starts on Mine, grouped by due', (t) async {
    await pumpTasksApp(
      t,
      notes: _notes,
      size: const Size(1700, 900),
      tasks: [
        _t('m1', parent: 'a', to: 'tm', days: -1),
        _t('m2', parent: 'a', to: 'tm'),
        _t('u1', parent: 'a'),
        _t('o1', parent: 'a', to: 'sam'),
      ],
    );
    expect(_k('mywork-tabs'), findsOneWidget);
    await t.tap(_k('mywork-tab-tasks'));
    await t.pumpAndSettle();
    expect(_k('me-page-tasks'), findsOneWidget);
    expect(_k('wt-row-m1'), findsOneWidget);
    expect(_k('wt-row-m2'), findsOneWidget);
    expect(_k('wt-row-u1'), findsNothing);
    expect(_k('wt-row-o1'), findsNothing);
    expect(_k('wt-group-due-overdue'), findsOneWidget);
    expect(_k('wt-group-due-none'), findsOneWidget);
    await t.tap(_k('mywork-tab-today'));
    await t.pumpAndSettle();
    expect(_k('me-page-tasks'), findsNothing);
  });

  testWidgets('My work Calendar tab: mine only by default, nothing to add', (
    t,
  ) async {
    await pumpTasksApp(
      t,
      notes: _notes,
      size: const Size(1700, 900),
      tasks: [
        _t('m1', parent: 'a', to: 'tm', days: 0),
        _t('o1', parent: 'a', to: 'sam', days: 0),
      ],
    );
    await t.tap(_k('mywork-tab-calendar'));
    await t.pumpAndSettle();
    expect(_k('home-page-calendar'), findsOneWidget);
    expect(_k('calendar-task-m1'), findsOneWidget);
    expect(_k('calendar-task-o1'), findsNothing);
    expect(_k('calendar-add-day'), findsNothing);
  });
}
