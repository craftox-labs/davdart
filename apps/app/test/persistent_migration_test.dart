import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/item_store.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/persistent_event_store.dart';
import 'package:davdart_app/data/persistent_store.dart';
import 'package:davdart_app/data/persistent_task_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'item_store_fakes.dart';
import 'item_store_choice.dart';

/// An [ItemStore] that refuses every write, to exercise the fallback path.
class _RefusingItems extends ItemStore {
  final Map<String, String> data = {};
  @override
  bool get isDurable => true;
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
  @override
  Future<void> writeMany(Map<String, String> entries) async {
    for (final e in entries.entries) {
      await write(e.key, e.value);
    }
  }
}

/// An [ItemStore] that records how the import writes its records.
class _BulkItems extends ItemStore {
  final Map<String, String> data = {};
  final List<Map<String, String>> bulks = [];
  final List<String> singleWrites = [];

  @override
  bool get isDurable => true;

  @override
  Future<String?> read(String key) async => data[key];

  @override
  Future<void> write(String key, String value) async {
    singleWrites.add(key);
    data[key] = value;
  }

  @override
  Future<void> writeMany(Map<String, String> entries) async {
    bulks.add(Map.of(entries));
    data.addAll(entries);
  }

  @override
  Future<void> remove(String key) async => data.remove(key);

  @override
  Future<Iterable<String>> keys() async => data.keys;
}

String _legacyJson(MemoryNoteStore memory) => jsonEncode(memory.toJson());

/// An [ItemStore] that hands one record back changed in the bulk read, as a
/// backend that lost part of a record it accepted would, and counts the bulk
/// reads it was asked for.
class _MangledBulkItems extends ItemStore {
  _MangledBulkItems(this.inner, this.mangled);

  final ItemStore inner;
  final String mangled;
  final List<List<String>> bulks = [];

  @override
  bool get isDurable => true;

  @override
  Future<String?> read(String key) => inner.read(key);

  @override
  Future<Map<String, String>> readMany(Iterable<String> keys) async {
    final values = await inner.readMany(keys);
    final wanted = keys.toList();
    bulks.add(wanted);
    final found = Map.of(values);
    if (found.containsKey(mangled)) found[mangled] = '${found[mangled]} ';
    return found;
  }

  @override
  Future<void> write(String key, String value) => inner.write(key, value);

  @override
  Future<void> writeMany(Map<String, String> entries) =>
      inner.writeMany(entries);

  @override
  Future<void> remove(String key) => inner.remove(key);

  @override
  Future<Iterable<String>> keys() => inner.keys();
}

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

  test('the import verifies every record in one bulk read', () async {
    final legacy = MemoryNoteStore();
    await legacy.put('n1', _stored('n1', 'A'));
    await legacy.put('n2', _stored('n2', 'B'));
    final storage = MemoryStorage()
      ..data['davdart.space.v1'] = _legacyJson(legacy);

    // One record reads back changed: the import must notice and keep the blob,
    // even though every other record came back unchanged.
    final items = _MangledBulkItems(
      newItemStore(),
      'davdart.space.v1/item/n2',
    );
    final store = PersistentNoteStore(storage, items: items);
    expect([for (final s in await store.all()) s.local.summary]..sort(), [
      'A',
      'B',
    ]);
    expect(
      storage.read('davdart.space.v1'),
      isNotNull,
      reason: 'an unverified import keeps the only copy of the data',
    );
    expect(
      await items.read('davdart.space.v1/meta'),
      isNull,
      reason: 'a failed import must not leave the marker that hides the blob',
    );
    expect(
      items.bulks,
      hasLength(1),
      reason: 'the write-back check reads every record in one call',
    );
    expect(items.bulks.single, [
      'davdart.space.v1/item/n1',
      'davdart.space.v1/item/n2',
    ]);
  });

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

  test('per-item records win over a legacy blob that is stale', () async {
    final storage = MemoryStorage();
    final items = newItemStore();
    // A migrated install: records and a meta record, no legacy blob.
    final migrated = PersistentNoteStore(storage, items: items);
    await migrated.put('n1', _stored('n1', 'New'));
    await migrated.setSyncToken('newtok');
    expect(storage.read('davdart.space.v1'), isNull);

    // An old tab, still on the blob, writes its older snapshot back.
    final old = MemoryNoteStore();
    await old.put('n1', _stored('n1', 'Old'));
    await old.put('n2', _stored('n2', 'Gone'));
    storage.data['davdart.space.v1'] = jsonEncode(old.toJson());

    final store = PersistentNoteStore(storage, items: items);
    expect((await store.all()).map((s) => s.local.summary), ['New']);
    expect(await store.getSyncToken(), 'newtok');
  });

  test('records from a partial import are dropped, not resurrected', () async {
    final storage = MemoryStorage();
    final items = newItemStore();
    // One record from an import that a build without the meta marker left
    // behind: records, no marker.
    await PersistentNoteStore(
      storage,
      items: items,
    ).put('zombie', _stored('zombie', 'Old copy'));
    await items.remove('davdart.space.v1/meta');
    final legacy = MemoryNoteStore();
    await legacy.put('n1', _stored('n1', 'A'));
    storage.data['davdart.space.v1'] = jsonEncode(legacy.toJson());

    final store = PersistentNoteStore(storage, items: items);
    expect((await store.all()).map((s) => s.local.uid), ['n1']);
    expect(storage.read('davdart.space.v1'), isNull);
    final again = PersistentNoteStore(storage, items: items);
    expect((await again.all()).map((s) => s.local.uid), ['n1']);
  });

  test('an import whose read-back differs keeps the legacy blob', () async {
    final legacy = MemoryNoteStore();
    await legacy.put('n1', _stored('n1', 'A'));
    final storage = MemoryStorage()
      ..data['davdart.space.v1'] = jsonEncode(legacy.toJson());

    final items = MangledItemStore(newItemStore());
    final store = PersistentNoteStore(storage, items: items);
    expect((await store.all()).map((s) => s.local.summary), ['A']);
    // The store mangles what it stores, so the import is not trusted.
    expect(storage.read('davdart.space.v1'), isNotNull);

    // The blob is still the source, so an edit lands there and is not lost.
    await store.put('n2', _stored('n2', 'B'));
    final reloaded =
        jsonDecode(storage.read('davdart.space.v1')!) as Map<String, dynamic>;
    expect((reloaded['notes'] as Map<String, dynamic>).keys.toSet(), {
      'n1',
      'n2',
    });
    final again = PersistentNoteStore(storage, items: items.inner);
    expect([for (final s in await again.all()) s.local.summary]..sort(), [
      'A',
      'B',
    ]);
  });

  test(
    'a session on the fallback backend never migrates or deletes the blob',
    () async {
      final memory = MemoryNoteStore();
      await memory.put('n1', _stored('n1', 'A'));
      final storage = MemoryStorage()
        ..data['davdart.space.v1'] = jsonEncode(memory.toJson());
      // IndexedDB failed to open, so records go to localStorage for this
      // session only: a later session reading IndexedDB would never see them.
      final items = KeyValueItemStore(MemoryStorage(), isDurable: false);

      final store = PersistentNoteStore(storage, items: items);
      expect((await store.all()).map((s) => s.local.summary), ['A']);
      expect(
        storage.read('davdart.space.v1'),
        isNotNull,
        reason: 'the blob is the only copy a later session can see',
      );
      expect(
        await items.keys(),
        isEmpty,
        reason: 'nothing is imported into a backend nobody reads later',
      );

      // Edits keep going to the blob, so they survive the next session too.
      await store.put('n2', _stored('n2', 'B'));
      final notes =
          (jsonDecode(storage.read('davdart.space.v1')!)
                  as Map<String, dynamic>)['notes']
              as Map<String, dynamic>;
      expect(notes.keys.toSet(), {'n1', 'n2'});
      final next = PersistentNoteStore(storage, items: newItemStore());
      expect([for (final s in await next.all()) s.local.summary]..sort(), [
        'A',
        'B',
      ]);
    },
  );

  test(
    'a blob-only session refuses to write once the records are live',
    () async {
      final memory = MemoryNoteStore();
      await memory.put('n1', _stored('n1', 'A'));
      final storage = MemoryStorage()
        ..data['davdart.space.v1'] = jsonEncode(memory.toJson());

      // A tab on the fallback backend: for this session the blob is the source.
      final blobOnly = PersistentNoteStore(
        storage,
        items: KeyValueItemStore(storage, isDurable: false),
      );
      expect((await blobOnly.all()).map((s) => s.local.summary), ['A']);

      // Another tab migrates the blob into records and drops it.
      final other = PersistentNoteStore(
        storage,
        items: KeyValueItemStore(storage),
      );
      expect((await other.all()).map((s) => s.local.summary), ['A']);
      expect(storage.read('davdart.space.v1'), isNull);

      // The stale tab's edit must fail visibly rather than rebuild a blob that
      // the next session ignores.
      await expectLater(
        blobOnly.put('n2', _stored('n2', 'B')),
        throwsA(isA<StorageWriteException>()),
      );
      expect(
        storage.read('davdart.space.v1'),
        isNull,
        reason: 'never recreate the blob once the records are live',
      );
      final again = PersistentNoteStore(storage);
      expect((await again.all()).map((s) => s.local.summary), ['A']);
    },
  );

  test('records always come with a meta marker', () async {
    final storage = MemoryStorage();
    final items = newItemStore();
    final store = PersistentNoteStore(storage, items: items);
    await store.put('n1', _stored('n1', 'A'));
    expect(
      await items.read('davdart.space.v1/meta'),
      isNotNull,
      reason: 'without it a blob from anywhere looks like the source',
    );

    // A tab running an older bundle writes its whole blob back.
    final old = MemoryNoteStore();
    await old.put('n1', _stored('n1', 'Old'));
    await old.put('n2', _stored('n2', 'Older'));
    storage.data['davdart.space.v1'] = jsonEncode(old.toJson());

    final again = PersistentNoteStore(storage, items: items);
    expect((await again.all()).map((s) => s.local.summary), ['A']);
    expect(storage.read('davdart.space.v1'), isNotNull);
  });

  test('the import commits its records in one bulk write', () async {
    final memory = MemoryNoteStore();
    await memory.put('n1', _stored('n1', 'A'));
    await memory.put('n2', _stored('n2', 'B'));
    final storage = MemoryStorage()
      ..data['davdart.space.v1'] = _legacyJson(memory);

    final items = _BulkItems();
    await PersistentNoteStore(storage, items: items).all();

    expect(
      items.bulks,
      hasLength(1),
      reason: 'one transaction for the import, not one per record',
    );
    expect(items.bulks.single.keys, [
      'davdart.space.v1/item/n1',
      'davdart.space.v1/item/n2',
    ]);
    expect(items.singleWrites, [
      'davdart.space.v1/meta',
    ], reason: 'the marker goes on its own, after the records');
  });

  test('a bulk write stores every entry, in order', () async {
    final items = newItemStore();
    await items.writeMany({'a': '1', 'b': '2', 'c': '3'});
    expect((await items.keys()).toList(), ['a', 'b', 'c']);
    expect(await items.read('c'), '3');
  });

  test('a damaged legacy blob does not hide the records', () async {
    final storage = MemoryStorage();
    final items = newItemStore();
    await PersistentNoteStore(
      storage,
      items: items,
    ).put('n1', _stored('n1', 'Record'));
    // Records written before the meta marker existed: the marker is added by
    // the first write now, so the upgrade state is made by hand.
    await items.remove('davdart.space.v1/meta');
    storage.data['davdart.space.v1'] = '{not json';

    final store = PersistentNoteStore(storage, items: items);
    expect((await store.all()).map((s) => s.local.summary), ['Record']);
    expect(storage.read('davdart.space.v1.unreadable'), '{not json');
  });
}

StoredNote _stored(String uid, String summary) => StoredNote(
  local: Note(uid: uid, summary: summary, description: ''),
  dirty: true,
);

String _ics(String kind, String uid, String summary) =>
    'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//t//EN\r\n'
    'BEGIN:$kind\r\nUID:$uid\r\nDTSTAMP:20261119T000000Z\r\n'
    'SUMMARY:$summary\r\nEND:$kind\r\nEND:VCALENDAR\r\n';
