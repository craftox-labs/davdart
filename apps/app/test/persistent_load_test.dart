import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/item_store.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/persistent_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// An [ItemStore] whose key listing fails [failKeys] times, as a backend that
/// is busy or blocked for a moment does.
class _FlakyItemStore implements ItemStore {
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
  Future<bool> writeIfAbsent(String key, String value) =>
      inner.writeIfAbsent(key, value);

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

/// An [ItemStore] whose claim write fails [failClaims] times, as a store that
/// is full or blocked for a moment does.
class _FlakyClaimStore implements ItemStore {
  _FlakyClaimStore(this.inner);

  final ItemStore inner;
  int failClaims = 1;

  @override
  bool get isDurable => inner.isDurable;

  @override
  Future<String?> read(String key) => inner.read(key);

  @override
  Future<void> write(String key, String value) => inner.write(key, value);

  @override
  Future<bool> writeIfAbsent(String key, String value) async {
    if (failClaims > 0) {
      failClaims--;
      throw StorageWriteException(key);
    }
    return inner.writeIfAbsent(key, value);
  }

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
  test('a failed load is retried by the next call', () async {
    final storage = MemoryStorage();
    final inner = MemoryItemStore();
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
    final inner = MemoryItemStore();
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
    final inner = MemoryItemStore();
    final store = PersistentNoteStore(
      storage,
      items: _FlakyClaimStore(inner),
    );

    // The claim write fails once, after the blob has filled the store.
    await expectLater(store.all(), throwsA(isA<StorageWriteException>()));

    expect(
      (await store.all()).map((s) => s.local.summary),
      ['A'],
      reason: 'the retry must take the blob branch again, not the empty one',
    );
    expect(await inner.read(_record('n1')), isNotNull);
    expect(
      storage.read(_key),
      isNull,
      reason: 'the verified import removed it',
    );
  });

  test('a record that parses but does not decode is skipped', () async {
    final storage = MemoryStorage();
    final items = MemoryItemStore();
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
    final items = _FlakyItemStore(MemoryItemStore(), failKeys: 0);
    await PersistentNoteStore(
      storage,
      items: items,
    ).put('n1', _stored('n1', 'A'));
    await items.write(_record('not json'), 'not json at all');

    final store = PersistentNoteStore(storage, items: items);
    expect((await store.all()).map((s) => s.local.summary), ['A']);
  });
}
