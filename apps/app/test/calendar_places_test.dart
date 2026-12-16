import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/section_registry.dart';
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

/// The day card's one "+": a single kind taps through, several open the picker.
Future<void> _tapAddEvent(WidgetTester t) async {
  await t.tap(_k('calendar-add-day'));
  await t.pumpAndSettle();
  final row = _k('property-option-calendar-day-add-event');
  if (row.evaluate().isNotEmpty) await t.tap(row);
}

void main() {
  setUp(() {
    workspaceListPages = true;
    projectCalendarTab = true;
  });
  tearDown(() {
    workspaceListPages = false;
    projectCalendarTab = false;
  });

  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() => LocalZone.use(null));

  testWidgets(
    'a project Calendar shows that project items only, adds to it, and a chip opens its event',
    (t) async {
      final s = await _app(t);
      s.openProjectTab('p');
      s.setProjectTab('p', ProjectTab.calendar);
      await t.pumpAndSettle();
      // The project's own event's chip opens it.
      final day0 = wallDay(wallNow(DateTime.now()));
      final id = '${day0.year}-${day0.month}-${day0.day}';
      await t.tap(
        find.descendant(
          of: find.byKey(Key('calendar-day-$id')),
          matching: find.text('Project ev'),
        ),
      );
      await t.pumpAndSettle();
      expect(s.peekUid, 'pe');
      s.select(null);
      await t.pumpAndSettle();
      expect(_k('proj-calendar-tab'), findsOneWidget);
      expect(find.text('Project ev'), findsWidgets);
      expect(find.text('Loose ev'), findsNothing);
      final day = _otherDay();
      await _pressDay(t, day);
      await t.pumpAndSettle();
      // The project's day card sits under the full-width grid (Home's shape),
      // so on a wide window it is below the fold.
      await t.ensureVisible(_k('calendar-add-day'));
      await t.pumpAndSettle();
      await _tapAddEvent(t);
      await t.pumpAndSettle();
      await t.enterText(_k('new-event-title'), 'Site visit');
      await t.pump();
      await t.tap(_k('new-event-add'));
      await t.pumpAndSettle();
      final made = s.events.firstWhere((e) => e.summary == 'Site visit');
      expect(made.dtstart!.localDay, day);
      // Added in the project, not Personal.
      expect(made.parentUid, 'p');
      await t.pump(const Duration(milliseconds: 400));
    },
  );

  testWidgets(
    'with no day picked the panel follows prefs; subfolders stay in their own project',
    (t) async {
      final storage = MemoryStorage();
      storage.write('davdart.events.upcoming.collapsed.v1', 'true');
      final s = await pumpTasksApp(
        t,
        prefs: storage,
        notes: [
          _folder('c', 'Projects', container: true),
          _folder('p', 'Alpha', parent: 'c'),
          _folder('ps', 'Work', parent: 'p'),
          _folder('q', 'Beta', parent: 'c'),
        ],
        events: [
          mkEvent('ev-later', summary: 'Later ev', days: 5),
          mkEvent('p1', summary: 'Alpha ev', days: 0, parent: 'p'),
          mkEvent('p2', summary: 'Alpha sub ev', days: 0, parent: 'ps'),
          mkEvent('q1', summary: 'Beta ev', days: 0, parent: 'q'),
        ],
        tasks: [mkTask('p3', summary: 'Alpha sub task', days: 0, parent: 'ps')],
      );
      s.setSection(Section.events);
      await t.pumpAndSettle();
      expect(s.homeDay, isNull);
      expect(_k('calendar-day-pin'), findsNothing);
      expect(
        find.descendant(
          of: _k('events-panel'),
          matching: find.text('Later ev'),
        ),
        findsNothing,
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
      await t.pump(const Duration(milliseconds: 400));
    },
  );
}
