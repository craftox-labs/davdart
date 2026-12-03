import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

import '../../../test/support/fake_caldav.dart';

String noteIcs(String uid, String summary) =>
    serializeNote(Note(uid: uid, summary: summary));
String taskIcs(String uid, String summary) =>
    serializeTask(Task(uid: uid, summary: summary));
String eventIcs(String uid, String summary) => serializeEvent(
  Event(uid: uid, summary: summary, dtstart: ICalDate('20261201T100000Z', '')),
);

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

class FailingTaskStore extends MemoryTaskStore {
  @override
  Future<void> put(String uid, StoredTask value) async =>
      throw StateError('boom');
}

void main() {
  late FakeCalDav server;
  final syncBodies = <String>[];

  Future<SpaceNoteSource> source({TaskStore? taskStore}) async {
    final src = SpaceNoteSource(
      Space(SpaceConfig(id: 's', name: 'S'), MemoryNoteStore()),
      source: const Source(
        account: 'tm',
        collection: 'c/',
        components: ComponentSet.all,
      ),
      davBase: Uri.parse('https://fake.test/dav/'),
      httpClient: MockClient((r) async {
        if (r.method == 'REPORT' && r.body.contains('sync-collection')) {
          syncBodies.add(r.body);
        }
        return server.respond(r);
      }),
      taskStore: taskStore ?? MemoryTaskStore(),
      eventStore: MemoryEventStore(),
    );
    await src.connect('c/', 'tm', 'pw');
    return src;
  }

  Future<void> tokens(
    SpaceNoteSource src, {
    required String notes,
    String? tasks,
    String? events,
  }) async {
    await src.space.store.setSyncToken(notes);
    await src.taskStore.setSyncToken(tasks ?? notes);
    await src.eventStore.setSyncToken(events ?? notes);
  }

  Future<SpaceSyncOutcome> pullAll(SpaceNoteSource src) =>
      src.syncAll(notes: true, tasks: true, events: true);

  setUp(() {
    server = FakeCalDav();
    syncBodies.clear();
  });

  test(
    'one REPORT per pass with equal tokens, three when they diverge',
    () async {
      server.external('n.ics', noteIcs('n', 'Note'));
      server.external('t.ics', taskIcs('t', 'Task'));
      server.external('e.ics', eventIcs('e', 'Event'));
      final src = await source();
      await tokens(src, notes: 'v0');

      final one = await pullAll(src);

      expect(syncBodies, hasLength(1));
      expect(one.notes!.report!.pulled, 1);
      expect(one.tasks!.report!.pulled, 1);
      expect(one.events!.report!.pulled, 1);

      syncBodies.clear();
      await tokens(src, notes: 'v3', tasks: 'v3', events: 'v2');
      final three = await pullAll(src);

      expect(syncBodies, hasLength(3));
      expect(three.notes!.report, isNotNull);
      expect(three.tasks!.report, isNotNull);
      expect(three.events!.report, isNotNull);
    },
  );

  test('a rejected shared token is retried once without a token', () async {
    server.external('n.ics', noteIcs('n', 'Note'));
    server.external('t.ics', taskIcs('t', 'Task'));
    server.external('e.ics', eventIcs('e', 'Event'));
    final src = await source();
    await tokens(src, notes: 'bad');

    final result = await pullAll(src);

    expect(syncBodies, hasLength(2));
    expect(syncBodies.last, isNot(contains('<d:sync-token>bad')));
    expect(result.notes!.report!.pulled, 1);
    expect(result.tasks!.report!.pulled, 1);
    expect(result.events!.report!.pulled, 1);
  });

  test('one response removes every component by sync-token deletion', () async {
    server.external('n.ics', noteIcs('n', 'Note'));
    server.external('t.ics', taskIcs('t', 'Task'));
    server.external('e.ics', eventIcs('e', 'Event'));
    final src = await source();
    await tokens(src, notes: 'v0');
    await pullAll(src);
    expect((await src.space.notes()).map((n) => n.uid), ['n']);
    expect((await src.loadTasks()).map((t) => t.uid), ['t']);
    expect((await src.loadEvents()).map((e) => e.uid), ['e']);

    server.externalDelete('n.ics');
    server.externalDelete('t.ics');
    server.externalDelete('e.ics');
    await pullAll(src);

    expect(syncBodies, hasLength(2));
    expect(await src.space.notes(), isEmpty);
    expect(await src.loadTasks(), isEmpty);
    expect(await src.loadEvents(), isEmpty);
  });

  test('a retried full listing removes every component', () async {
    server.external('n.ics', noteIcs('n', 'Note'));
    server.external('t.ics', taskIcs('t', 'Task'));
    server.external('e.ics', eventIcs('e', 'Event'));
    final src = await source();
    await tokens(src, notes: 'v0');
    await pullAll(src);

    server.externalDelete('n.ics');
    server.externalDelete('t.ics');
    server.externalDelete('e.ics');
    await tokens(src, notes: 'v3');
    syncBodies.clear();
    await tokens(src, notes: 'bad');
    await pullAll(src);

    expect(syncBodies, hasLength(2));
    expect(await src.space.notes(), isEmpty);
    expect(await src.loadTasks(), isEmpty);
    expect(await src.loadEvents(), isEmpty);
  });

  test(
    'an unreadable href is kept out of deletions for its own type',
    () async {
      server.external('mixed.ics', mixedIcs);
      final src = await source();
      await tokens(src, notes: 'v0');

      final result = await pullAll(src);

      expect(result.notes!.report!.pulled, 1);
      expect(result.events!.report!.pulled, 1);
      expect(
        result.tasks!.report!.errors,
        contains('/dav/c/mixed.ics: cannot be read, left as is'),
      );
      expect(await src.loadTasks(), isEmpty);
      expect((await src.space.notes()).map((n) => n.uid), ['mixed-note']);
      expect((await src.loadEvents()).map((e) => e.uid), ['mixed-event']);
    },
  );

  test(
    'a failed task apply leaves notes and events applied and reports it',
    () async {
      final src = await source(taskStore: FailingTaskStore());
      await tokens(src, notes: 'v0');
      final state = AppState(src);
      await state.load();
      for (var i = 0; i < 20 && state.syncing; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      server.external('n.ics', noteIcs('n', 'Note'));
      server.external('t.ics', taskIcs('t', 'Task'));
      server.external('e.ics', eventIcs('e', 'Event'));
      syncBodies.clear();

      await state.sync();

      expect(syncBodies, hasLength(1));
      expect(state.notes.map((n) => n.uid), contains('n'));
      expect(state.events.map((e) => e.uid), contains('e'));
      expect(state.taskError, contains('Tasks: sync failed: Bad state: boom'));
      expect(state.eventError, isNull);
      expect(state.syncMessage, startsWith('Synced'));
      expect(state.syncMessage, contains('Tasks: sync failed'));
    },
  );
}
