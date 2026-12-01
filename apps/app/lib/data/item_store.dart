import 'package:davdart/davdart.dart';

import 'key_value_storage.dart';

/// How many earlier versions an item keeps when a sync merge had to pick a
/// winner. The merge engine stores the loser in history, so trimming drops
/// only the oldest entries.
const int kRevisionCap = 20;

/// Keeps at most [kRevisionCap] revisions per item in [revisions], dropping the
/// oldest of that item's entries.
void trimRevisions(List<Revision> revisions, String uid) {
  final at = <int>[];
  for (var i = 0; i < revisions.length; i++) {
    if (revisions[i].uid == uid) at.add(i);
  }
  final excess = at.length - kRevisionCap;
  if (excess <= 0) return;
  final drop = at.sublist(0, excess).toSet();
  for (var i = revisions.length - 1; i >= 0; i--) {
    if (drop.contains(i)) revisions.removeAt(i);
  }
}

/// Async per-item persistence: one record per item uid plus a small meta
/// record, so editing one item writes only that record instead of the whole
/// store. The web backs this with IndexedDB; tests and native use memory.
abstract class ItemStore {
  Future<String?> read(String key);

  /// Stores [value]; throws [StorageWriteException] when the write is refused
  /// (full or blocked).
  Future<void> write(String key, String value);

  Future<void> remove(String key);

  /// Every key currently stored.
  Future<Iterable<String>> keys();

  /// Whether a record written here is read again by a later session. False for
  /// a backend that is only a stand-in for this session (the localStorage
  /// fallback used while IndexedDB is blocked): importing into it would delete
  /// the one copy the next session can see.
  bool get isDurable => true;

  /// Stores [value] under [key] only when [key] holds nothing yet, and reports
  /// whether this call was the one that wrote it. Two tabs that both start the
  /// legacy import use it to elect one of them, so a backend that commits the
  /// check and the write together must do so in one transaction.
  Future<bool> writeIfAbsent(String key, String value);

  /// Stores every entry, in order, so a bulk import pays one transaction
  /// instead of one per record. Backends may commit them together where they
  /// can; a backend that cannot still stores each entry in the given order.
  Future<void> writeMany(Map<String, String> entries);
}

/// Tracks writes that have been issued but not yet committed, so a page can
/// wait for them when it is hidden or closed: the caller usually awaits its own
/// write, but an unawaited save can still be in flight when the tab goes.
class PendingWrites {
  final Set<Future<void>> _pending = {};

  /// How many writes are still in flight.
  int get count => _pending.length;

  /// Registers [write], which must already have started. The caller still
  /// awaits its own future for error handling; a failed write is settled here
  /// without the error escaping.
  void add(Future<void> write) {
    final done = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    _pending.add(done);
    done.whenComplete(() => _pending.remove(done));
  }

  /// Completes when every write issued so far has settled.
  Future<void> flush() {
    if (_pending.isEmpty) return Future.value();
    return Future.wait(_pending.toList());
  }
}

/// An [ItemStore] over a [KeyValueStorage]: each record is one key. Used in
/// tests and as a fallback so stores keep round-tripping through the same
/// storage instance.
class KeyValueItemStore implements ItemStore {
  KeyValueItemStore(this.storage, {this.isDurable = true});
  final KeyValueStorage storage;

  @override
  final bool isDurable;

  @override
  Future<String?> read(String key) async => storage.read(key);

  @override
  Future<void> write(String key, String value) async {
    if (!storage.write(key, value)) throw StorageWriteException(key);
  }

  @override
  Future<void> remove(String key) async => storage.remove(key);

  @override
  Future<bool> writeIfAbsent(String key, String value) async {
    if (storage.read(key) != null) return false;
    if (!storage.write(key, value)) throw StorageWriteException(key);
    return true;
  }

  @override
  Future<void> writeMany(Map<String, String> entries) async {
    for (final e in entries.entries) {
      await write(e.key, e.value);
    }
  }

  @override
  Future<Iterable<String>> keys() async => storage.keys;
}

/// In-memory [ItemStore] for native runs (the app is local-only there).
class MemoryItemStore extends KeyValueItemStore {
  MemoryItemStore() : super(MemoryStorage());
}

/// An [ItemStore] that ignores writes when [dead] returns true (its Space was
/// deleted while a save or sync was still running), mirroring
/// [PrefixedStorage].
class GuardedItemStore implements ItemStore {
  GuardedItemStore(this.inner, {this.dead});
  final ItemStore inner;
  final bool Function()? dead;

  @override
  bool get isDurable => inner.isDurable;

  bool get _ignore => dead?.call() ?? false;

  @override
  Future<String?> read(String key) async => inner.read(key);

  @override
  Future<void> write(String key, String value) async {
    if (_ignore) return;
    await inner.write(key, value);
  }

  @override
  Future<void> remove(String key) async {
    if (_ignore) return;
    await inner.remove(key);
  }

  @override
  Future<Iterable<String>> keys() async => inner.keys();

  @override
  Future<bool> writeIfAbsent(String key, String value) async =>
      _ignore ? false : inner.writeIfAbsent(key, value);

  @override
  Future<void> writeMany(Map<String, String> entries) async {
    if (_ignore) return;
    await inner.writeMany(entries);
  }
}
