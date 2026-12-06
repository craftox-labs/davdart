import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/agenda_card.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

/// A widget inside the calendar page's agenda strip.
Finder _agenda(String k) =>
    find.descendant(of: _k('calendar-agenda'), matching: _k(k));

Finder _agendaText(String x) =>
    find.descendant(of: _k('calendar-agenda'), matching: find.text(x));

/// The personal Calendar page in the app shell, at [size].
Future<AppState> _calendar(
  WidgetTester t, {
  Size size = const Size(1200, 900),
  List<Event> events = const [],
  List<Task> tasks = const [],
}) async {
  final s = await pumpTasksApp(t, events: events, tasks: tasks, size: size);
  s.showPersonalPage(Section.events);
  await t.pumpAndSettle();
  return s;
}

/// Tears the app down and lets forui's tooltip hide timers run out.
Future<void> _end(WidgetTester t) async {
  await t.pump(const Duration(seconds: 1));
}

void main() {
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() => LocalZone.use(null));

  group('calendar agenda', () {
    testWidgets('lists events and due tasks from today, not the past', (
      t,
    ) async {
      await _calendar(
        t,
        events: [
          mkEvent('standup', summary: 'Standup', days: 0),
          mkEvent('lunch', summary: 'Lunch', days: 1, hour: 12),
          mkEvent('review', summary: 'Review', days: 4, hour: 15),
          mkEvent('old', summary: 'Last week', days: -3, hour: 10),
        ],
        tasks: [
          mkTask('due-soon', summary: 'Book a room', days: 3),
          mkTask('undated', summary: 'Someday'),
          mkTask('done', summary: 'Already done', days: 1, status: 'COMPLETED'),
        ],
      );
      // The card and its three groups, rows from today onwards.
      expect(_k('calendar-agenda'), findsOneWidget);
      expect(_agendaText('AGENDA'), findsOneWidget);
      expect(_k('agenda-today'), findsOneWidget);
      expect(_k('agenda-tomorrow'), findsOneWidget);
      expect(_k('agenda-upcoming'), findsOneWidget);
      for (final u in ['standup', 'lunch', 'review']) {
        // Not repeated per day: one row per occurrence.
        expect(_agenda('agenda-event-row-$u'), findsOneWidget, reason: u);
      }
      expect(_agendaText('Standup'), findsOneWidget);
      expect(_agendaText('Lunch'), findsOneWidget);
      // A due task rides as an agenda row, marked as one.
      expect(_agenda('agenda-task-due-soon'), findsOneWidget);
      expect(_agendaText('Book a room'), findsOneWidget);
      expect(_agendaText('Task'), findsOneWidget);
      // Past events, undated and closed tasks stay out.
      expect(_agendaText('Last week'), findsNothing);
      expect(_k('agenda-task-undated'), findsNothing);
      expect(_agendaText('Already done'), findsNothing);
      await _end(t);
    });

    testWidgets('the calendar search narrows the agenda with the grid', (
      t,
    ) async {
      await _calendar(
        t,
        events: [
          mkEvent('alpha', summary: 'Alpha kickoff', days: 0),
          mkEvent('beta', summary: 'Beta review', days: 2, hour: 14),
        ],
        tasks: [mkTask('chore', summary: 'Alpha chore', days: 3)],
      );
      expect(_agendaText('Beta review'), findsOneWidget);
      await t.enterText(
        find.descendant(
          of: _k('cal-search'),
          matching: find.byType(EditableText),
        ),
        'alpha',
      );
      await t.pumpAndSettle();
      // The matches stay, the other event goes, in the agenda as on the grid.
      expect(_agenda('agenda-event-row-alpha'), findsOneWidget);
      expect(_agendaText('Alpha kickoff'), findsOneWidget);
      expect(_agenda('agenda-task-chore'), findsOneWidget);
      expect(_agendaText('Alpha chore'), findsOneWidget);
      expect(_agenda('agenda-event-row-beta'), findsNothing);
      // Gone from the grid too, not just from the agenda.
      expect(find.text('Beta review'), findsNothing);
      await _end(t);
    });

    testWidgets('the panel and the page build their rows from AgendaRow', (
      t,
    ) async {
      final s = await _calendar(
        t,
        events: [
          mkEvent('standup', summary: 'Standup', days: 0),
          mkEvent('lunch', summary: 'Lunch', days: 1, hour: 12),
        ],
        tasks: [mkTask('due-soon', summary: 'Book a room', days: 3)],
      );
      // The Events panel beside the calendar lists the same agenda.
      s.setSection(Section.events);
      await t.pumpAndSettle();
      final panelRows = find.descendant(
        of: _k('events-view'),
        matching: find.byType(AgendaRow),
      );
      final pageRows = find.descendant(
        of: _k('calendar-agenda'),
        matching: find.byType(AgendaRow),
      );
      expect(panelRows, findsWidgets);
      expect(pageRows, findsWidgets);
      // One row widget for both, not a copy per surface.
      expect(t.widgetList<AgendaRow>(panelRows).length, greaterThan(0));
      expect(t.widgetList<AgendaRow>(pageRows).length, greaterThan(0));
      await _end(t);
    });

    testWidgets('wide, the agenda stands beside the grid, not under it', (
      t,
    ) async {
      await _calendar(
        t,
        size: const Size(1600, 900),
        events: [
          mkEvent('standup', summary: 'Standup', days: 0),
          mkEvent('review', summary: 'Review', days: 4, hour: 15),
        ],
      );
      final grid = t.getRect(_k('calendar-grid'));
      final agenda = t.getRect(_k('calendar-agenda'));
      // Same row, to the grid's right, sharing its top edge.
      expect(agenda.left, greaterThan(grid.right));
      expect(agenda.top, closeTo(grid.top, 1));
      expect(agenda.width, lessThan(grid.width));
      expect(agenda.height, isPositive);
      expect(_agendaText('Review'), findsOneWidget);
      expect(t.takeException(), isNull);
      await _end(t);
    });

    testWidgets('narrow, the agenda goes under the grid and its day card', (
      t,
    ) async {
      await _calendar(
        t,
        size: const Size(360, 800),
        events: [
          mkEvent('standup', summary: 'Standup', days: 0),
          mkEvent('review', summary: 'Review', days: 4, hour: 15),
        ],
      );
      final grid = t.getRect(_k('calendar-grid'));
      final day = t.getRect(_k('calendar-day-card'));
      final agenda = t.getRect(_k('calendar-agenda'));
      expect(day.top, greaterThanOrEqualTo(grid.bottom));
      expect(agenda.top, greaterThanOrEqualTo(day.bottom));
      expect(agenda.width, closeTo(grid.width, 1));
      expect(t.takeException(), isNull);
      await _end(t);
    });

    testWidgets('no overflow at 320 wide', (t) async {
      await _calendar(
        t,
        size: const Size(320, 700),
        events: [
          mkEvent('standup', summary: 'Standup', days: 0),
          mkEvent('lunch', summary: 'Lunch', days: 1, hour: 12),
        ],
        tasks: [mkTask('due-soon', summary: 'Book a room', days: 3)],
      );
      expect(_k('calendar-agenda'), findsOneWidget);
      expect(t.takeException(), isNull);
      await _end(t);
    });
  });
}
