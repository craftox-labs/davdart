import 'package:davdart_app/data/item_store.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/sqlite_item_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'item_store_contract.dart';
import 'item_store_fakes.dart';

/// An [ItemStore] over a plain map that keeps only [read] from the default
/// [ItemStore.readMany], so the default itself is what is under test.
class _MapItemStore extends ItemStore {
  final Map<String, String> data = {};

  @override
  bool get isDurable => true;

  @override
  Future<String?> read(String key) async {
    if (key == 'broken') throw StateError('this record cannot be read');
    return data[key];
  }

  @override
  Future<void> write(String key, String value) async => data[key] = value;

  @override
  Future<void> remove(String key) async => data.remove(key);

  @override
  Future<Iterable<String>> keys() async => data.keys;

  @override
  Future<void> writeMany(Map<String, String> entries) async =>
      data.addAll(entries);
}

void main() {
  runItemStoreContract('memory', MemoryItemStore.new);
  runItemStoreContract('sqlite', SqliteItemStore.inMemory);

  test('a bulk read returns the keys that exist, and only those', () async {
    final items = MemoryItemStore();
    await items.writeMany({'a': '1', 'b': '', 'c': '3'});

    expect(await items.readMany(['a', 'b', 'missing']), {'a': '1', 'b': ''});
    expect(await items.readMany([]), isEmpty);
  });

  test('the default bulk read is the reads it makes, one per key', () async {
    final items = _MapItemStore()..data.addAll({'a': '1', 'c': '3'});

    expect(await items.readMany(['a', 'b', 'c']), {'a': '1', 'c': '3'});
  });

  test('a bulk read fails when one of its reads fails', () async {
    final items = _MapItemStore()..data.addAll({'a': '1', 'broken': 'x'});

    await expectLater(
      items.readMany(['a', 'broken']),
      throwsA(isA<StateError>()),
      reason: 'a record that cannot be read must fail the load, not vanish',
    );
  });

  test('a guarded store reads through to the store underneath', () async {
    final parking = ParkingItemStore(MemoryItemStore());
    await parking.inner.writeMany({'a': '1'});
    final guarded = GuardedItemStore(parking);

    expect(await guarded.readMany(['a', 'b']), {'a': '1'});
    expect(parking.log, [
      'readMany 2',
      'read a',
      'read b',
    ], reason: 'one bulk read, not a read per key through the guard');
  });

  test('a store that mangles records mangles the bulk read too', () async {
    final inner = MemoryItemStore();
    await inner.writeMany({'a': '1'});
    final items = MangledItemStore(inner);

    expect(await items.readMany(['a']), {'a': '1 '});
  });

  test('a key-value store only needs the interface to bulk read', () async {
    final storage = MemoryStorage()..data.addAll({'a': '1', 'b': '2'});
    final items = KeyValueItemStore(storage);

    expect(await items.readMany(['b', 'gone', 'a']), {'b': '2', 'a': '1'});
  });
}
