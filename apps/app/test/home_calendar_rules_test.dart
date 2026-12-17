import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/home_calendar_rules.dart';
import 'package:flutter_test/flutter_test.dart';

Task _task(String uid, {String? who}) {
  final t = Task(uid: uid, summary: uid, due: ICalDate.date(2026, 12, 20));
  if (who != null) setAssigneeLine(t.extraLines, who);
  return t;
}

Note _card(String uid, {String? who}) {
  final n = Note(
    uid: uid,
    summary: uid,
    description: 'status: todo\ndue: 2026-12-21\n\nx',
    categories: [cardTag, 'status-todo'],
  );
  if (who != null) setAssigneeLine(n.extraLines, who);
  return n;
}

void main() {
  final ev = Event(
    uid: 'e',
    summary: 'e',
    dtstart: ICalDate.date(2026, 12, 19),
  );
  HomeCalendarFeed feed({
    HomeCalendarScope scope = const HomeCalendarScope(),
    bool Function(String)? visible,
  }) => buildHomeCalendarFeed(
    tasks: [
      (spaceId: 'a', item: _task('mine', who: 'tm')),
      (spaceId: 'b', item: _task('other', who: 'ann')),
      (spaceId: 'b', item: _task('loose')),
    ],
    cards: [(spaceId: 'b', item: _card('card', who: 'tm'))],
    events: [
      (spaceId: 'sys', item: ev),
      (
        spaceId: 'b',
        item: Event(uid: 'e2', dtstart: ICalDate.date(2026, 12, 17)),
      ),
    ],
    me: 'tm',
    scope: scope,
    visible: visible ?? (id) => id != 'sys',
  );

  test('mine only keeps my tasks and dated cards, events always show', () {
    final f = feed();
    expect(f.tasks.map((t) => t.uid), ['mine', 'card']);
    expect(f.events.map((e) => e.uid), ['e2']);
    expect(f.spaceOf['card'], 'b');
  });

  test('without mine only every task shows; the system Space never does', () {
    final f = feed(scope: const HomeCalendarScope(mineOnly: false));
    expect(f.tasks.map((t) => t.uid), ['mine', 'other', 'loose', 'card']);
    expect(f.events.map((e) => e.uid), ['e2']);
  });

  test('a workspace filter keeps only those workspaces', () {
    final f = feed(scope: const HomeCalendarScope(spaces: {'a'}));
    expect(f.tasks.map((t) => t.uid), ['mine']);
    expect(f.events, isEmpty);
  });
}
