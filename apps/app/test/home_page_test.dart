import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/event_rules.dart';
import 'package:davdart_app/state/key_nav.dart';
import 'package:davdart_app/state/task_rules.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Note _folder(
  String uid,
  String name, {
  String? parent,
  bool container = false,
  int daysAgo = 0,
}) => Note(
  uid: uid,
  summary: name,
  parentUid: parent,
  lastModified: DateTime.now().toUtc().subtract(Duration(days: daysAgo)),
  categories: [folderTag, if (container) projectsTag],
);

Note _note(String uid, String? parent, {String? summary, int daysAgo = 0}) =>
    Note(
      uid: uid,
      summary: summary ?? uid,
      parentUid: parent,
      lastModified: DateTime.now().toUtc().subtract(Duration(days: daysAgo)),
      dtstamp: DateTime.now().toUtc().subtract(Duration(days: daysAgo)),
      description: 'body',
    );

final _notes = [
  _folder('c', 'Projects', container: true),
  _folder('a', 'Alpha', parent: 'c'),
  _folder('b', 'Beta', parent: 'c', daysAgo: 3),
  _note('pn', 'a', daysAgo: 4), // project note: not personal
  _note('n1', null, daysAgo: 0), // loose note
];

final _tasks = [
  mkTask('lt', days: 1), // loose, open
  mkTask('late', days: -2), // loose, overdue
  mkTask('pt', parent: 'a'), // project: not personal
  Task(
    uid: 'done',
    summary: 'done',
    status: 'COMPLETED',
    completed: DateTime.now(),
    lastModified: DateTime.now().toUtc(),
  ),
];

final _events = [
  mkEvent('e1', days: 0), // loose
  mkEvent('pe1', parent: 'a'), // project: not personal
];

Future<AppState> _app(
  WidgetTester t, {
  Size size = const Size(1280, 900),
  List<Note>? notes,
  List<Task>? tasks,
  List<Event>? events,
}) async {
  final s = await pumpTasksApp(
    t,
    size: size,
    notes: notes ?? _notes,
    tasks: tasks ?? _tasks,
    events: events ?? _events,
  );
  await s.activateTab(null);
  await t.pumpAndSettle();
  return s;
}

Set<String> _uids(AppState s, String block) => {
  for (final e in s.nav.rowsOf(KeyNav.homeList))
    if (e.block == block) e.uid ?? e.id,
};

void main() {
  final mine = 'X-DAVDART-ASSIGNEE:tm';

  testWidgets('header, summary and the Today sections', (t) async {
    final s = await _app(
      t,
      tasks: [
        mkTask('late', days: -2)..extraLines.add(mine),
        mkTask('now', days: 0)..extraLines.add(mine),
        mkTask('soon', days: 2)..extraLines.add(mine),
      ],
    );
    expect(_k('home-page'), findsOneWidget);
    expect(t.widget<Text>(_k('page-title')).data, 'Home');
    expect(_k('home-date'), findsOneWidget);
    expect(_k('home-overdue'), findsOneWidget);
    expect(_k('home-today'), findsOneWidget);
    expect(_k('home-inbox'), findsOneWidget);
    expect(_k('home-next'), findsOneWidget);
    expect(_k('home-projects'), findsOneWidget);
    // The old cards are gone.
    expect(_k('home-assigned'), findsNothing);
    expect(_k('home-recent'), findsNothing);
    expect(_uids(s, 'overdue'), {'late'});
    expect(_uids(s, 'today'), contains('now'));
    expect(_uids(s, 'next'), isNotEmpty);
    expect(
      find.descendant(of: _k('home-tile-overdue'), matching: find.text('1')),
      findsOneWidget,
    );
  });

  testWidgets('the Move to today button moves an overdue item to today', (
    t,
  ) async {
    final s = await _app(
      t,
      tasks: [mkTask('late', days: -2)..extraLines.add(mine)],
    );
    // An explicit button, not a second date beside the red one.
    final action = find.descendant(
      of: _k('home-overdue-today-late'),
      matching: find.byType(FButton),
    );
    expect(
      find.descendant(of: action, matching: find.text('Move to today')),
      findsOneWidget,
    );
    await t.tap(_k('home-overdue-today-late'));
    await t.pumpAndSettle();
    expect(taskDueDay(s.tasks.single), wallDay(wallNow(DateTime.now())));
    expect(
      _k('home-overdue'),
      findsNothing,
      reason: 'section hides when empty',
    );
    expect(s.pendingUndo, isNotNull);
  });

  testWidgets('a card due is a header line: set, moved to today, cleared', (
    t,
  ) async {
    final card = Note(
      uid: 'k',
      summary: 'card',
      categories: [cardTag],
      description: 'status: todo\ndue: 2020-01-01\n\nx',
    )..extraLines.add(mine);
    final s = await _app(t, notes: [card], tasks: [], events: []);
    expect(_uids(s, 'overdue'), {'k'});
    await t.tap(_k('home-overdue-today-k'));
    await t.pumpAndSettle();
    expect(
      PlanItem.fromNote(s.tree.find('k')!.note).due,
      wallDay(wallNow(DateTime.now())),
    );
    await t.runAsync(() => s.setNoteDue('k', null));
    expect(s.tree.find('k')!.note.description, isNot(contains('due:')));
  });

  testWidgets('a summary count opens My issues on that bucket', (t) async {
    final s = await _app(
      t,
      tasks: [mkTask('late', days: -2)..extraLines.add(mine)],
    );
    await t.tap(_k('home-tile-overdue'));
    await t.pumpAndSettle();
    expect(s.myWorkTab, MyWorkTab.tasks);
    expect(_k('wt-title-late'), findsOneWidget);
  });

  testWidgets('pinned projects lead the dock', (t) async {
    final s = await _app(t);
    s.openProjectTab('b');
    s.openProjectTab('a');
    s.toggleProjectPin('b');
    s.showHome();
    await t.pumpAndSettle();
    expect(s.isProjectPinned('b'), isTrue);
    final dock = s.dockProjects(DateTime.now());
    expect([for (final p in dock) p.uid], ['b', 'a']);
    expect(dock.first.pinned, isTrue);
    s.toggleProjectPin('b');
    expect(s.isProjectPinned('b'), isFalse);
  });

  testWidgets('an empty Space shows the empty states', (t) async {
    final s = await _app(t, notes: [], tasks: [], events: []);
    expect(_k('home-overdue'), findsNothing);
    expect(_k('home-today-empty'), findsOneWidget);
    expect(_k('home-next-empty'), findsOneWidget);
    expect(_k('home-projects-empty'), findsOneWidget);
    expect(s.nav.rowsOf(KeyNav.homeList), isEmpty);
  });

  testWidgets('switching Space on Home keeps Home', (t) async {
    final storage = MemoryStorage();
    final c = catalogWithPlanning(
      storage,
      planningSeed: SeedNotes([Note(uid: 'n1', summary: 'Planning note')]),
    );
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();
    await s.goHome();
    await t.pumpAndSettle();
    expect(_k('home-page'), findsOneWidget);
    await s.createSpace('Other');
    final other = s.currentSpaceId!;
    await s.switchSpace('planning');
    // The Spaces panel keeps a list section; Home must stay Home.
    s.setSection(Section.overview); // not supported here: resolves to Notes
    s.showHome();
    await s.switchSpace(other);
    await t.pumpAndSettle();
    // Still on the Home tab; a shared workspace shows its Overview there.
    expect(s.atHome, isTrue);
    expect(_k('ws-overview'), findsOneWidget);
  });

  testWidgets('the Home action returns to the dashboard from an Overview', (
    t,
  ) async {
    final s = await _app(t);
    s.openProjectTab('a');
    await t.pumpAndSettle();
    expect(s.mainProjectUid, 'a');
    await t.tap(_k('rail-home'));
    await t.pumpAndSettle();
    expect(_k('home-page'), findsOneWidget);
    expect(s.activeTab, isNull);
    expect(s.scopeUid, isNull, reason: 'Home is personal');
  });

  testWidgets('Home has no view switcher and no Columns toggle', (t) async {
    await _app(t);
    expect(_k('home-tabs'), findsNothing);
    expect(_k('home-tab-overview'), findsNothing);
    expect(_k('home-tab-board'), findsNothing);
    expect(_k('home-tab-events'), findsNothing);
    expect(_k('home-tab-notes'), findsNothing);
    expect(_k('home-strip'), findsNothing);
    expect(_k('home-focus-day'), findsNothing);
    expect(_k('home-cols'), findsNothing);
    // The Overview is the page: no other Home view renders.
    expect(_k('home-page'), findsOneWidget);
    expect(_k('calendar-view'), findsNothing);
    expect(_k('home-board-tab'), findsNothing);
    expect(_k('home-notes-tab'), findsNothing);
  });

  for (final (key, page) in [('home-inbox-all', 'ws-page-inbox')]) {
    testWidgets('phone: $key opens the page', (t) async {
      await _app(t, size: const Size(360, 800));
      await t.ensureVisible(_k(key));
      await t.tap(_k(key));
      await t.pumpAndSettle();
      // The page takes the main area; the phone's side menu stays shut.
      expect(_k(page), findsOneWidget);
      expect(_k('home-page'), findsNothing);
      expect(_k('side-menu'), findsNothing);
    });
  }

  testWidgets('the Home tab is named after the Space', (t) async {
    final storage = MemoryStorage();
    final c = catalogWithPlanning(storage, planningSeed: SeedNotes(const []));
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    await s.load();
    expect(s.homeTitle, s.currentSpaceName);
    expect(s.mainPageTitle, s.currentSpaceName);
    expect(await s.renameSpace('Studio'), isNull);
    expect(s.homeTitle, 'Studio');
    // No Space name: back to the plain word.
    expect(AppState(SeedNotes(const [])).homeTitle, 'Home');
  });

  testWidgets('phone: one column, nothing overflows', (t) async {
    await _app(t, size: const Size(360, 800));
    expect(_k('home-page'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.ensureVisible(_k('home-projects'));
    expect(t.takeException(), isNull);
  });

  testWidgets('wide: Overdue, Today left; Next 7 days, Projects right', (
    t,
  ) async {
    await _app(t, tasks: [mkTask('late', days: -2)..extraLines.add(mine)]);
    final left = t.getTopLeft(_k('home-today')).dx;
    final right = t.getTopLeft(_k('home-next')).dx;
    expect(right, greaterThan(left));
    expect(t.getTopLeft(_k('home-overdue')).dx, left);
    expect(t.getTopLeft(_k('home-inbox')).dx, left);
    expect(t.getTopLeft(_k('home-projects')).dx, right);
    expect(t.takeException(), isNull);
  });

  testWidgets('700 px is one column in the page order', (t) async {
    final s = await _app(t, size: const Size(700, 900));
    expect(s.nav.homeColumns, isEmpty);
    expect(
      t.getTopLeft(_k('home-next')).dy,
      lessThan(t.getTopLeft(_k('home-projects')).dy),
    );
    expect(t.takeException(), isNull);
  });
}
