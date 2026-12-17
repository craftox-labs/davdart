import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/home_today_rules.dart';
import 'package:davdart_app/state/task_list_rules.dart';
import 'package:davdart_app/state/workspace_stats.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Task _mine(String uid, int days) {
  final t = mkTask(uid, days: days);
  setAssigneeLine(t.extraLines, 'tm');
  return t;
}

void main() {
  test('a timed item due earlier today is due today, not overdue', () {
    final now = DateTime.utc(2026, 12, 17, 12);
    final t = Task(
      uid: 'early',
      summary: 'early',
      due: ICalDate.utc(DateTime.utc(2026, 12, 17, 1)),
      status: 'NEEDS-ACTION',
    );
    setAssigneeLine(t.extraLines, 'tm');
    final entries = tasksViewEntries(
      tasks: [(spaceId: 'w', item: t)],
      openSpaceId: 'w',
      projectOf: (_, _) => null,
      cardTitles: const {},
      me: 'tm',
      now: now,
    );
    final p = planToday(
      entries: entries,
      events: const [],
      openSpaceId: 'w',
      spaceLabel: (s) => s,
      now: now,
    );
    expect(p.overdue, isEmpty);
    expect(p.today.map((i) => i.uid), ['early']);
  });

  test('day seven is inside the window for tasks, cards and events', () {
    final now = DateTime.utc(2026, 12, 17, 12);
    final ev = Event(
      uid: 'e7',
      summary: 'e7',
      dtstart: ICalDate.date(2026, 12, 24),
    );
    final p = planToday(
      entries: const [],
      events: [(spaceId: 'w', item: ev)],
      openSpaceId: 'w',
      spaceLabel: (s) => s,
      now: now,
    );
    expect(p.next.map((i) => i.uid), ['e7']);
    final s = WorkspaceStats.compute(
      projects: const [],
      tasks: const [],
      notes: const [],
      events: [ev],
      projectOf: (_) => null,
      now: now,
    );
    expect(s.upcoming.map((i) => i.uid), ['e7']);
  });

  test(
    'Today plan: overdue oldest first, agenda untimed first, next by day',
    () {
      final card = Note(
        uid: 'k',
        summary: 'card',
        categories: [cardTag],
        description: 'status: todo\n\nx',
      );
      setAssigneeLine(card.extraLines, 'tm');
      final entries = tasksViewEntries(
        tasks: [
          (spaceId: 'w', item: _mine('late2', -1)),
          (spaceId: 'w', item: _mine('late5', -5)),
          (spaceId: 'w', item: _mine('now', 0)),
          (spaceId: 'w', item: _mine('soon', 2)),
          (spaceId: 'w', item: _mine('far', 30)),
          (spaceId: 'w', item: mkTask('theirs', days: -3)),
        ],
        cards: [(spaceId: 'x', item: card)],
        openSpaceId: 'w',
        projectOf: (_, _) => null,
        cardTitles: const {},
        me: 'tm',
        now: DateTime.now(),
      );
      final ev = mkEvent('ev', days: 0);
      final p = planToday(
        entries: entries,
        events: [(spaceId: 'w', item: ev)],
        openSpaceId: 'w',
        spaceLabel: (s) => s,
        now: DateTime.now(),
      );
      expect(p.overdue.map((e) => e.uid), ['late5', 'late2']);
      expect(p.dueToday, 1);
      expect(p.today.map((i) => i.uid).toSet(), {'now', 'ev'});
      expect(p.next.map((i) => i.uid), ['soon']);
    },
  );

  test('dock: pins first, recents interleaved, deduped, capped, live only', () {
    final order = dockOrder(
      pins: [(spaceId: 'b', uid: 'p2'), (spaceId: 'a', uid: 'gone')],
      recents: {
        'a': ['a1', 'a2', 'gone'],
        'b': ['p2', 'b1'],
      },
      live: (k) => k.uid != 'gone',
      limit: 4,
    );
    expect([for (final k in order) k.uid], ['p2', 'a1', 'a2', 'b1']);
  });
}
