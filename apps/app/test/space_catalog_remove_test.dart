import 'dart:async';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/item_store.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'item_store_fakes.dart';

/// An [ItemStore] whose record deletes can be made to fail or to wait, as a
/// store that is locked or slow while a Space is being removed does.
class _FlakyRemoveStore extends ItemStore {
  _FlakyRemoveStore(this.inner);

  final MemoryItemStore inner;
  bool failRemoves = false;

  /// While set, a delete waits for [release], so a test can act while a
  /// cleanup is still running.
  bool parkRemoves = false;
  Completer<void>? _parked;
  Completer<void>? _arrival;

  /// Completes when a parked delete has started.
  Future<void> get arrived => (_arrival ??= Completer<void>()).future;

  void release() => _parked?.complete();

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
  Future<void> remove(String key) async {
    if (failRemoves) throw StateError('the record store is locked');
    if (parkRemoves) {
      final arrival = _arrival ??= Completer<void>();
      if (!arrival.isCompleted) arrival.complete();
      await (_parked ??= Completer<void>()).future;
    }
    await inner.remove(key);
  }

  @override
  Future<Iterable<String>> keys() => inner.keys();
}

/// An [ItemStore] where a write that was already in flight lands while the
/// Space's records are being removed, after the key list was read.
class _LateWriteStore extends ItemStore {
  _LateWriteStore(this.inner);

  final MemoryItemStore inner;

  /// Written once, by the first record delete, as that in-flight write would be.
  String? lateKey;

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
  Future<void> remove(String key) async {
    await inner.remove(key);
    final late = lateKey;
    if (late != null && late != key) {
      lateKey = null;
      await inner.write(late, '{}');
    }
  }

  @override
  Future<Iterable<String>> keys() => inner.keys();
}

/// A server with one notes collection, for sign-in and re-discovery.
http.Client _server() => MockClient((r) async {
  if (r.method == 'PROPFIND' && r.url.path == '/dav/tm/') {
    return http.Response(
      '<multistatus xmlns="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">'
      '<response><href>/dav/tm/</href><propstat><prop>'
      '<resourcetype><collection/></resourcetype></prop></propstat></response>'
      '<response><href>/dav/notes/</href><propstat><prop>'
      '<displayname>Notes</displayname>'
      '<resourcetype><collection/><C:calendar/></resourcetype>'
      '<C:supported-calendar-component-set><C:comp name="VJOURNAL"/>'
      '</C:supported-calendar-component-set></prop></propstat></response>'
      '</multistatus>',
      207,
    );
  }
  if (r.method == 'REPORT') {
    return http.Response(
      '<multistatus xmlns="DAV:"><sync-token>t1</sync-token></multistatus>',
      207,
    );
  }
  return http.Response('', 404);
});

void main() {
  test('removing a Space finishes even when its records cannot be', () async {
    final storage = MemoryStorage();
    final c = SpaceCatalog(storage, items: BrokenItemStore());
    final keep = c.add(
      'Keep',
    ); // The user space stays; the other Space is removable.
    final one = c.add('One');
    // Legacy keys belong to the Space being removed.
    storage.write('sp.${one.id}.davdart.space.v1', 'legacy');
    storage.write('sp.${one.id}.tasks.v1', 'legacy');

    expect(await c.remove(one.id), isTrue);

    expect(c.workspaces.map((s) => s.id), [keep.id]);
    expect(c.current, isNot(one.id));
    expect(storage.read('sp.${one.id}.davdart.space.v1'), isNull);
    expect(storage.read('sp.${one.id}.tasks.v1'), isNull);
    // The removal is saved, so a reload does not bring the Space back.
    final again = SpaceCatalog(storage, items: BrokenItemStore());
    expect(again.workspaces.map((s) => s.id), [keep.id]);
  });

  test(
    'removing the open Space opens its neighbour, not the dead one',
    () async {
      final storage = MemoryStorage();
      final c = SpaceCatalog(storage, items: BrokenItemStore());
      final one = c.add('One');
      final two = c.add('Two');
      final three = c.add('Three');
      c.select(two.id);

      expect(await c.remove(two.id), isTrue);

      expect(c.current, three.id);
      expect(c.workspaces.map((s) => s.id), [one.id, three.id]);
    },
  );

  test('a record written during the removal is removed too', () async {
    final storage = MemoryStorage();
    final items = _LateWriteStore(MemoryItemStore());
    final c = SpaceCatalog(storage, items: items);
    c.add('Keep'); // The user space stays; the other Space is removable.
    final one = c.add('One');
    final prefix = 'sp.${one.id}.davdart.space.v1';
    await items.write('$prefix/item/kept', '{}');
    await items.write('$prefix/meta', '{}');
    // A save that passed the dead-Space check before the Space went away.
    items.lateKey = '$prefix/item/late';

    expect(await c.remove(one.id), isTrue);

    expect(await items.read('$prefix/item/late'), isNull);
    expect(await items.read('$prefix/item/kept'), isNull);
    expect(await items.read('$prefix/meta'), isNull);
  });

  test('records a broken store could not delete are cleared later', () async {
    final storage = MemoryStorage();
    final items = _FlakyRemoveStore(MemoryItemStore());
    final c = SpaceCatalog(storage, items: items);
    c.add('Keep'); // The user space stays; the other Space is removable.
    final one = c.add('One');
    final record = 'sp.${one.id}.davdart.space.v1/item/n1';
    await items.write(record, '{}');

    items.failRemoves = true;
    expect(await c.remove(one.id), isTrue);
    expect(await items.read(record), isNotNull);

    // A later session finishes the deletion the first one could not.
    items.failRemoves = false;
    final again = SpaceCatalog(storage, items: items);
    await again.pendingRecordCleanup;
    expect(await items.read(record), isNull);
    expect(storage.read('davdart.recordcleanup.v1'), isNot(contains(one.id)));
  });

  test('a re-created Space is cleared before a zombie can write', () async {
    final storage = MemoryStorage();
    final items = _FlakyRemoveStore(MemoryItemStore());
    final c = SpaceCatalog(
      storage,
      davBase: Uri.parse('https://fake.test/dav/'),
      httpClient: _server(),
      items: items,
    );
    await c.signIn('tm', 'pw');
    final id = c.workspaces.single.id;
    final record = 'sp.$id.tasks.v1/item/old';
    // The Space's own stores, as a save still in flight would hold them.
    final zombie = c.sourceFor(id);
    await items.write(record, '{}');
    items.failRemoves = true;
    expect(await c.remove(id), isTrue);
    items.failRemoves = false;
    expect(await items.read(record), isNotNull, reason: 'the delete failed');

    // Signing in again finds the collection, so the id comes back and its old
    // records are cleared first. Hold that clear open.
    items.parkRemoves = true;
    final again = c.signIn('tm', 'pw');
    await items.arrived;
    await zombie.taskStore.put(
      't2',
      StoredTask(
        local: Task(uid: 't2', summary: 'Zombie'),
        dirty: true,
      ),
    );
    expect(
      await items.read(record),
      isNotNull,
      reason: 'the record the delete failed on is still there',
    );
    expect(
      await items.read('sp.$id.tasks.v1/item/t2'),
      isNull,
      reason: 'the id is not live yet, so a save of the dead Space is ignored',
    );

    items.release();
    await again;
    expect(c.workspaces.single.id, id);
    expect(await items.read(record), isNull);
    expect(await items.read('sp.$id.tasks.v1/item/t2'), isNull);
  });

  test('a re-created Space does not pick up its old records', () async {
    final storage = MemoryStorage();
    final items = _FlakyRemoveStore(MemoryItemStore());
    final c = SpaceCatalog(
      storage,
      davBase: Uri.parse('https://fake.test/dav/'),
      httpClient: _server(),
      items: items,
    );
    await c.signIn('tm', 'pw');
    final id = c.workspaces.single.id;
    final record = 'sp.$id.davdart.space.v1/item/n1';
    await items.write(record, '{}');

    items.failRemoves = true;
    expect(await c.remove(id), isTrue);
    items.failRemoves = false;
    expect(await items.read(record), isNotNull, reason: 'the delete failed');

    // Signing in again finds the same collection, so the Space gets its id
    // back: its stores must not load the old records as live data.
    await c.signIn('tm', 'pw');
    expect(c.workspaces.single.id, id);
    expect(await items.read(record), isNull);
  });
}
