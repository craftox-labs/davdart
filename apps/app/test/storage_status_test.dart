import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/import_lock.dart';
import 'package:davdart_app/data/item_store.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/data/persistent_store.dart';
import 'package:davdart_app/data/storage_status.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'item_store_fakes.dart';

const _key = 'davdart.space.v1';
String _item(String uid) => '$_key/item/$uid';

const _unavailable =
    'Storage is unavailable in this browser session. '
    'Changes will not be saved.';

StoredNote _note(String uid) => StoredNote(
  local: Note(uid: uid, summary: uid, description: ''),
  dirty: true,
);

/// A storage holding the legacy single-JSON blob for `n1`: an install that has
/// not migrated yet, so the blob is the only copy of its data.
MemoryStorage _legacy() {
  final memory = MemoryNoteStore();
  memory.put('n1', _note('n1'));
  memory.setSyncToken('tok');
  return MemoryStorage()..data[_key] = jsonEncode(memory.toJson());
}

SpaceNoteSource _source(KeyValueStorage storage, ItemStore items) =>
    SpaceNoteSource(
      Space(SpaceConfig(id: 's', name: 'S'), PersistentNoteStore(storage, items: items)),
    );

void main() {
  group('storage status', () {
    test('a store whose records are read by the next session is ok', () async {
      final storage = MemoryStorage();
      final first = PersistentNoteStore(storage, key: _key);
      await first.put('n1', _note('n1'));
      expect(first.storageStatus, StorageStatus.ok);

      // The next session reads the records the first one wrote.
      final again = PersistentNoteStore(storage, key: _key);
      await again.all();
      expect(again.storageStatus, StorageStatus.ok);
    });

    test('a blocked IndexedDB reports unavailable after the load', () async {
      // No blob: this install migrated, and its records are in the IndexedDB
      // this session cannot open, so the store loads empty and would accept
      // edits its next durable session never sees.
      final storage = MemoryStorage();
      final items = BlockedOpenItemStore(
        KeyValueItemStore(storage, isDurable: false),
      );
      final store = PersistentNoteStore(storage, key: _key, items: items);

      expect(
        store.storageStatus,
        StorageStatus.ok,
        reason: 'nothing is known before the load opens the backend',
      );
      expect(await store.all(), isEmpty);
      expect(store.storageStatus, StorageStatus.unavailable);
    });

    test('a session-only backend that still holds the blob keeps saving', () async {
      // Not migrated yet: the blob is the copy both this and the next session
      // read, so the writes do land and the notice would be a false alarm.
      final storage = _legacy();
      final store = PersistentNoteStore(
        storage,
        key: _key,
        items: KeyValueItemStore(storage, isDurable: false),
      );
      expect([for (final s in await store.all()) s.local.uid], ['n1']);
      await store.put('n2', _note('n2'));
      expect(store.storageStatus, StorageStatus.ok);
    });

    test('a platform without a lock across tabs is unavailable', () async {
      final storage = _legacy();
      final store = PersistentNoteStore(
        storage,
        key: _key,
        items: MemoryItemStore(),
        importLock: MemoryImportLock(available: false),
      );
      // The blob is shown, but every write fails, so nothing this session does
      // is saved.
      expect([for (final s in await store.all()) s.local.uid], ['n1']);
      expect(store.storageStatus, StorageStatus.unavailable);
    });

    test('a tab that gave up waiting for another tab\'s import says so', () async {
      final storage = _legacy();
      final inner = MemoryItemStore();
      final items = ParkingItemStore(inner);
      final lock = MemoryImportLock();
      final holder = PersistentNoteStore(
        storage,
        key: _key,
        items: items,
        importLock: lock,
      );
      final peer = PersistentNoteStore(
        storage,
        key: _key,
        items: inner,
        importLock: lock,
        importWait: const Duration(milliseconds: 20),
      );

      // The holder is stuck in its import, exactly as a tab whose IndexedDB
      // request never answers would be.
      items.hold('write', _item('n1'), 1);
      final holderLoad = holder.all();
      await items.arrived('write', _item('n1'), 1);

      expect([for (final s in await peer.all()) s.local.uid], ['n1']);
      expect(peer.storageStatus, StorageStatus.readOnlyWaiting);

      // Once the holder is done, a reload adopts its import and the notice
      // goes away.
      items.releaseAll();
      await holderLoad;
      final reloaded = PersistentNoteStore(storage, key: _key, items: inner);
      expect([for (final s in await reloaded.all()) s.local.uid], ['n1']);
      expect(reloaded.storageStatus, StorageStatus.ok);
    });
  });

  testWidgets('the notice shows while the store cannot save, and goes away', (
    t,
  ) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final storage = MemoryStorage();
    final s = AppState(
      _source(storage, KeyValueItemStore(storage, isDurable: false)),
      prefs: storage,
    );
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();

    expect(find.byKey(const Key('storage-notice')), findsOneWidget);
    expect(find.text(_unavailable), findsOneWidget);

    // The same Space, opened with a store that saves: the notice goes.
    s.source = _source(storage, KeyValueItemStore(storage));
    await s.load();
    await t.pumpAndSettle();
    expect(find.byKey(const Key('storage-notice')), findsNothing);
    expect(find.text(_unavailable), findsNothing);
  });
}
