import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/workspace_session.dart';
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
];

Future<dynamic> _app(
  WidgetTester t, {
  Size size = const Size(1700, 900),
  bool items = true,
}) async {
  final s = await pumpTasksApp(
    t,
    notes: _notes,
    size: size,
    events: items
        ? [
            mkEvent('pe', summary: 'Alpha kickoff', parent: 'a'),
            mkEvent('be', summary: 'Beta review', parent: 'b', hour: 14),
            mkEvent('le', summary: 'Loose lunch', hour: 12),
          ]
        : const [],
    tasks: items
        ? [
            mkTask('pt', summary: 'Alpha chore', parent: 'a', days: 0),
            mkTask('lt', summary: 'Loose chore', days: 0),
          ]
        : const [],
  );
  await s.activateTab(null);
  s.showWorkspacePage(WorkspacePage.calendar);
  await t.pumpAndSettle();
  return s;
}

void main() {
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() => LocalZone.use(null));

  testWidgets('shows the workspace, projects included, not a placeholder', (
    t,
  ) async {
    await _app(t);
    expect(_k('ws-page-calendar'), findsOneWidget);
    // No page byline: the calendar fills the page.
    expect(find.text('Events and dated tasks across 2 projects'), findsNothing);
    expect(_k('ws-subtitle'), findsNothing);
    expect(_k('placeholder-ws-calendar'), findsNothing);
    expect(_k('calendar-view'), findsOneWidget);
    expect(_k('calendar-scale'), findsOneWidget);
    // Today is picked: its agenda lists the project items and the loose ones.
    for (final u in ['pe', 'be', 'le']) {
      expect(_k('calendar-event-$u'), findsOneWidget, reason: u);
    }
    for (final u in ['pt', 'lt']) {
      expect(_k('calendar-task-$u'), findsOneWidget, reason: u);
    }
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('an item opens without making a page tab', (t) async {
    final s = await _app(t);
    final tabs = s.tabs.length;
    // The toolbar sits above the grid: the picked day's card is below the
    // fold in a 900-high window.
    await t.ensureVisible(_k('calendar-event-pe'));
    await t.pumpAndSettle();
    await t.tap(_k('calendar-event-pe'));
    await t.pumpAndSettle();
    expect(s.peekUid == 'pe' || s.mainEventUid == 'pe', isTrue);
    expect(s.tabs.length, lessThanOrEqualTo(tabs + 1));
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the picked day and scale are the page\'s own', (t) async {
    final s = await _app(t);
    expect(s.homeDay, isNull);
    await t.tap(_k('calendar-next'));
    await t.pumpAndSettle();
    expect(s.homeDay, isNull);
    expect(_k('calendar-empty'), findsOneWidget);
    await t.tap(_k('calendar-today'));
    await t.pumpAndSettle();
    expect(_k('calendar-event-pe'), findsOneWidget);
    await t.tap(_k('calendar-scale-week'));
    await t.pumpAndSettle();
    expect(_k('calendar-time-week'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a workspace without items shows the empty day', (t) async {
    await _app(t, items: false);
    expect(_k('calendar-empty'), findsOneWidget);
    expect(find.text('Nothing on this day'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a long agenda never stretches the month grid', (t) async {
    final s = await pumpTasksApp(
      t,
      size: const Size(1700, 900),
      notes: _notes,
      events: [
        for (var d = 0; d < 10; d++)
          for (var i = 0; i < 3; i++)
            mkEvent('e$d-$i', summary: 'Event $d $i', days: d, hour: 9 + i),
      ],
    );
    await s.activateTab(null);
    s.showWorkspacePage(WorkspacePage.calendar);
    await t.pumpAndSettle();
    // Side by side, the agenda is the taller cell: the grid card keeps its
    // own height instead of being stretched under its weeks.
    expect(_k('calendar-agenda'), findsOneWidget);
    final grid = t.getRect(_k('calendar-grid'));
    final agenda = t.getRect(_k('calendar-agenda'));
    expect(agenda.height, greaterThan(grid.height));
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('phone: one column, the agenda under the grid', (t) async {
    await _app(t, size: const Size(390, 900));
    expect(_k('calendar-day-card'), findsOneWidget);
    expect(_k('calendar-event-pe'), findsOneWidget);
    final grid = t.getRect(_k('calendar-month'));
    final card = t.getRect(_k('calendar-day-card'));
    expect(card.top, greaterThanOrEqualTo(grid.bottom));
    expect(t.takeException(), isNull);
    await t.pump(const Duration(seconds: 1));
  });
}
