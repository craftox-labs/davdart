import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/item_store.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/persistent_event_store.dart';
import 'package:davdart_app/data/persistent_store.dart';
import 'package:davdart_app/data/persistent_task_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// An [ItemStore] that refuses every write, to exercise the fallback path.
class _RefusingItems implements ItemStore {
  final Map<String, String> data = {};
  @override
  Future<String?> read(String key) async => data[key];
  @override
  Future<void> write(String key, String value) async {
    throw StorageWriteException(key);
  }

  @override
  Future<void> remove(String key) async => data.remove(key);
  @override
  Future<Iterable<String>> keys() async => data.keys;
}

String _legacyJson(MemoryNoteStore memory) => jsonEncode(memory.toJson());

void main() {
  test(
    'legacy note JSON imports per item, verifies, then removes legacy',
    () async {
      final memory = MemoryNoteStore();
      await memory.put(
        'n1',
        StoredNote(
          local: Note(uid: 'n1', summary: 'A', description: 'body'),
          dirty: true,
        ),
      );
      await memory.addRevision(
        Revision(
          uid: 'n1',
          at: DateTime.utc(2026, 1, 1),
          reason: 'r',
          summary: 'old',
          body: 'old body',
        ),
      );
      await memory.setSyncToken('tok');
      final storage = MemoryStorage()
        ..data['davdart.space.v1'] = _legacyJson(memory);

      final store = PersistentNoteStore(storage);
      expect((await store.all()).map((s) => s.local.summary), ['A']);
      // Legacy entry is gone only after the write-back read succeeded.
      expect(storage.read('davdart.space.v1'), isNull);
      expect(
        storage.keys.any((k) => k.startsWith('davdart.space.v1/item/')),
        isTrue,
      );
      expect(storage.read('davdart.space.v1/meta'), isNotNull);

      // A fresh store now reads the per-item records.
      final again = PersistentNoteStore(storage);
      expect((await again.all()).map((s) => s.local.summary), ['A']);
      expect((await again.get('n1'))!.local.description, 'body');
      expect(await again.getSyncToken(), 'tok');
      expect((await again.revisions('n1')).single.reason, 'r');
    },
  );

  test('a failed import keeps the legacy entry and falls back to it', () async {
    final memory = MemoryNoteStore();
    await memory.put(
      'n1',
      StoredNote(
        local: Note(uid: 'n1', summary: 'A', description: ''),
      ),
    );
    final storage = MemoryStorage()
      ..data['davdart.space.v1'] = _legacyJson(memory);

    final store = PersistentNoteStore(storage, items: _RefusingItems());
    expect((await store.all()).map((s) => s.local.summary), ['A']);
    // Never removed: the data still lives in the legacy entry.
    expect(storage.read('davdart.space.v1'), isNotNull);

    // An edit still lands in the legacy entry (whole-blob fallback).
    await store.put(
      'n2',
      StoredNote(
        local: Note(uid: 'n2', summary: 'B', description: ''),
      ),
    );
    final notes =
        (jsonDecode(storage.read('davdart.space.v1')!)
                as Map<String, dynamic>)['notes']
            as Map<String, dynamic>;
    expect(notes.keys.toSet(), {'n1', 'n2'});
    expect(storage.keys.where((k) => k.contains('/item/')), isEmpty);
  });

  test('task and event legacy entries import the same way', () async {
    final notes = MemoryStorage()
      ..data['davdart.tasks.v1'] = jsonEncode({
        'syncToken': 't',
        'tasks': {
          't1': {
            'local': {
              'ics': _ics('VTODO', 't1', 'Task A'),
              'href': null,
              'etag': null,
            },
            'base': null,
            'dirty': true,
            'deleted': false,
          },
        },
        'revisions': <Object>[],
      })
      ..data['davdart.events.v1'] = jsonEncode({
        'syncToken': 'e',
        'events': {
          'e1': {
            'local': {
              'ics': _ics('VEVENT', 'e1', 'Event A'),
              'href': null,
              'etag': null,
            },
            'base': null,
            'dirty': true,
            'deleted': false,
          },
        },
        'revisions': <Object>[],
      });

    final tasks = PersistentTaskStore(notes, key: 'davdart.tasks.v1');
    expect((await tasks.all()).map((s) => s.local.summary), ['Task A']);
    expect(notes.read('davdart.tasks.v1'), isNull);
    final tasksAgain = PersistentTaskStore(notes, key: 'davdart.tasks.v1');
    expect((await tasksAgain.all()).map((s) => s.local.summary), ['Task A']);
    expect(await tasksAgain.getSyncToken(), 't');

    final events = PersistentEventStore(notes, key: 'davdart.events.v1');
    expect((await events.all()).map((s) => s.local.summary), ['Event A']);
    expect(notes.read('davdart.events.v1'), isNull);
    final eventsAgain = PersistentEventStore(notes, key: 'davdart.events.v1');
    expect((await eventsAgain.all()).map((s) => s.local.summary), ['Event A']);
    expect(await eventsAgain.getSyncToken(), 'e');
  });
}

String _ics(String kind, String uid, String summary) =>
    'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//t//EN\r\n'
    'BEGIN:$kind\r\nUID:$uid\r\nDTSTAMP:20261119T000000Z\r\n'
    'SUMMARY:$summary\r\nEND:$kind\r\nEND:VCALENDAR\r\n';
