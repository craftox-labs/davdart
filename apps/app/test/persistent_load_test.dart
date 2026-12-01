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

StoredNote _stored(String uid, String summary) => StoredNote(
  local: Note(uid: uid, summary: summary, description: ''),
  dirty: true,
);

const _key = 'davdart.space.v1';
String _record(String uid) => '$_key/item/$uid';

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
