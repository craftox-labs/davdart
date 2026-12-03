import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/import_lock.dart';
import 'package:davdart_app/data/item_store.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/persistent_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'item_store_choice.dart';

/// An [ItemStore] whose key listing fails [failKeys] times, as a backend that
/// is busy or blocked for a moment does.
class _FlakyItemStore extends ItemStore {
  _FlakyItemStore(this.inner, {this.failKeys = 1});

  final ItemStore inner;
  int failKeys;

  @override
  bool get isDurable => inner.isDurable;

  @override
  Future<String?> read(String key) => inner.read(key);

  @override
  Future<void> write(String key, String value) => inner.write(key, value);

  @override
  Future<void> writeMany(Map<String, String> entries) =>
      inner.writeMany(entries);

  @override
  Future<void> remove(String key) => inner.remove(key);

  @override
  Future<Iterable<String>> keys() async {
    if (failKeys > 0) {
      failKeys--;
      throw StateError('the item store is busy');
    }
    return inner.keys();
  }
}

/// An [ImportLock] that refuses the first lock it is asked for, as a browser
/// that fails to grant one does.
class _FlakyLock implements ImportLock {
  _FlakyLock(this.inner);

  final ImportLock inner;
  int failures = 1;

  @override
  Future<bool> runExclusive(
    String name,
    Future<void> Function() body, {
    Duration? wait,
  }) async {
    if (failures > 0) {
      failures--;
      throw StateError('the lock was refused');
    }
    return inner.runExclusive(name, body, wait: wait);
  }
}

/// An [ItemStore] that counts its reads, so a test can tell one bulk read from
/// a read per record.
class _CountingItemStore extends ItemStore {
  _CountingItemStore(this.inner);

  final ItemStore inner;

  /// Every single-key read, in order.
  final List<String> reads = [];

  /// Every bulk read, as the keys it was given.
  final List<List<String>> bulks = [];

  @override
  bool get isDurable => inner.isDurable;

  @override
  Future<String?> read(String key) {
    reads.add(key);
    return inner.read(key);
  }

  @override
  Future<Map<String, String>> readMany(Iterable<String> keys) {
    final wanted = keys.toList();
    bulks.add(wanted);
    return inner.readMany(wanted);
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

/// An [ItemStore] whose bulk read fails [failures] times, as a backend that is
/// busy or blocked for a moment does.
class _FlakyBulkItemStore extends ItemStore {
  _FlakyBulkItemStore(this.inner);

  final ItemStore inner;

  /// How many bulk reads still fail.
  int failures = 1;

  @override
  bool get isDurable => inner.isDurable;

  @override
  Future<String?> read(String key) => inner.read(key);

  @override
  Future<Map<String, String>> readMany(Iterable<String> keys) async {
    if (failures > 0) {
      failures--;
      throw StateError('the item store is busy');
    }
    return inner.readMany(keys);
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

StoredNote _stored(String uid, String summary) => StoredNote(
  local: Note(uid: uid, summary: summary, description: ''),
  dirty: true,
);

const _key = 'davdart.space.v1';
String _record(String uid) => '$_key/item/$uid';

/// A storage holding the legacy single-JSON blob for [notes], as a build that
/// predates per-item records leaves it.
Future<MemoryStorage> _legacyBlob(Map<String, String> notes) async {
  final memory = MemoryNoteStore();
  for (final e in notes.entries) {
    await memory.put(e.key, _stored(e.key, e.value));
  }
  await memory.setSyncToken('tok');
  return MemoryStorage()..data[_key] = jsonEncode(memory.toJson());
}

void main() {
  test('a load reads its records in one bulk read', () async {
    final storage = MemoryStorage();
    final items = newItemStore();
    final seeded = PersistentNoteStore(storage, items: items);
    await seeded.put('n1', _stored('n1', 'A'));
    await seeded.put('n2', _stored('n2', 'B'));
    await seeded.put('n3', _stored('n3', 'C'));

    final counting = _CountingItemStore(items);
    final store = PersistentNoteStore(storage, items: counting);
    expect((await store.all()).map((s) => s.local.summary), ['A', 'B', 'C']);
    expect(
      counting.bulks,
      hasLength(1),
      reason: 'a cold start pays one transaction for its records, not one each',
    );
    expect(counting.bulks.single, [
      _record('n1'),
      _record('n2'),
      _record('n3'),
    ]);
    expect(counting.reads, [
      '$_key/meta',
    ], reason: 'only the meta record is read on its own');
  });

  test('a load whose bulk read fails is retried', () async {
    final storage = MemoryStorage();
    final items = newItemStore();
    await PersistentNoteStore(
      storage,
      items: items,
    ).put('n1', _stored('n1', 'A'));

    final store = PersistentNoteStore(
      storage,
      items: _FlakyBulkItemStore(items),
    );
    await expectLater(store.all(), throwsA(isA<StateError>()));
    expect((await store.all()).map((s) => s.local.summary), ['A']);
  });

  test('a failed load is retried by the next call', () async {
    final storage = MemoryStorage();
    final inner = newItemStore();
    await PersistentNoteStore(
      storage,
      items: inner,
    ).put('n1', _stored('n1', 'A'));

    final store = PersistentNoteStore(storage, items: _FlakyItemStore(inner));
    await expectLater(store.all(), throwsA(isA<StateError>()));
    expect((await store.all()).map((s) => s.local.summary), ['A']);
  });

  test('a load that fails still fails every caller waiting on it', () async {
    final storage = MemoryStorage();
    final inner = newItemStore();
    await PersistentNoteStore(
      storage,
      items: inner,
    ).put('n1', _stored('n1', 'A'));

    final store = PersistentNoteStore(storage, items: _FlakyItemStore(inner));
    final first = store.all();
    final second = store.getSyncToken();
    await expectLater(first, throwsA(isA<StateError>()));
    await expectLater(second, throwsA(isA<StateError>()));
    expect((await store.all()).map((s) => s.local.summary), ['A']);
  });

  test('a retried load still imports the legacy blob', () async {
    final storage = await _legacyBlob({'n1': 'A'});
    final inner = newItemStore();
    final store = PersistentNoteStore(
      storage,
      items: inner,
      importLock: _FlakyLock(MemoryImportLock()),
    );

    // The lock is refused once, so the load fails after the blob was read on
    // creation and before it was imported.
    await expectLater(store.all(), throwsA(isA<StateError>()));

    expect((await store.all()).map((s) => s.local.summary), [
      'A',
    ], reason: 'the retry must take the blob branch again, not the empty one');
    expect(await inner.read(_record('n1')), isNotNull);
    expect(
      storage.read(_key),
      isNull,
      reason: 'the verified import removed it',
    );
  });

  test('a record that parses but does not decode is skipped', () async {
    final storage = MemoryStorage();
    final items = newItemStore();
    await PersistentNoteStore(
      storage,
      items: items,
    ).put('n1', _stored('n1', 'A'));
    // A record with the right JSON shape and the wrong contents.
    await items.write(
      _record('bad'),
      jsonEncode({'local': {}, 'dirty': 'yes', 'deleted': false}),
    );

    final store = PersistentNoteStore(storage, items: items);
    expect((await store.all()).map((s) => s.local.summary), ['A']);
    expect(
      await items.read(_record('bad')),
      isNotNull,
      reason: 'left where it is: it may still be recoverable by hand',
    );
  });

  test('an unreadable record does not stop the ones after it', () async {
    final storage = MemoryStorage();
    final items = _FlakyItemStore(newItemStore(), failKeys: 0);
    await PersistentNoteStore(
      storage,
      items: items,
    ).put('n1', _stored('n1', 'A'));
    await items.write(_record('not json'), 'not json at all');

    final store = PersistentNoteStore(storage, items: items);
    expect((await store.all()).map((s) => s.local.summary), ['A']);
  });
}
