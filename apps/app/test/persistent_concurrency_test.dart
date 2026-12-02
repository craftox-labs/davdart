import 'dart:async';
import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/item_store.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/persistent_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'item_store_fakes.dart';

const _key = 'davdart.space.v1';
String _item(String uid) => '$_key/item/$uid';

/// An [ItemStore] over another that hands back a changed value for chosen
/// reads, as a backend that accepted a write but lost part of it would: the
/// import's write-back read then has to notice.
class _FailingReads implements ItemStore {
  _FailingReads(this.inner);

  final ItemStore inner;

  final Map<String, int> _mangles = {};
  final Map<String, int> _reads = {};

  /// Makes the [call]th read of [key] (1-based) return a value that differs.
  void mangle(String key, int call) => _mangles[key] = call;

  @override
  bool get isDurable => inner.isDurable;

  @override
  Future<String?> read(String key) async {
    final call = _reads[key] = (_reads[key] ?? 0) + 1;
    final value = await inner.read(key);
    if (_mangles[key] != call) return value;
    return value == null ? 'x' : '$value!';
  }

  @override
  Future<void> write(String key, String value) => inner.write(key, value);

  @override
  Future<void> remove(String key) => inner.remove(key);

  @override
  Future<Iterable<String>> keys() => inner.keys();

  @override
  Future<bool> writeIfAbsent(String key, String value) =>
      inner.writeIfAbsent(key, value);

  @override
  Future<void> writeMany(Map<String, String> entries) =>
      inner.writeMany(entries);
}

/// An [ItemStore] whose removal of [broken] throws, as a backend that refused
/// the cleanup call would.
class _FailingRemove implements ItemStore {
  _FailingRemove(this.inner, this.broken);

  final ItemStore inner;
  final String broken;

  @override
  bool get isDurable => inner.isDurable;

  @override
  Future<String?> read(String key) => inner.read(key);

  @override
  Future<void> write(String key, String value) => inner.write(key, value);

  @override
  Future<void> remove(String key) async {
    if (key == broken) throw StateError('$key cannot be removed');
    await inner.remove(key);
  }

  @override
  Future<Iterable<String>> keys() => inner.keys();

  @override
  Future<bool> writeIfAbsent(String key, String value) =>
      inner.writeIfAbsent(key, value);

  @override
  Future<void> writeMany(Map<String, String> entries) =>
      inner.writeMany(entries);
}

StoredNote _note(String uid, String summary) => StoredNote(
  local: Note(uid: uid, summary: summary, description: ''),
  dirty: true,
);

/// Every record a tab that imported [notes] would have left in the item store:
/// the item records plus the meta record.
Future<Map<String, String>> _records(Map<String, String> notes) async {
  final memory = MemoryStorage();
  final store = PersistentNoteStore(
    MemoryStorage(),
    items: KeyValueItemStore(memory),
  );
  for (final e in notes.entries) {
    await store.put(e.key, _note(e.key, e.value));
  }
  return Map.of(memory.data);
}

/// A storage holding the legacy single-JSON blob for [notes].
Future<MemoryStorage> _legacy(Map<String, String> notes) async {
  final memory = MemoryNoteStore();
  for (final e in notes.entries) {
    await memory.put(e.key, _note(e.key, e.value));
  }
  await memory.setSyncToken('tok');
  return MemoryStorage()..data[_key] = jsonEncode(memory.toJson());
}

List<String> _uids(List<StoredNote> notes) => [
  for (final s in notes) s.local.uid,
];

void main() {
  test('an edit made while the migration runs survives a reload', () async {
    final storage = await _legacy({'n1': 'A'});
    final items = ParkingItemStore(MemoryItemStore());
    final store = PersistentNoteStore(storage, items: items);

    // Hold the import at its first record write.
    items.hold('write', _item('n1'), 1);
    final load = store.all();
    await items.arrived('write', _item('n1'), 1);

    // The user edits while the import is mid-flight.
    final edit = store.put('n1', _note('n1', 'Edited'));
    await pumpEventQueue();
    items.releaseAll();
    await load;
    await edit;

    expect(
      storage.read(_key),
      isNull,
      reason: 'the verified import removed it',
    );
    final again = PersistentNoteStore(storage, items: items.inner);
    final notes = await again.all();
    expect([for (final s in notes) s.local.summary], ['Edited']);
  });

  test('a note added while the migration runs survives a reload', () async {
    final storage = await _legacy({'n1': 'A'});
    final items = ParkingItemStore(MemoryItemStore());
    final store = PersistentNoteStore(storage, items: items);

    items.hold('write', _item('n1'), 1);
    final load = store.all();
    await items.arrived('write', _item('n1'), 1);
    final add = store.put('n2', _note('n2', 'New'));
    await pumpEventQueue();
    items.releaseAll();
    await load;
    await add;

    expect(
      storage.read(_key),
      isNull,
      reason: 'the verified import removed it',
    );
    final again = PersistentNoteStore(storage, items: items.inner);
    expect(_uids(await again.all())..sort(), ['n1', 'n2']);
  });

  test('a note deleted while the migration runs stays deleted', () async {
    final storage = await _legacy({'n1': 'A'});
    final items = ParkingItemStore(MemoryItemStore());
    final store = PersistentNoteStore(storage, items: items);

    items.hold('write', _item('n1'), 1);
    final load = store.all();
    await items.arrived('write', _item('n1'), 1);
    final remove = store.remove('n1');
    await pumpEventQueue();
    items.releaseAll();
    await load;
    await remove;

    final again = PersistentNoteStore(storage, items: items.inner);
    expect(await again.get('n1'), isNull);
    expect(await again.getSyncToken(), 'tok');
  });

  test('a slow first load cannot overwrite a faster one\'s edit', () async {
    // Records only: no legacy blob, so the load is the first thing to happen.
    final storage = MemoryStorage();
    final inner = MemoryItemStore();
    await PersistentNoteStore(
      storage,
      items: inner,
    ).put('n1', _note('n1', 'A'));

    final items = ParkingItemStore(inner);
    final store = PersistentNoteStore(storage, items: items);

    // Hold the first load after it has read the meta and the key list.
    items.hold('read', _item('n1'), 1);
    final first = store.all();
    await items.arrived('read', _item('n1'), 1);

    // A second startup call enters the load too, and finishes first.
    final second = store.getSyncToken();
    await pumpEventQueue();
    final edit = store.put('n2', _note('n2', 'B'));
    await pumpEventQueue();

    items.releaseAll();
    await first;
    await second;
    await edit;

    expect(_uids(await store.all())..sort(), ['n1', 'n2']);
    final again = PersistentNoteStore(storage, items: inner);
    expect(_uids(await again.all())..sort(), ['n1', 'n2']);
  });

  test('a second tab does not import the blob its peer is importing', () async {
    final storage = await _legacy({'n1': 'A', 'n2': 'B'});
    final inner = MemoryItemStore();
    final items = ParkingItemStore(inner);
    final first = PersistentNoteStore(storage, items: items);
    final second = PersistentNoteStore(storage, items: items);

    // The first tab is parked in the middle of its import.
    items.hold('write', _item('n1'), 1);
    final loadFirst = first.all();
    await items.arrived('write', _item('n1'), 1);

    // The second tab starts, finds no meta record, and must not import too.
    final loadSecond = second.all();
    await pumpEventQueue();
    items.releaseAll();
    await loadFirst;
    await loadSecond;

    expect(_uids(await first.all())..sort(), ['n1', 'n2']);
    expect(_uids(await second.all())..sort(), ['n1', 'n2']);
    expect(
      items.calls('write', _item('n1')),
      1,
      reason: 'one import, not one per tab',
    );
    expect(
      storage.read(_key),
      isNull,
      reason: 'the verified import removed it',
    );
  });

  test(
    'a second tab keeps a record its peer added during the import',
    () async {
      final storage = await _legacy({'n1': 'A'});
      final inner = MemoryItemStore();
      final items = ParkingItemStore(inner);
      final first = PersistentNoteStore(storage, items: items);
      final second = PersistentNoteStore(storage, items: items);

      items.hold('write', _item('n1'), 1);
      final loadFirst = first.all();
      await items.arrived('write', _item('n1'), 1);
      final loadSecond = second.all();
      await pumpEventQueue();
      // The user adds a note in the importing tab while its peer waits.
      final add = first.put('n2', _note('n2', 'New'));
      await pumpEventQueue();
      items.releaseAll();
      await loadFirst;
      await add;
      await loadSecond;

      final again = PersistentNoteStore(storage, items: inner);
      expect(_uids(await again.all())..sort(), ['n1', 'n2']);
      expect(storage.read(_key), isNull);
    },
  );

  test('a tab that loses the claim never falls back to the blob', () async {
    final storage = await _legacy({'n1': 'A', 'n2': 'B'});
    final inner = MemoryItemStore();
    final items = ParkingItemStore(inner);
    final first = PersistentNoteStore(storage, items: items);
    final second = PersistentNoteStore(storage, items: items);

    // The first tab holds the claim and sits in the middle of its import.
    items.hold('write', _item('n1'), 1);
    final loadFirst = first.all();
    await items.arrived('write', _item('n1'), 1);

    // The second tab loses the claim and its wait runs out. It must not settle
    // on the blob (the winner is about to delete it), so its load fails.
    await expectLater(second.all(), throwsA(isA<StateError>()));

    items.releaseAll();
    await loadFirst;

    // Its next call sees the winner's meta record and loads the records.
    expect(_uids(await second.all())..sort(), ['n1', 'n2']);

    // An edit from that tab now goes to a record, not to a revived blob.
    await second.put('n3', _note('n3', 'New'));
    expect(
      storage.read(_key),
      isNull,
      reason: 'the import removed it and nothing may recreate it',
    );
    final again = PersistentNoteStore(storage, items: inner);
    expect(_uids(await again.all())..sort(), ['n1', 'n2', 'n3']);
  });

  test('a peer never settles on the records of an import that fails', () async {
    final storage = await _legacy({'n1': 'A'});
    final inner = MemoryItemStore();
    final parking = ParkingItemStore(inner);
    final items = _FailingReads(parking);
    final first = PersistentNoteStore(storage, items: items);
    final second = PersistentNoteStore(storage, items: items);

    // Park the winner in its write-back read of the imported record and make
    // that read come back changed: the import is about to be disowned.
    parking.hold('read', _item('n1'), 1);
    items.mangle(_item('n1'), 1);
    final loadFirst = first.all();
    await parking.arrived('read', _item('n1'), 1);

    // The second tab starts while the winner still holds the claim.
    final loadSecond = second.all();
    var peerSettled = false;
    unawaited(
      loadSecond.then((_) => peerSettled = true, onError: (Object _) {}),
    );
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(
      peerSettled,
      isFalse,
      reason: 'the winner has not verified its import yet',
    );

    parking.releaseAll();
    await loadFirst;
    await loadSecond;

    // The peer imported the blob itself and verified it, so its own edit is
    // live rather than sitting next to a blob the next session would import.
    await second.put('n2', _note('n2', 'New'));
    expect(storage.read(_key), isNull);
    final again = PersistentNoteStore(storage, items: inner);
    expect(
      _uids(await again.all())..sort(),
      ['n1', 'n2'],
      reason: 'a later import must not delete a record a peer wrote',
    );
  });

  test(
    'a peer keeps the records of an import that finished before its claim '
    'was dropped',
    () async {
      final storage = await _legacy({'n1': 'A'});
      final inner = MemoryItemStore();
      final items = ParkingItemStore(inner);
      final peer = PersistentNoteStore(storage, items: items);

      // Another tab holds the import claim, so this tab loses the race.
      await inner.write('$_key/import', DateTime.now().toIso8601String());
      items.hold('writeIfAbsent', '$_key/import', 1);
      final load = peer.all();
      await items.arrived('writeIfAbsent', '$_key/import', 1);

      // That tab wrote its verified meta record (with a note edited since) and
      // died before it dropped the claim, which is now past its stale mark.
      for (final e in (await _records({'n1': 'A2', 'n2': 'New'})).entries) {
        await inner.write(e.key, e.value);
      }
      await inner.write(
        '$_key/import',
        DateTime.now()
            .subtract(const Duration(seconds: 61))
            .toIso8601String(),
      );
      items.releaseAll();
      await load;

      expect(
        [for (final s in await peer.all()) '${s.local.uid}:${s.local.summary}']
          ..sort(),
        ['n1:A2', 'n2:New'],
        reason: 'the import finished, so its records are the source',
      );
      final again = PersistentNoteStore(storage, items: inner);
      expect(
        _uids(await again.all())..sort(),
        ['n1', 'n2'],
        reason: 'a later session must not import the blob over them either',
      );
    },
  );

  test('a failed claim removal does not undo a finished import', () async {
    final storage = await _legacy({'n1': 'A'});
    final inner = MemoryItemStore();
    final store = PersistentNoteStore(
      storage,
      items: _FailingRemove(inner, '$_key/import'),
    );

    expect(_uids(await store.all()), ['n1']);
    expect(storage.read(_key), isNull, reason: 'the import removed the blob');

    // The import is finished and verified, so an edit goes to a record; it must
    // not revive the blob the import removed.
    await store.put('n2', _note('n2', 'New'));
    expect(
      storage.read(_key),
      isNull,
      reason: 'a failed cleanup must not disown the import',
    );

    final again = PersistentNoteStore(storage, items: inner);
    expect(_uids(await again.all())..sort(), ['n1', 'n2']);
  });

  test('a peer waits longer than 2 s for a large import', () async {
    final storage = await _legacy({
      for (var i = 0; i < 300; i++) 'n$i': 'N$i',
    });
    final inner = MemoryItemStore();
    final items = ParkingItemStore(inner);
    final first = PersistentNoteStore(storage, items: items);
    final second = PersistentNoteStore(storage, items: items);

    items.hold('write', _item('n0'), 1);
    final loadFirst = first.all();
    await items.arrived('write', _item('n0'), 1);

    final loadSecond = second.all();
    final secondSettles = expectLater(loadSecond, completes);
    await Future<void>.delayed(const Duration(milliseconds: 2400));

    items.releaseAll();
    await loadFirst;
    await secondSettles;
    expect((await second.all()).length, 300);
  });

  // A widget test's own zone and the zone of `runAsync` are different: a later
  // call must not be left waiting on the first caller's event loop, or a screen
  // that loads twice stays on its spinner and `pumpAndSettle` never settles.
  testWidgets('a store first used inside runAsync still answers later', (
    tester,
  ) async {
    final storage = MemoryStorage();
    final store = PersistentNoteStore(storage);
    await tester.runAsync(() => store.put('n1', _note('n1', 'A')));
    var saved = false;
    unawaited(store.put('n2', _note('n2', 'B')).then((_) => saved = true));
    await tester.pumpAndSettle();
    expect(saved, isTrue);
    expect(_uids(await store.all())..sort(), ['n1', 'n2']);
  });
}
