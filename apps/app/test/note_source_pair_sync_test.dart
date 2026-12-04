import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../../../test/support/fake_caldav.dart';

String noteIcs(String uid) => serializeNote(Note(uid: uid, summary: 'Note'));
String taskIcs(String uid) => serializeTask(Task(uid: uid, summary: 'Task'));
String eventIcs(String uid) => serializeEvent(
  Event(uid: uid, summary: 'Event', dtstart: ICalDate('20261201T100000Z', '')),
);

void main() {
  late FakeCalDav journal, calendar;
  final reports = <String>[];
  final bodies = <String>[];

  http.Client net() => MockClient((r) async {
    final fake = r.url.path.startsWith('/dav/journal/') ? journal : calendar;
    if (r.method == 'REPORT' && r.body.contains('sync-collection')) {
      reports.add(r.url.path);
      bodies.add(r.body);
    }
    final response = await fake.respond(r);
    if (r.method != 'REPORT') return response;
    // The fake uses one collection path for every href; give each half its
    // own, so a deletion in one can never name an item in the other.
    return http.Response(
      response.body.replaceAll('/dav/c/', r.url.path),
      response.statusCode,
    );
  });

  late MemoryStorage flags;

  Future<SpaceNoteSource> paired() async {
    final src = SpaceNoteSource(
      Space(SpaceConfig(id: 's', name: 'S'), MemoryNoteStore()),
      source: const Source(
        account: 'tm',
        collection: 'journal/',
        calendar: 'calendar/',
      ),
      account: const Account('tm', 'pw'),
      flags: flags,
      davBase: Uri.parse('https://fake.test/dav/'),
      httpClient: net(),
      taskStore: MemoryTaskStore(),
      eventStore: MemoryEventStore(),
    );
    await src.connect('journal/', 'tm', 'pw', viaAccount: true);
    return src;
  }

  Future<void> tokens(SpaceNoteSource src, String notes, String items) async {
    await src.space.store.setSyncToken(notes);
    await src.taskStore.setSyncToken(items);
    await src.eventStore.setSyncToken(items);
  }

  setUp(() {
    journal = FakeCalDav();
    calendar = FakeCalDav();
    flags = MemoryStorage();
    reports.clear();
    bodies.clear();
  });

  test('two clients fetch and delete only their own components', () async {
    journal.external('n.ics', noteIcs('n'));
    calendar
      ..external('t.ics', taskIcs('t'))
      ..external('e.ics', eventIcs('e'));
    final src = await paired();
    await tokens(src, 'v0', 'v0');

    final first = await src.syncAll(notes: true, tasks: true, events: true);
    expect(reports, ['/dav/journal/', '/dav/calendar/']);
    expect(first.notes!.report!.pulled, 1);
    expect(first.tasks!.report!.pulled, 1);
    expect(first.events!.report!.pulled, 1);

    journal.externalDelete('n.ics');
    calendar.externalDelete('t.ics');
    reports.clear();
    await src.syncAll(notes: true, tasks: true, events: true);

    expect(reports, ['/dav/journal/', '/dav/calendar/']);
    expect(await src.space.notes(), isEmpty);
    expect(await src.loadTasks(), isEmpty);
    expect((await src.loadEvents()).map((e) => e.uid), ['e']);
  });

  test('a stale journal token does not reach the calendar fetch', () async {
    journal.rejectTokens = true;
    final src = await paired();
    await tokens(src, 'bad', 'v0');

    await src.syncAll(notes: true, tasks: true, events: true);

    expect(reports, ['/dav/journal/', '/dav/journal/', '/dav/calendar/']);
    expect(bodies.last, isNot(contains('bad')));
    expect(bodies.last, contains('<d:sync-token>v0</d:sync-token>'));
  });

  test('a legacy Space keeps the one-fetch shared-token path', () async {
    calendar = journal;
    final src = SpaceNoteSource(
      Space(SpaceConfig(id: 's', name: 'S'), MemoryNoteStore()),
      source: const Source(account: 'tm', collection: 'journal/'),
      account: const Account('tm', 'pw'),
      davBase: Uri.parse('https://fake.test/dav/'),
      httpClient: net(),
      taskStore: MemoryTaskStore(),
      eventStore: MemoryEventStore(),
    );
    await src.connect('journal/', 'tm', 'pw');
    await tokens(src, 'v0', 'v0');

    await src.syncAll(notes: true, tasks: true, events: true);

    expect(reports, ['/dav/journal/']);
  });

  Future<SpaceNoteSource> syncedThenWiped() async {
    journal.external('n.ics', noteIcs('n'));
    calendar
      ..external('t.ics', taskIcs('t'))
      ..external('e.ics', eventIcs('e'));
    final src = await paired();
    await src.syncAll(notes: true, tasks: true, events: true);
    expect(await src.space.notes(), hasLength(1));
    // The server lost both collections and they were made again empty; the
    // saved tokens mean nothing to the new ones.
    journal = FakeCalDav()..rejectTokens = true;
    calendar = FakeCalDav()..rejectTokens = true;
    return src;
  }

  test(
    'an empty remote on a full listing is a recreated pair, not deletions',
    () async {
      // Device B: it never saw the flag, only an empty collection.
      final src = await syncedThenWiped();

      await src.syncAll(notes: true, tasks: true, events: true);

      expect((await src.space.notes()).map((n) => n.uid), ['n']);
      expect((await src.loadTasks()).map((t) => t.uid), ['t']);
      expect((await src.loadEvents()).map((e) => e.uid), ['e']);
      expect(journal.ics.keys, hasLength(1));
      expect(calendar.ics.keys, hasLength(2));
    },
  );

  test('a partly empty remote still means real deletions', () async {
    final src = await syncedThenWiped();
    journal.external('other.ics', noteIcs('other'));

    await src.syncAll(notes: true, tasks: true, events: true);

    expect((await src.space.notes()).map((n) => n.uid), ['other']);
  });

  test(
    'a pending local deletion is not re-uploaded into an empty remote',
    () async {
      final src = await syncedThenWiped();
      await src.deleteTask('t');

      await src.syncAll(notes: true, tasks: true, events: true);

      expect(await src.loadTasks(), isEmpty);
      expect(calendar.ics.keys.where((k) => k.contains('t.ics')), isEmpty);
    },
  );

  test('a recreated pair keeps and re-uploads the clean local items', () async {
    final src = await syncedThenWiped();
    flags.write(SpaceNoteSource.resyncKey, '1');

    await src.syncAll(notes: true, tasks: true, events: true);

    expect((await src.space.notes()).map((n) => n.uid), ['n']);
    expect((await src.loadTasks()).map((t) => t.uid), ['t']);
    expect((await src.loadEvents()).map((e) => e.uid), ['e']);
    expect(journal.ics.keys, hasLength(1));
    expect(calendar.ics.keys, hasLength(2));
    expect(flags.read(SpaceNoteSource.resyncKey), '');
  });

  test(
    'a pairing change resends clean tasks and still pulls the new calendar',
    () async {
      calendar.external('x.ics', taskIcs('x'));
      final tasks = MemoryTaskStore();
      Task synced(String uid) => Task(uid: uid, summary: 'Task')
        ..href = 'old/$uid.ics'
        ..etag = '"old"';
      await tasks.put('t', StoredTask(local: synced('t'), base: synced('t')));
      await tasks.put(
        'd',
        StoredTask(local: synced('d'), base: synced('d'), deleted: true),
      );
      flags.write(
        SpaceNoteSource.loginKey,
        '{"path":"journal/","user":"tm","account":true,"calendar":"old/"}',
      );
      final src = SpaceNoteSource(
        Space(SpaceConfig(id: 's', name: 'S'), MemoryNoteStore()),
        source: const Source(account: 'tm', collection: 'journal/'),
        account: const Account('tm', 'pw'),
        calendarPath: 'calendar/',
        catalogCalendar: true,
        flags: flags,
        davBase: Uri.parse('https://fake.test/dav/'),
        httpClient: net(),
        taskStore: tasks,
        eventStore: MemoryEventStore(),
      );

      await src.syncAll(notes: false, tasks: true, events: false);

      expect((await src.loadTasks()).map((t) => t.uid).toSet(), {'t', 'x'});
      expect(calendar.ics.keys.toSet(), {'t.ics', 'x.ics'});
    },
  );
}
