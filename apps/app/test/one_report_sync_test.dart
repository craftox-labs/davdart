import 'dart:async';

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

class FailingTaskStore extends MemoryTaskStore {
  bool fail = true;
  bool failToken = false;
  @override
  Future<void> put(String uid, StoredTask value) async {
    if (fail) throw StateError('boom');
    await super.put(uid, value);
  }

  @override
  Future<String?> getSyncToken() async {
    if (failToken) throw StateError('token');
    return super.getSyncToken();
  }
}

class FailingNoteStore extends MemoryNoteStore {
  @override
  Future<void> put(String uid, StoredNote value) async =>
      throw StateError('boom');
}

class FailingEventStore extends MemoryEventStore {
  @override
  Future<void> put(String uid, StoredEvent value) async =>
      throw StateError('boom');
}

void main() {
  late FakeCalDav server;
  final syncBodies = <String>[];

  Future<SpaceNoteSource> source({
    NoteStore? noteStore,
    TaskStore? taskStore,
    EventStore? eventStore,
    Completer<void>? reportGate,
  }) async {
    final src = SpaceNoteSource(
      Space(SpaceConfig(id: 's', name: 'S'), noteStore ?? MemoryNoteStore()),
      source: const Source(
        account: 'tm',
        collection: 'c/',
        components: ComponentSet.all,
      ),
      davBase: Uri.parse('https://fake.test/dav/'),
      httpClient: MockClient((r) async {
        if (r.method == 'REPORT' && r.body.contains('sync-collection')) {
          syncBodies.add(r.body);
          await reportGate?.future;
        }
        return server.respond(r);
      }),
      taskStore: taskStore ?? MemoryTaskStore(),
      eventStore: eventStore ?? MemoryEventStore(),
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

  String bodyIcs(String uid, String summary, String body) =>
      serializeNote(Note(uid: uid, summary: summary, description: body));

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
    // Not an empty collection: that reads as recreated and keeps local items.
    server.external('keep.ics', noteIcs('keep', 'Keep'));
    await tokens(src, notes: 'v3');
    syncBodies.clear();
    await tokens(src, notes: 'bad');
    await pullAll(src);

    expect(syncBodies, hasLength(2));
    expect((await src.space.notes()).map((n) => n.uid), ['keep']);
    expect(await src.loadTasks(), isEmpty);
    expect(await src.loadEvents(), isEmpty);
  });

  test(
    'a retried full listing of an empty collection keeps and re-uploads',
    () async {
      server.external('n.ics', noteIcs('n', 'Note'));
      server.external('t.ics', taskIcs('t', 'Task'));
      server.external('e.ics', eventIcs('e', 'Event'));
      final src = await source();
      await tokens(src, notes: 'v0');
      await pullAll(src);

      // Everything is gone (recreated, or deleted elsewhere with the token
      // expired): the whole collection is empty, so local items come back.
      server.externalDelete('n.ics');
      server.externalDelete('t.ics');
      server.externalDelete('e.ics');
      await tokens(src, notes: 'bad');
      await pullAll(src);

      expect((await src.space.notes()).map((n) => n.uid), ['n']);
      expect((await src.loadTasks()).map((t) => t.uid), ['t']);
      expect((await src.loadEvents()).map((e) => e.uid), ['e']);
      expect(server.ics.keys.toSet(), {'n.ics', 't.ics', 'e.ics'});
    },
  );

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

  test(
    'a second token rejection returns failures and leaves syncing clear',
    () async {
      server.rejectEverySyncToken = true;
      final src = await source();
      await tokens(src, notes: 'v0');
      final state = AppState(src);

      await state.sync();

      expect(syncBodies, hasLength(2));
      expect(state.syncing, isFalse);
      expect(state.syncMessage, contains('Sync failed: CalDavException(403)'));
      expect(
        state.taskError,
        contains('Tasks: sync failed: CalDavException(403)'),
      );
      expect(
        state.eventError,
        contains('Events: sync failed: CalDavException(403)'),
      );

      server.rejectEverySyncToken = false;
      syncBodies.clear();
      server.external('n.ics', noteIcs('n', 'Note'));
      await state.sync();
      expect(syncBodies, hasLength(1));
      expect(state.notes.map((n) => n.uid), contains('n'));
    },
  );

  test(
    'a transport failure in the retry returns per-component failures',
    () async {
      server.rejectTokens = true;
      server.failSyncWithoutToken = true;
      final src = await source();
      await tokens(src, notes: 'v0');
      final state = AppState(src);

      await state.sync();

      expect(syncBodies, hasLength(2));
      expect(state.syncing, isFalse);
      expect(state.syncMessage, contains('Sync failed: SocketException'));
      expect(state.taskError, contains('Tasks: sync failed: SocketException'));
      expect(
        state.eventError,
        contains('Events: sync failed: SocketException'),
      );

      server.rejectTokens = false;
      server.failSyncWithoutToken = false;
      syncBodies.clear();
      server.external('e.ics', eventIcs('e', 'Event'));
      await state.sync();
      expect(syncBodies, hasLength(1));
      expect(state.events.map((e) => e.uid), contains('e'));
    },
  );

  test('a token read failure falls back without wedging sync', () async {
    final taskStore = FailingTaskStore()..fail = false;
    final src = await source(taskStore: taskStore);
    await tokens(src, notes: 'v0');
    taskStore.failToken = true;
    final state = AppState(src);
    server.external('t.ics', taskIcs('t', 'Task'));

    await state.sync();

    expect(state.taskError, contains('Tasks: sync failed: Bad state: token'));
    expect(state.syncing, isFalse);
    await expectLater(taskStore.getSyncToken(), throwsA(isA<StateError>()));

    taskStore.failToken = false;
    expect(await taskStore.getSyncToken(), 'v0');
    syncBodies.clear();
    await state.sync();
    expect(syncBodies, hasLength(3));
    expect((await src.loadTasks()).single.uid, 't');
  });

  test('a failed note apply leaves tasks and events applied', () async {
    final noteStore = FailingNoteStore();
    final src = await source(noteStore: noteStore);
    await tokens(src, notes: 'v0');
    server.external('n.ics', noteIcs('n', 'Note'));
    server.external('t.ics', taskIcs('t', 'Task'));
    server.external('e.ics', eventIcs('e', 'Event'));

    final result = await pullAll(src);

    expect(result.notes!.error, isA<StateError>());
    expect(result.tasks!.report!.pulled, 1);
    expect(result.events!.report!.pulled, 1);
    expect(await noteStore.getSyncToken(), 'v0');
    expect(await src.taskStore.getSyncToken(), 'v3');
    expect(await src.eventStore.getSyncToken(), 'v3');
  });

  test('a failed event apply leaves notes and tasks applied', () async {
    final eventStore = FailingEventStore();
    final src = await source(eventStore: eventStore);
    await tokens(src, notes: 'v0');
    server.external('n.ics', noteIcs('n', 'Note'));
    server.external('t.ics', taskIcs('t', 'Task'));
    server.external('e.ics', eventIcs('e', 'Event'));

    final result = await pullAll(src);

    expect(result.events!.error, isA<StateError>());
    expect(result.notes!.report!.pulled, 1);
    expect(result.tasks!.report!.pulled, 1);
    expect(await eventStore.getSyncToken(), 'v0');
    expect(await src.space.store.getSyncToken(), 'v3');
    expect(await src.taskStore.getSyncToken(), 'v3');
  });

  test(
    'a failed task token stands still and the next pass refetches it',
    () async {
      final taskStore = FailingTaskStore();
      final src = await source(taskStore: taskStore);
      await tokens(src, notes: 'v0');
      server.external('n.ics', noteIcs('n', 'Note'));
      server.external('t.ics', taskIcs('t', 'Task'));
      server.external('e.ics', eventIcs('e', 'Event'));

      final first = await pullAll(src);

      expect(first.tasks!.error, isA<StateError>());
      expect(await taskStore.getSyncToken(), 'v0');
      expect(await src.space.store.getSyncToken(), 'v3');
      expect(await src.eventStore.getSyncToken(), 'v3');
      expect(syncBodies, hasLength(1));

      taskStore.fail = false;
      syncBodies.clear();
      final second = await pullAll(src);

      expect(syncBodies, hasLength(3));
      expect(second.tasks!.report!.pulled, 1);
      expect(await taskStore.getSyncToken(), 'v3');
    },
  );

  test('a sync-token deletion removes only the deleted type', () async {
    final src = await source();
    await tokens(src, notes: 'v0');
    server.external('n.ics', noteIcs('n', 'Note'));
    server.external('t.ics', taskIcs('t', 'Task'));
    server.external('e.ics', eventIcs('e', 'Event'));
    await pullAll(src);
    syncBodies.clear();

    server.externalDelete('t.ics');
    await pullAll(src);

    expect(syncBodies, hasLength(1));
    expect(await src.loadTasks(), isEmpty);
    expect((await src.space.notes()).single.uid, 'n');
    expect((await src.loadEvents()).single.uid, 'e');
  });

  test('a full listing removes only the deleted type', () async {
    final src = await source();
    await tokens(src, notes: 'v0');
    server.external('n.ics', noteIcs('n', 'Note'));
    server.external('t.ics', taskIcs('t', 'Task'));
    server.external('e.ics', eventIcs('e', 'Event'));
    await pullAll(src);

    server.externalDelete('t.ics');
    await tokens(src, notes: 'v3');
    server.rejectTokens = true;
    syncBodies.clear();
    await pullAll(src);

    expect(syncBodies, hasLength(2));
    expect(await src.loadTasks(), isEmpty);
    expect((await src.space.notes()).single.uid, 'n');
    expect((await src.loadEvents()).single.uid, 'e');
  });

  test("full listing deletes a local note at another type's href", () async {
    final src = await source();
    await tokens(src, notes: 'v0');
    server.external('t.ics', taskIcs('t', 'Task'));
    await pullAll(src);
    final ghost = Note(uid: 'ghost', summary: 'Ghost')..href = '/dav/c/t.ics';
    await src.space.store.put(
      'ghost',
      StoredNote(local: ghost, base: ghost.copyWith()),
    );
    server.rejectTokens = true;
    syncBodies.clear();

    await pullAll(src);

    expect(syncBodies, hasLength(2));
    expect(await src.space.store.get('ghost'), isNull);
    expect((await src.loadTasks()).single.uid, 't');
  });

  test('disabled notes stay untouched through the combined path', () async {
    final noteStore = FailingNoteStore();
    final src = await source(noteStore: noteStore);
    await tokens(src, notes: 'v0');
    server.external('bad-note.ics', badNoteIcs);

    final result = await src.syncAll(notes: false, tasks: true, events: true);

    expect(syncBodies, hasLength(1));
    expect(result.notes, isNull);
    expect(result.tasks!.report!.pulled, 1);
    expect(result.events!.report!.pulled, 1);
    expect(await noteStore.all(), isEmpty);
    expect(await noteStore.getSyncToken(), 'v0');
  });

  test('a Space switch during the shared fetch drops its results', () async {
    final gate = Completer<void>();
    final a = await source(reportGate: gate);
    await tokens(a, notes: 'v0');
    final state = AppState(a);
    server.external('n.ics', noteIcs('n', 'Note'));

    final run = state.sync();
    for (var i = 0; i < 20 && syncBodies.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final b = SpaceNoteSource(
      Space(SpaceConfig(id: 'b', name: 'B'), MemoryNoteStore()),
    );
    state.session.resetForOpen(b);
    gate.complete();
    await run;

    expect(state.notes, isEmpty);
    expect(state.tasks, isEmpty);
    expect(state.events, isEmpty);
    expect(state.syncing, isFalse);
  });

  test(
    'a pass for a left Space does not clear the new Space syncing',
    () async {
      final gate = Completer<void>();
      final a = await source(reportGate: gate);
      await tokens(a, notes: 'v0');
      final state = AppState(a);
      server.external('n.ics', noteIcs('n', 'Note'));

      final run = state.sync();
      for (var i = 0; i < 20 && syncBodies.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      state.session.resetForOpen(
        SpaceNoteSource(
          Space(SpaceConfig(id: 'b', name: 'B'), MemoryNoteStore()),
        ),
      );
      // The new Space's own pass is in flight when the old one finishes.
      state.syncing = true;
      gate.complete();
      await run;

      expect(state.syncing, isTrue);
    },
  );

  test('a three-way conflict reaches the message through one REPORT', () async {
    server.external('a.ics', bodyIcs('a', 'Base', 'shared'));
    final src = await source();
    final state = AppState(src);
    expect((await pullAll(src)).notes!.report!.pulled, 1);
    final n = (await src.space.notes()).single;
    n.description = 'local text';
    await src.save(n);
    server.external('a.ics', bodyIcs('a', 'Base', 'remote text'));
    syncBodies.clear();

    await state.sync();

    expect(syncBodies, hasLength(1));
    expect(
      state.syncMessage,
      contains('overlapping edit(s) resolved, older text kept in history'),
    );
    expect(await src.space.store.revisions('a'), isNotEmpty);
  });
}
