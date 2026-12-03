import 'package:davdart/davdart.dart';
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'support/fake_caldav.dart';

String noteIcs(String uid, String summary) =>
    serializeNote(Note(uid: uid, summary: summary));
String taskIcs(String uid, String summary) =>
    serializeTask(Task(uid: uid, summary: summary));
String eventIcs(String uid, String summary) => serializeEvent(
      Event(
        uid: uid,
        summary: summary,
        dtstart: ICalDate('20261201T100000Z', ''),
      ),
    );

/// One VJOURNAL and one VEVENT parse; the VTODO has no UID, so only the task
/// side reports an unreadable href.
const mixedIcs = '''
BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//t//EN
BEGIN:VJOURNAL
UID:mixed-note
DTSTAMP:20261119T000000Z
SUMMARY:Mixed note
END:VJOURNAL
BEGIN:VTODO
SUMMARY:no uid
END:VTODO
BEGIN:VEVENT
UID:mixed-event
DTSTAMP:20261119T000000Z
DTSTART:20261201T100000Z
SUMMARY:Mixed event
END:VEVENT
END:VCALENDAR
''';

/// The note is malformed but the task and event in the same resource parse.
const badNoteIcs = '''
BEGIN:VCALENDAR
VERSION:2.0
PRODID:-//t//EN
BEGIN:VJOURNAL
SUMMARY:no uid
END:VJOURNAL
BEGIN:VTODO
UID:mixed-task
DTSTAMP:20261119T000000Z
SUMMARY:Mixed task
END:VTODO
BEGIN:VEVENT
UID:mixed-event
DTSTAMP:20261119T000000Z
DTSTART:20261201T100000Z
SUMMARY:Mixed event
END:VEVENT
END:VCALENDAR
''';

void main() {
  late FakeCalDav server;
  final syncBodies = <String>[];
  final resourceErrors = <String>[];

  CalDavClient client() => CalDavClient(
        collection: FakeCalDav.collection,
        username: 'u',
        password: 'p',
        client: MockClient((r) async {
          if (r.method == 'REPORT' && r.body.contains('sync-collection')) {
            syncBodies.add(r.body);
          }
          return server.respond(r);
        }),
        onResourceError: (href, error) => resourceErrors.add(href ?? ''),
      );

  setUp(() {
    server = FakeCalDav();
    syncBodies.clear();
    resourceErrors.clear();
  });

  test('one sync request feeds notes, tasks and events', () async {
    server.external('n.ics', noteIcs('n', 'Note'));
    server.external('t.ics', taskIcs('t', 'Task'));
    server.external('e.ics', eventIcs('e', 'Event'));

    final result = await client().syncAll(syncToken: 'v0');

    expect(syncBodies, hasLength(1));
    expect(result.notes.changed.single.uid, 'n');
    expect(result.tasks.changed.single.uid, 't');
    expect(result.events.changed.single.uid, 'e');
    expect(result.syncToken, 'v3');
  });

  test('one response carries deletions for every component', () async {
    server.external('n.ics', noteIcs('n', 'Note'));
    server.external('t.ics', taskIcs('t', 'Task'));
    server.external('e.ics', eventIcs('e', 'Event'));
    final dav = client();
    await dav.syncAll(syncToken: 'v0');

    server.externalDelete('n.ics');
    server.externalDelete('t.ics');
    server.externalDelete('e.ics');
    final result = await dav.syncAll(syncToken: 'v3');

    expect(syncBodies, hasLength(2));
    // Each engine still sees every deleted href and matches its own bases.
    for (final result in [
      result.notes.deletedHrefs,
      result.tasks.deletedHrefs,
      result.events.deletedHrefs,
    ]) {
      expect(result, hasLength(3));
      expect(result, contains('/dav/c/n.ics'));
      expect(result, contains('/dav/c/t.ics'));
      expect(result, contains('/dav/c/e.ics'));
    }
  });

  test('an unparsable component is reported only by its own parser', () async {
    server.external('mixed.ics', mixedIcs);

    final result = await client().syncAll(syncToken: 'v0');

    expect(syncBodies, hasLength(1));
    expect(result.notes.changed.single.uid, 'mixed-note');
    expect(result.events.changed.single.uid, 'mixed-event');
    expect(result.tasks.changed, isEmpty);
    expect(result.tasks.unparsableHrefs, ['/dav/c/mixed.ics']);
    expect(resourceErrors, ['/dav/c/mixed.ics']);
  });

  test('a rejected shared token throws before a second request', () async {
    server.rejectTokens = true;
    await expectLater(
      client().syncAll(syncToken: 'v1'),
      throwsA(isA<SyncTokenInvalid>()),
    );
    expect(syncBodies, hasLength(1));
  });

  test('a disabled component is neither parsed nor reported', () async {
    server.external('bad-note.ics', badNoteIcs);

    final result = await client().syncAll(
      syncToken: 'v0',
      notes: false,
      tasks: true,
      events: true,
    );

    expect(syncBodies, hasLength(1));
    expect(resourceErrors, isEmpty);
    expect(result.notes.changed, isEmpty);
    expect(result.tasks.changed.single.uid, 'mixed-task');
    expect(result.events.changed.single.uid, 'mixed-event');
  });

  test('a single-component request only fetches that component', () async {
    server.external('t.ics', taskIcs('t', 'Task'));
    server.emptyData.add('t.ics');

    final result = await client().syncAll(
      syncToken: 'v0',
      notes: false,
      tasks: true,
      events: false,
    );

    expect(syncBodies, hasLength(1));
    expect(server.log.where((l) => l.startsWith('GET')), ['GET t.ics']);
    expect(result.tasks.changed.single.uid, 't');
    expect(resourceErrors, isEmpty);
  });

  test('empty calendar-data falls back to GET for requested components',
      () async {
    server.external('t.ics', taskIcs('t', 'Task'));
    server.emptyData.add('t.ics');

    await client().syncAll(syncToken: 'v0');

    expect(
      server.log.where((l) => l.startsWith('GET')),
      ['GET t.ics', 'GET t.ics', 'GET t.ics'],
    );
  });

  test('legacy single-component clients still send one request each', () async {
    server.external('n.ics', noteIcs('n', 'Note'));
    server.external('t.ics', taskIcs('t', 'Task'));
    server.external('e.ics', eventIcs('e', 'Event'));
    final dav = client();

    await dav.sync(syncToken: 'v0');
    await dav.syncTasks(syncToken: 'v0');
    await dav.syncEvents(syncToken: 'v0');

    expect(syncBodies, hasLength(3));
  });

  test('three engines apply one fetched response into their own stores',
      () async {
    server.external('n.ics', noteIcs('n', 'Note'));
    server.external('t.ics', taskIcs('t', 'Task'));
    server.external('e.ics', eventIcs('e', 'Event'));
    final dav = client();
    final result = await dav.syncAll(syncToken: 'v0');
    final notes = MemoryNoteStore();
    final tasks = MemoryTaskStore();
    final events = MemoryEventStore();

    final nr = await SyncEngine(dav, notes).applyFetchedAndPush(
      result.notes,
      tokenUsed: 'v0',
    );
    final tr = await TaskSyncEngine(dav, tasks).applyFetchedAndPush(
      result.tasks,
      tokenUsed: 'v0',
    );
    final er = await EventSyncEngine(dav, events).applyFetchedAndPush(
      result.events,
      tokenUsed: 'v0',
    );

    expect([nr.pulled, tr.pulled, er.pulled], [1, 1, 1]);
    expect(await notes.getSyncToken(), 'v3');
    expect(await tasks.getSyncToken(), 'v3');
    expect(await events.getSyncToken(), 'v3');
    expect((await notes.all()).single.local.uid, 'n');
    expect((await tasks.all()).single.local.uid, 't');
    expect((await events.all()).single.local.uid, 'e');
    // The one REPORT is not followed by per-component REPORTs.
    expect(syncBodies, hasLength(1));
  });
}
