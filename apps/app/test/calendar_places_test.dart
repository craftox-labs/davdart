import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/event_rules.dart';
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

final _notes = [
  _folder('c', 'Projects', container: true),
  _folder('p', 'Alpha', parent: 'c'),
];

/// A loose event and task, and the project's own: a project's Calendar shows
/// only the project's.
Future<AppState> _app(WidgetTester t) => pumpTasksApp(
  t,
  notes: _notes,
  events: [
    mkEvent('le', summary: 'Loose ev', days: 0),
    mkEvent('pe', summary: 'Project ev', days: 0, parent: 'p'),
  ],
  tasks: [
    mkTask('lt', summary: 'Loose task', days: 0),
    mkTask('pt', summary: 'Project task', days: 0, parent: 'p'),
  ],
);

/// The day one away from today, in the same month (there is one on the 1st).
DateTime _otherDay() {
  final n = DateTime.now();
  final d = n.day == 1
      ? n.add(const Duration(days: 1))
      : n.add(const Duration(days: -1));
  return DateTime.utc(d.year, d.month, d.day);
}

/// Presses the day [d] on its date number: the cell's own press, which never
/// lands on a chip inside the cell (a chip opens its item instead).
Future<void> _pressDay(WidgetTester t, DateTime d) =>
    t.tap(find.byKey(Key('calendar-number-${d.year}-${d.month}-${d.day}')));

void main() {
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() => LocalZone.use(null));

  testWidgets('a chip opens its event in a project Calendar', (t) async {
    // Wide enough for the calendar's chips (the grid needs 600 px of its own).
    final s = await _app(t);
    s.openProjectTab('p');
    s.setProjectTab('p', ProjectTab.calendar);
    await t.pumpAndSettle();
    final day = wallDay(wallNow(DateTime.now()));
    final id = '${day.year}-${day.month}-${day.day}';
    // The project's own event's chip opens it.
    await t.tap(
      find.descendant(
        of: find.byKey(Key('calendar-day-$id')),
        matching: find.text('Project ev'),
      ),
    );
    await t.pumpAndSettle();
    expect(s.peekUid, 'pe');
  });

  testWidgets(
    'a project Calendar shows that project items only, and adds to it',
    (t) async {
      final s = await _app(t);
      s.openProjectTab('p');
      s.setProjectTab('p', ProjectTab.calendar);
      await t.pumpAndSettle();
      expect(_k('proj-calendar-tab'), findsOneWidget);
      expect(find.text('Project ev'), findsWidgets);
      expect(find.text('Loose ev'), findsNothing);
      final day = _otherDay();
      await _pressDay(t, day);
      await t.pumpAndSettle();
      // The project's day card sits under the full-width grid (Home's shape),
      // so on a wide window it is below the fold.
      await t.ensureVisible(_k('calendar-add-event'));
      await t.pumpAndSettle();
      await t.tap(_k('calendar-add-event'));
      await t.pumpAndSettle();
      await t.enterText(_k('new-event-title'), 'Site visit');
      await t.pump();
      await t.tap(_k('new-event-add'));
      await t.pumpAndSettle();
      final made = s.events.firstWhere((e) => e.summary == 'Site visit');
      expect(made.dtstart!.localDay, day);
      // Added in the project, not Personal.
      expect(made.parentUid, 'p');
      await t.pump(const Duration(seconds: 1));
    },
  );

  testWidgets('with no day picked the panel follows its saved prefs', (
    t,
  ) async {
    final storage = MemoryStorage();
    storage.write('davdart.events.upcoming.collapsed.v1', 'true');
    final s = await pumpTasksApp(
      t,
      prefs: storage,
      events: [mkEvent('ev-later', summary: 'Later ev', days: 5)],
    );
    s.setSection(Section.events);
    await t.pumpAndSettle();
    expect(s.homeDay, isNull);
    expect(_k('calendar-day-pin'), findsNothing);
    expect(
      find.descendant(of: _k('events-panel'), matching: find.text('Later ev')),
      findsNothing,
    );
  });

  testWidgets(
    'a project Calendar takes its subfolders, never another project',
    (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          _folder('c', 'Projects', container: true),
          _folder('p', 'Alpha', parent: 'c'),
          _folder('ps', 'Work', parent: 'p'),
          _folder('q', 'Beta', parent: 'c'),
        ],
        events: [
          mkEvent('p1', summary: 'Alpha ev', days: 0, parent: 'p'),
          mkEvent('p2', summary: 'Alpha sub ev', days: 0, parent: 'ps'),
          mkEvent('q1', summary: 'Beta ev', days: 0, parent: 'q'),
        ],
        tasks: [mkTask('p3', summary: 'Alpha sub task', days: 0, parent: 'ps')],
      );
      s.openProjectTab('p');
      s.setProjectTab('p', ProjectTab.calendar);
      await t.pumpAndSettle();
      expect(find.text('Alpha ev'), findsWidgets);
      expect(find.text('Alpha sub ev'), findsWidgets);
      expect(find.text('Beta ev'), findsNothing);
      final today = wallDay(wallNow(DateTime.now()));
      await _pressDay(t, today);
      await t.pumpAndSettle();
      final card = _k('calendar-day-card');
      expect(
        find.descendant(of: card, matching: find.text('Alpha ev')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.text('Alpha sub task')),
        findsOneWidget,
      );
      // The other project's Calendar is its own scope and its own state.
      s.openProjectTab('q');
      s.setProjectTab('q', ProjectTab.calendar);
      await t.pumpAndSettle();
      expect(find.text('Beta ev'), findsWidgets);
      expect(find.text('Alpha ev'), findsNothing);
      await t.pump(const Duration(seconds: 1));
    },
  );
}
