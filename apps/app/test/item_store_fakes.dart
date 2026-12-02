import 'dart:async';

import 'package:davdart_app/data/item_store.dart';

/// An [ItemStore] over another that can hold chosen calls open, so a test can
/// observe what a store does while a load or a migration is still in flight.
///
/// Calls are counted per operation and key, 1-based, in the order they start.
class ParkingItemStore extends ItemStore {
  ParkingItemStore(this.inner);

  final ItemStore inner;

  @override
  bool get isDurable => inner.isDurable;

  final Map<String, int> _calls = {};
  final Map<String, Completer<void>> _parkers = {};
  final Map<String, Completer<void>> _arrivals = {};

  /// Every completed call, as `read <key>` / `write <key>` pairs.
  final List<String> log = [];

  int calls(String op, String key) => _calls['$op $key'] ?? 0;

  /// Holds the [call]th [op] on [key] until [release] (or [releaseAll]).
  void hold(String op, String key, int call) {
    _parkers['$op $key#$call'] = Completer<void>();
  }

  /// Completes once the [call]th [op] on [key] has started, before it is
  /// released, so a test can act at that exact point.
  Future<void> arrived(String op, String key, int call) {
    if (calls(op, key) >= call) return Future.value();
    return (_arrivals['$op $key#$call'] ??= Completer<void>()).future;
  }

  void release(String op, String key, int call) =>
      _parkers.remove('$op $key#$call')?.complete();

  void releaseAll() {
    for (final parker in _parkers.values) {
      if (!parker.isCompleted) parker.complete();
    }
    _parkers.clear();
  }

  Future<void> _enter(String op, String key) async {
    final id = '$op $key';
    final call = _calls[id] = (_calls[id] ?? 0) + 1;
    log.add(id);
    final arrival = _arrivals['$id#$call'];
    if (arrival != null && !arrival.isCompleted) arrival.complete();
    final parker = _parkers['$id#$call'];
    if (parker != null) await parker.future;
  }

  @override
  Future<String?> read(String key) async {
    await _enter('read', key);
    return inner.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    await _enter('write', key);
    await inner.write(key, value);
  }

  @override
  Future<void> remove(String key) async {
    await _enter('remove', key);
    await inner.remove(key);
  }

  @override
  Future<Iterable<String>> keys() async {
    await _enter('keys', '');
    return inner.keys();
  }

  /// One bulk read, still entered per key so a test can hold a single
  /// record's read (the import's write-back) or wait for its arrival.
  @override
  Future<Map<String, String>> readMany(Iterable<String> keys) async {
    final wanted = keys.toList();
    log.add('readMany ${wanted.length}');
    for (final key in wanted) {
      await _enter('read', key);
    }
    return inner.readMany(wanted);
  }

  /// One `write` per entry, so a test can still hold a single record of a
  /// bulk write.
  @override
  Future<void> writeMany(Map<String, String> entries) async {
    for (final e in entries.entries) {
      await write(e.key, e.value);
    }
  }
}

/// An [ItemStore] standing in for a browser where IndexedDB is blocked before
/// it ever opens (storage blocked, a private window): it reads as durable
/// until the first call has tried and failed to open, then as the session-only
/// fallback the web store switches to, in the same order the web store's own
/// `isDurable` follows.
class BlockedOpenItemStore implements ItemStore {
  BlockedOpenItemStore(this.fallback);

  /// Where the records go once the open has failed.
  final ItemStore fallback;

  bool _blocked = false;

  @override
  bool get isDurable => !_blocked;

  @override
  Future<String?> read(String key) async {
    _blocked = true;
    return fallback.read(key);
  }

  @override
  Future<void> write(String key, String value) async {
    _blocked = true;
    await fallback.write(key, value);
  }

  @override
  Future<void> remove(String key) async {
    _blocked = true;
    await fallback.remove(key);
  }

  @override
  Future<Iterable<String>> keys() async {
    _blocked = true;
    return fallback.keys();
  }

  @override
  Future<void> writeMany(Map<String, String> entries) async {
    _blocked = true;
    await fallback.writeMany(entries);
  }
}

/// An [ItemStore] whose key listing fails, as a broken backend would.
class BrokenItemStore extends ItemStore {
  @override
  bool get isDurable => true;

  @override
  Future<String?> read(String key) async => null;

  @override
  Future<Map<String, String>> readMany(Iterable<String> keys) async =>
      throw StateError('the item store is unreachable');

  @override
  Future<void> write(String key, String value) async {}

  @override
  Future<void> remove(String key) async {}

  @override
  Future<Iterable<String>> keys() async =>
      throw StateError('the item store is unreachable');

  @override
  Future<void> writeMany(Map<String, String> entries) async =>
      throw StateError('the item store is unreachable');
}

/// An [ItemStore] that refuses to store what it is given: a write succeeds but
/// reads the value back changed, so write-back verification has to notice.
class MangledItemStore extends ItemStore {
  MangledItemStore(this.inner);

  final ItemStore inner;

  @override
  bool get isDurable => inner.isDurable;

  @override
  Future<String?> read(String key) async {
    final value = await inner.read(key);
    return value == null ? null : '$value ';
  }

  /// Changed in the bulk read too, so a write-back check that trusts
  /// [readMany] blindly cannot pass.
  @override
  Future<Map<String, String>> readMany(Iterable<String> keys) async {
    final values = await inner.readMany(keys);
    return {for (final e in values.entries) e.key: '${e.value} '};
  }

  @override
  Future<void> write(String key, String value) => inner.write(key, value);

  @override
  Future<void> remove(String key) => inner.remove(key);

  @override
  Future<Iterable<String>> keys() => inner.keys();

  @override
  Future<void> writeMany(Map<String, String> entries) =>
      inner.writeMany(entries);
}
