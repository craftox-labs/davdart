import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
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
  s.showWorkspacePage(WorkspacePage.calendar);
  await t.pumpAndSettle();
  return s;
}

/// Lets forui's 100 ms tooltip-exit timer of a tapped button run out.
Future<void> _end(WidgetTester t) async {
  await t.pump(const Duration(milliseconds: 400));
}

/// A due day in another year, near today so the agenda still lists it.
int _otherYearDay() {
  final n = DateTime.now();
  final today = DateTime(n.year, n.month, n.day);
  final next = DateTime(n.year + 1, 1, 1).difference(today).inDays;
  return next <= 30
      ? next
      : DateTime(n.year - 1, 12, 31).difference(today).inDays;
}

void main() {
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() => LocalZone.use(null));

  group('calendar agenda', () {
    testWidgets('an overdue task has its own group and shows its day', (
      t,
    ) async {
      await _calendar(
        t,
        tasks: [mkTask('late', summary: 'Late thing', days: -2)],
      );
      // Still open, so it is listed as Overdue with the day it was due: "Due"
      // in red alone would not say when.
      expect(_k('agenda-overdue'), findsOneWidget);
      expect(_k('agenda-today'), findsNothing);
      expect(_agenda('agenda-task-late'), findsOneWidget);
      expect(_agenda('task-day-late'), findsOneWidget);
    });

    testWidgets('an overdue day outside this month names the month', (t) async {
      await _calendar(
        t,
        tasks: [mkTask('old', summary: 'Old thing', days: -40)],
      );
      final shown = t.widget<Text>(_k('task-day-old'));
      expect(shown.data, matches(RegExp(r'^\w{3} \d{1,2} [A-Z][a-z]{2}')));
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

    testWidgets(
      'wide, the day card and the agenda stand in a column beside the grid',
      (t) async {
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
        final day = t.getRect(_k('calendar-day-card'));
        // The right column: the picked day's card first, sharing the grid's top
        // edge, the agenda under it.
        expect(agenda.left, greaterThan(grid.right));
        expect(day.left, closeTo(agenda.left, 1));
        expect(day.top, closeTo(grid.top, 1));
        expect(agenda.top, greaterThanOrEqualTo(day.bottom));
        expect(agenda.width, lessThan(grid.width));
        expect(agenda.height, isPositive);
        expect(_agendaText('Review'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );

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
      // The same stack band at 320: one band, one boot.
      t.view.physicalSize = const Size(320, 700);
      await t.pumpAndSettle();
      expect(_k('calendar-agenda'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('a day in another year wraps in the lead column', (t) async {
      await _calendar(
        t,
        size: const Size(360, 800),
        tasks: [
          mkTask('now', summary: 'Today thing', days: 0),
          mkTask('later', summary: 'Other year thing', days: _otherYearDay()),
        ],
      );
      final label = t.widget<Text>(_agenda('task-day-later'));
      expect(label.data, matches(RegExp(r'\d{4}$')));
      expect(label.maxLines, 2);
      expect(label.overflow, isNot(TextOverflow.ellipsis));
      expect(
        t.getRect(_agenda('task-day-later')).height,
        greaterThan(t.getRect(_agenda('task-time-later')).height),
      );
      // The width is unchanged, so both rows' titles start together.
      expect(
        t.getRect(_agendaText('Other year thing')).left,
        closeTo(t.getRect(_agendaText('Today thing')).left, 1),
      );
      expect(t.takeException(), isNull);
    });

    testWidgets('narrow, an event row has time and title on one centre line', (
      t,
    ) async {
      await _calendar(
        t,
        size: const Size(360, 800),
        events: [mkEvent('standup', summary: 'Standup', days: 0)],
      );
      final time = t.getCenter(_agenda('event-time-standup'));
      final title = t.getCenter(_agendaText('Standup'));
      expect(time.dy, closeTo(title.dy, 1));
      expect(t.takeException(), isNull);
    });
  });
}
