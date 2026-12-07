import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/calendar_list_rules.dart';
import 'package:flutter_test/flutter_test.dart';

Event _event({
  String summary = 'Kickoff',
  String description = '',
  String location = '',
}) => Event(
  uid: 'e',
  summary: summary,
  description: description,
  location: location,
  dtstart: ICalDate.date(2026, 11, 20),
  dtend: ICalDate.date(2026, 11, 21),
);

Task _task({String summary = 'Chore', String description = ''}) => Task(
  uid: 't',
  summary: summary,
  description: description,
  due: ICalDate.date(2026, 11, 20),
);

void main() {
  test('an empty filter keeps every item', () {
    const f = CalendarFilter();
    expect(f.active, 0);
    expect(f.narrowing, isFalse);
    expect(f.matchesEvent(_event()), isTrue);
    expect(f.matchesTask(_task()), isTrue);
  });

  test('the search reads the title, the body and an event location', () {
    expect(const CalendarFilter(query: 'kick').matchesEvent(_event()), isTrue);
    expect(
      const CalendarFilter(query: 'agenda')
          .matchesEvent(_event(description: 'Agenda: review')),
      isTrue,
    );
    expect(
      const CalendarFilter(query: 'room 4')
          .matchesEvent(_event(location: 'Room 4')),
      isTrue,
    );
    expect(const CalendarFilter(query: 'zzz').matchesEvent(_event()), isFalse);
    expect(const CalendarFilter(query: 'zzz').narrowing, isTrue);
  });

  test('the kind keeps one of the two, and both kinds is no filter', () {
    const events = CalendarFilter(kinds: {CalendarKind.events});
    expect(events.matchesEvent(_event()), isTrue);
    expect(events.matchesTask(_task()), isFalse);
    expect(events.active, 1);
    const both = CalendarFilter(
      kinds: {CalendarKind.events, CalendarKind.tasks},
    );
    expect(both.matchesEvent(_event()), isTrue);
    expect(both.matchesTask(_task()), isTrue);
  });

  test('the project keeps its items and the loose ones on request', () {
    const inAlpha = CalendarFilter(projects: {'alpha'});
    expect(inAlpha.matchesEvent(_event(), projectUid: 'alpha'), isTrue);
    expect(inAlpha.matchesEvent(_event(), projectUid: 'beta'), isFalse);
    expect(inAlpha.matchesEvent(_event()), isFalse);
    const loose = CalendarFilter(projects: {CalendarFilter.noProject});
    expect(loose.matchesEvent(_event()), isTrue);
    expect(loose.matchesTask(_task(), projectUid: 'alpha'), isFalse);
  });

  test('the tag filter keeps the items carrying any selected tag', () {
    final event = _event();
    event.categories = ['home', 'status-confirmed'];
    final task = _task();
    task.categories = ['work'];
    const home = CalendarFilter(tags: {'home'});
    expect(home.matchesEvent(event), isTrue);
    expect(home.matchesTask(task), isFalse);
    expect(home.active, 1);
    const any = CalendarFilter(tags: {'home', 'work'});
    expect(any.matchesEvent(event), isTrue);
    expect(any.matchesTask(task), isTrue);
    expect(
      const CalendarFilter(tags: {'missing'}).matchesEvent(event),
      isFalse,
    );
    // The app's own markers are not tags.
    expect(
      const CalendarFilter(tags: {'status-confirmed'}).matchesEvent(event),
      isFalse,
    );
    expect(const CalendarFilter().matchesEvent(event), isTrue);
    expect(const CalendarFilter().matchesTask(task), isTrue);
  });

  test('copyWith keeps what it is not given', () {
    const f = CalendarFilter(
      query: 'a',
      kinds: {CalendarKind.tasks},
      projects: {'alpha'},
    );
    final g = f.copyWith(projects: const {});
    expect(g.query, 'a');
    expect(g.kinds, {CalendarKind.tasks});
    expect(g.projects, isEmpty);
    expect(g.active, 1);
  });
}
