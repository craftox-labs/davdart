import 'dart:async';
import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/import_lock.dart';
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
  Future<void> writeMany(Map<String, String> entries) =>
      inner.writeMany(entries);
}

StoredNote _note(String uid, String summary) => StoredNote(
  local: Note(uid: uid, summary: summary, description: ''),
  dirty: true,
);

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
    // Two stores over one lock stand in for two tabs of one browser.
    final lock = MemoryImportLock();
    final first = PersistentNoteStore(storage, items: items, importLock: lock);
    final second = PersistentNoteStore(storage, items: items, importLock: lock);

    // The first tab is parked in the middle of its import, holding the lock.
    items.hold('write', _item('n1'), 1);
    final loadFirst = first.all();
    await items.arrived('write', _item('n1'), 1);

    // The second tab finds no meta record, so it waits for the lock rather
    // than importing the same blob.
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
      final lock = MemoryImportLock();
      final first = PersistentNoteStore(
        storage,
        items: items,
        importLock: lock,
      );
      final second = PersistentNoteStore(
        storage,
        items: items,
        importLock: lock,
      );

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

  test('a tab that waits for the lock loads the winner\'s records', () async {
    final storage = await _legacy({'n1': 'A', 'n2': 'B'});
    final inner = MemoryItemStore();
    final items = ParkingItemStore(inner);
    final lock = MemoryImportLock();
    final first = PersistentNoteStore(storage, items: items, importLock: lock);
    final second = PersistentNoteStore(storage, items: items, importLock: lock);

    // The first tab holds the lock and sits in the middle of its import.
    items.hold('write', _item('n1'), 1);
    final loadFirst = first.all();
    await items.arrived('write', _item('n1'), 1);

    // The second tab waits on the lock, so its load is still pending.
    final loadSecond = second.all();
    var secondSettled = false;
    unawaited(
      loadSecond.then((_) => secondSettled = true, onError: (Object _) {}),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(secondSettled, isFalse, reason: 'the import lock is held');

    items.releaseAll();
    await loadFirst;
    await loadSecond;
    expect(_uids(await second.all())..sort(), ['n1', 'n2']);

    // An edit from that tab goes to a record, not to a revived blob.
    await second.put('n3', _note('n3', 'New'));
    expect(
      storage.read(_key),
      isNull,
      reason: 'the import removed it and nothing may recreate it',
    );
    final again = PersistentNoteStore(storage, items: inner);
    expect(_uids(await again.all())..sort(), ['n1', 'n2', 'n3']);
  });

  test('a peer imports when the winner\'s import fails', () async {
    final storage = await _legacy({'n1': 'A'});
    final inner = MemoryItemStore();
    final parking = ParkingItemStore(inner);
    final items = _FailingReads(parking);
    final lock = MemoryImportLock();
    final first = PersistentNoteStore(storage, items: items, importLock: lock);
    final second = PersistentNoteStore(storage, items: items, importLock: lock);

    // Park the winner in its write-back read of the imported record and make
    // that read come back changed: its import is about to fail.
    parking.hold('read', _item('n1'), 1);
    items.mangle(_item('n1'), 1);
    final loadFirst = first.all();
    await parking.arrived('read', _item('n1'), 1);

    // The second tab starts while the winner still holds the lock, and cannot
    // settle before the winner is done.
    final loadSecond = second.all();
    var peerSettled = false;
    unawaited(
      loadSecond.then((_) => peerSettled = true, onError: (Object _) {}),
    );
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(
      peerSettled,
      isFalse,
      reason: 'the winner has not finished its import yet',
    );

    parking.releaseAll();
    await loadFirst;
    await loadSecond;

    // The peer found no meta record and imported the blob itself, so its own
    // edit is live rather than sitting next to a blob the next session would
    // import.
    expect(storage.read(_key), isNull);
    await second.put('n2', _note('n2', 'New'));
    expect(storage.read(_key), isNull);
    final again = PersistentNoteStore(storage, items: inner);
    expect(_uids(await again.all())..sort(), [
      'n1',
      'n2',
    ], reason: 'a later import must not delete a record a peer wrote');
  });

  test('a peer imports the blob its winner edited after failing', () async {
    final storage = await _legacy({'n1': 'A'});
    final inner = MemoryItemStore();
    final lock = MemoryImportLock();
    // A store whose reads come back changed: the winner's import fails, so it
    // stays on the blob and writes there.
    final winner = PersistentNoteStore(
      storage,
      items: MangledItemStore(inner),
      importLock: lock,
    );
    // The peer is built now, so the copy of the blob it sees is the one from
    // before the winner's edit.
    final peer = PersistentNoteStore(storage, items: inner, importLock: lock);

    expect((await winner.all()).map((s) => s.local.summary), ['A']);
    expect(storage.read(_key), isNotNull, reason: 'a failed import keeps it');

    // The winner edits, and with no meta record it writes the blob: the blob is
    // the only copy of an edit its own import never made.
    await winner.put('n2', _note('n2', 'B'));
    expect(storage.read(_key), contains('B'));

    // The peer takes the lock once the winner is done, and must import the blob
    // as it stands now, not the copy it read when it was created.
    expect((await peer.all()).map((s) => s.local.summary).toList()..sort(), [
      'A',
      'B',
    ]);
    expect(storage.read(_key), isNull);
    final again = PersistentNoteStore(storage, items: inner);
    expect(_uids(await again.all())..sort(), [
      'n1',
      'n2',
    ], reason: 'the winner\'s edit is in the records, not only in the blob');
  });

  test('a failed import does not leave the store locked', () async {
    final storage = await _legacy({'n1': 'A'});
    final inner = MemoryItemStore();
    final lock = MemoryImportLock();
    // A store that mangles what it stores: the import's read-back fails, so the
    // tab stays on the blob.
    final failing = PersistentNoteStore(
      storage,
      items: MangledItemStore(inner),
      importLock: lock,
    );
    expect((await failing.all()).map((s) => s.local.summary), ['A']);
    expect(storage.read(_key), isNotNull, reason: 'a failed import keeps it');

    // The next load takes the lock and imports for real, instead of waiting for
    // a lock nobody holds.
    final next = PersistentNoteStore(storage, items: inner, importLock: lock);
    expect((await next.all()).map((s) => s.local.summary), ['A']);
    expect(storage.read(_key), isNull);
    final again = PersistentNoteStore(storage, items: inner);
    expect(_uids(await again.all()), ['n1']);
  });

  test('without a cross-tab lock the blob is loaded read-only', () async {
    final storage = await _legacy({'n1': 'A'});
    final inner = MemoryItemStore();
    final store = PersistentNoteStore(
      storage,
      items: inner,
      importLock: MemoryImportLock(available: false),
    );

    // Nothing elects one importer, so the blob is only read: the user sees
    // their data, and no record is written from it.
    expect((await store.all()).map((s) => s.local.summary), ['A']);
    expect(storage.read(_key), isNotNull);
    expect(await inner.keys(), isEmpty);

    // The session is read-only: a write must fail visibly instead of marking
    // the store as live over a blob nobody imported.
    await expectLater(
      store.put('n2', _note('n2', 'B')),
      throwsA(isA<StorageWriteException>()),
    );
    expect(storage.read(_key), isNotNull);
    expect(
      await inner.keys(),
      isEmpty,
      reason: 'no marker, so a later session still sees the blob as the source',
    );
  });

  test('a peer that waits too long for the lock loads read-only', () async {
    final storage = await _legacy({'n1': 'A'});
    final inner = MemoryItemStore();
    final items = ParkingItemStore(inner);
    final lock = MemoryImportLock();
    final holder = PersistentNoteStore(storage, items: items, importLock: lock);
    final peer = PersistentNoteStore(
      storage,
      items: inner,
      importLock: lock,
      importWait: const Duration(milliseconds: 50),
    );

    // The holder is stuck inside its import and holds the lock with it, exactly
    // as a tab whose IndexedDB request never answers would.
    items.hold('write', _item('n1'), 1);
    final loadHolder = holder.all();
    await items.arrived('write', _item('n1'), 1);

    // The peer stops waiting instead of queueing behind it for the session: the
    // blob is read for this session only, and nothing is written.
    expect((await peer.all()).map((s) => s.local.summary), ['A']);
    expect(storage.read(_key), isNotNull, reason: 'the blob is untouched');
    await expectLater(
      peer.put('n2', _note('n2', 'B')),
      throwsA(isA<StorageWriteException>()),
    );
    expect(
      await inner.keys(),
      isEmpty,
      reason: 'no import, so no record and no marker',
    );

    // The holder is unaffected: it finishes its import and drops the blob.
    items.releaseAll();
    await loadHolder;
    expect(storage.read(_key), isNull);
    final again = PersistentNoteStore(storage, items: inner);
    expect(_uids(await again.all()), ['n1']);
  });

  test(
    'a peer that gives up just after the import finished adopts it',
    () async {
      final storage = await _legacy({'n1': 'A'});
      final inner = MemoryItemStore();
      // The holder finishes its import (records, marker, blob gone) ...
      final done = PersistentNoteStore(storage, items: inner);
      expect(_uids(await done.all()), ['n1']);
      // ... and a peer whose wait ran out only now looks: it must adopt the
      // finished import and stay writable, not sit read-only until a reload.
      final peer = PersistentNoteStore(
        storage,
        items: inner,
        importLock: _TimedOutLock(),
      );
      expect(_uids(await peer.all()), ['n1']);
      await peer.put('n2', _note('n2', 'B'));
      expect(_uids(await peer.all()), containsAll(['n1', 'n2']));
    },
  );

  test('a peer waits for a slow import it arrives during', () async {
    final storage = await _legacy({for (var i = 0; i < 300; i++) 'n$i': 'N$i'});
    final inner = MemoryItemStore();
    final items = ParkingItemStore(inner);
    final lock = MemoryImportLock();
    final first = PersistentNoteStore(storage, items: items, importLock: lock);
    final second = PersistentNoteStore(storage, items: items, importLock: lock);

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

/// A lock whose wait always runs out, as if a stuck holder never let go.
class _TimedOutLock implements ImportLock {
  @override
  Future<bool> runExclusive(
    String name,
    Future<void> Function() body, {
    Duration? wait,
  }) async => false;
}
