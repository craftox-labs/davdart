import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'browser_storage_web.dart';
import 'item_store.dart';
import 'key_value_storage.dart';

/// Per-item store over IndexedDB: one record per key in a single object store
/// (`records`) of the `davdart` database. Not exercised by unit tests here (no
/// browser); kept thin behind [defaultItemStore] and marked unverified.
///
/// Where IndexedDB is missing or refuses to open before it has ever worked
/// (storage blocked, private windows), the store keeps working over localStorage
/// instead, one record per key, so nothing is lost and the app behaves as it did
/// before per-item records. That fallback is a last resort: its records are
/// invisible to a session in which IndexedDB does work, so the next real load
/// uses those. A failure to reopen a backend that already worked is not a
/// reason to fall back, and the write fails instead.
class IndexedDbItemStore implements ItemStore {
  IndexedDbItemStore({
    web.IDBFactory? factory,
    this.database = 'davdart',
    this.store = 'records',
  }) : _givenFactory = factory;

  /// Resolved on first use, not in the constructor: reading `window.indexedDB`
  /// throws where storage is blocked, and this store is built during startup.
  final web.IDBFactory? _givenFactory;
  final String database;
  final String store;

  web.IDBDatabase? _db;
  Future<web.IDBDatabase>? _opening;

  /// Set once IndexedDB is known to be unusable; every call then goes here.
  ItemStore? _fallback;

  /// Whether IndexedDB has opened at least once in this session. After that, a
  /// failure to reopen is transient (a connection the browser dropped, an
  /// upgrade another tab is running), so the session must not divert its writes
  /// to the fallback: the records it holds are read by this session only, and
  /// the next session would silently ignore them. The write fails instead, and
  /// the next call retries the open.
  bool _opened = false;

  /// True until an open attempt fails: the fallback's records are invisible to
  /// a later session in which IndexedDB works, so nothing may migrate into it.
  @override
  bool get isDurable => _fallback == null;

  /// Writes that have been issued but not yet committed. Every store call
  /// awaits its own write, so this exists for callers that want to wait for
  /// writes they did not wait for themselves.
  final PendingWrites _pending = PendingWrites();

  /// Waits for every write issued so far to commit. Best effort only: nothing
  /// here can make the browser wait for an unload, and a write that has not
  /// committed when the tab goes may be lost whatever this does (which is why
  /// user edits ask for strict durability at write time).
  Future<void> flush() => _pending.flush();

  /// The database, or null when IndexedDB cannot be used at all.
  Future<web.IDBDatabase?> _openOrNull() async {
    if (_fallback != null) return null;
    if (_db != null) return _db;
    try {
      return await (_opening ??= _doOpen());
    } catch (_) {
      _opening = null;
      if (_opened) rethrow;
      // Blocked or broken before it ever worked: one fallback for the rest of
      // the session, so a retry cannot start writing to a second place halfway
      // through.
      _fallback = KeyValueItemStore(defaultStorage(), isDurable: false);
      return null;
    }
  }

  /// The database for a write, with a failure to reopen a backend that worked
  /// earlier reported as a refused write rather than as a missing one.
  Future<web.IDBDatabase?> _writeOpen(String key) async {
    try {
      return await _openOrNull();
    } catch (_) {
      throw StorageWriteException(key);
    }
  }

  Future<web.IDBDatabase> _doOpen() async {
    final done = Completer<web.IDBDatabase>();
    final factory = _givenFactory ?? web.window.indexedDB;
    final req = factory.open(database, 1);
    req.onupgradeneeded = ((web.IDBVersionChangeEvent _) {
      final db = req.result as web.IDBDatabase;
      if (!db.objectStoreNames.contains(store)) {
        db.createObjectStore(store);
      }
    }).toJS;
    req.onsuccess = ((web.Event _) {
      done.complete(req.result as web.IDBDatabase);
    }).toJS;
    req.onerror = ((web.Event _) {
      done.completeError(
        req.error ?? web.DOMException('IndexedDB open failed', 'UnknownError'),
      );
    }).toJS;
    final db = await done.future;
    _db = db;
    _opened = true;
    _opening = null;
    // Another tab that upgrades the database would wait for this connection as
    // long as it stays open, so close it and let the next call reopen.
    db.onversionchange = ((web.Event _) => _drop(db)).toJS;
    // Dropped by the browser itself (storage cleared, evicted): the cached
    // connection is dead and every transaction on it would throw.
    db.onclose = ((web.Event _) => _drop(db)).toJS;
    return db;
  }

  @override
  Future<void> writeMany(Map<String, String> entries) =>
      _tracked(_writeMany(entries));

  Future<void> _writeMany(Map<String, String> entries) async {
    final first = entries.keys.firstOrNull ?? store;
    final db = await _writeOpen(first);
    if (db == null) return _fallback!.writeMany(entries);
    final objectStore = _writableFor(db, first, relaxed: true);
    final tx = objectStore.transaction;
    for (final e in entries.entries) {
      objectStore.put(e.value.toJS, e.key.toJS);
    }
    await _transactionDone(tx, first);
  }

  /// Forgets [db] as the open connection, if it still is the current one.
  void _drop(web.IDBDatabase db) {
    try {
      db.close();
    } catch (_) {
      // Already closed.
    }
    if (identical(_db, db)) _db = null;
  }

  /// A readwrite transaction for [key], with a synchronous failure (a closed
  /// connection, an expired transaction) surfaced like any other write failure.
  web.IDBObjectStore _writableFor(
    web.IDBDatabase db,
    String key, {
    bool relaxed = false,
  }) {
    try {
      return _writableTransaction(db, relaxed: relaxed).objectStore(store);
    } catch (_) {
      throw StorageWriteException(key);
    }
  }

  web.IDBObjectStore _storeOf(
    web.IDBDatabase db,
    web.IDBTransactionMode mode,
  ) => db.transaction(store.toJS, mode).objectStore(store);

  /// A readwrite transaction that asks for strict durability: a write that
  /// completed is then on disk, not only in a memory cache the browser may
  /// drop when the tab goes. [relaxed] trades that for speed on writes that
  /// are read back and verified anyway (an import). Browsers that do not know
  /// the options dictionary fall back to the default.
  web.IDBTransaction _writableTransaction(
    web.IDBDatabase db, {
    bool relaxed = false,
  }) {
    try {
      return db.transaction(
        store.toJS,
        'readwrite',
        web.IDBTransactionOptions(durability: relaxed ? 'relaxed' : 'strict'),
      );
    } catch (_) {
      return db.transaction(store.toJS, 'readwrite');
    }
  }

  @override
  Future<String?> read(String key) async {
    final db = await _openOrNull();
    if (db == null) return _fallback!.read(key);
    final store = _storeOf(db, 'readonly');
    final result = await _requestResult(store.get(key.toJS));
    return (result as JSString?)?.toDart;
  }

  @override
  Future<void> write(String key, String value) => _tracked(_write(key, value));

  Future<void> _write(String key, String value) async {
    final db = await _writeOpen(key);
    if (db == null) return _fallback!.write(key, value);
    final objectStore = _writableFor(db, key);
    final req = objectStore.put(value.toJS, key.toJS);
    await _requestDone(req, objectStore.transaction, key);
  }

  @override
  Future<void> remove(String key) => _tracked(_remove(key));

  Future<void> _remove(String key) async {
    final db = await _writeOpen(key);
    if (db == null) return _fallback!.remove(key);
    final objectStore = _writableFor(db, key);
    final req = objectStore.delete(key.toJS);
    await _requestDone(req, objectStore.transaction, key);
  }

  /// Counts a write as in flight, so [flush] can wait for it; the caller still
  /// gets the same future, and its error.
  Future<T> _tracked<T>(Future<T> write) {
    _pending.add(write.then<void>((_) {}));
    return write;
  }

  /// Elects one writer for [key] in a single readwrite transaction: the check
  /// and the write cannot interleave with another tab's.
  @override
  Future<bool> writeIfAbsent(String key, String value) =>
      _tracked(_writeIfAbsent(key, value));

  Future<bool> _writeIfAbsent(String key, String value) async {
    final db = await _writeOpen(key);
    if (db == null) return _fallback!.writeIfAbsent(key, value);
    final objectStore = _writableFor(db, key);
    final tx = objectStore.transaction;
    final done = Completer<bool>();
    var settled = false;
    var wrote = false;
    void finish(Object? error) {
      if (settled) return;
      settled = true;
      if (error == null) {
        done.complete(wrote);
      } else {
        done.completeError(error);
      }
    }

    final get = objectStore.get(key.toJS);
    get.onsuccess = ((web.Event _) {
      // Still the same transaction, so another tab cannot write between the
      // check and the write.
      if (get.result != null) return;
      wrote = true;
      objectStore.put(value.toJS, key.toJS);
    }).toJS;
    tx.oncomplete = ((web.Event _) => finish(null)).toJS;
    tx.onabort = ((web.Event _) => finish(StorageWriteException(key))).toJS;
    tx.onerror = ((web.Event _) => finish(StorageWriteException(key))).toJS;
    return done.future;
  }

  @override
  Future<Iterable<String>> keys() async {
    final db = await _openOrNull();
    if (db == null) return _fallback!.keys();
    final store = _storeOf(db, 'readonly');
    final result = await _requestResult(store.getAllKeys());
    return [
      for (final k in (result as JSArray<JSAny?>).toDart)
        (k as JSString).toDart,
    ];
  }

  /// Completes with the request's result, or fails with its error.
  Future<JSAny?> _requestResult(web.IDBRequest req) {
    final done = Completer<JSAny?>();
    req.onsuccess = ((web.Event _) => done.complete(req.result)).toJS;
    req.onerror = ((web.Event _) {
      done.completeError(
        req.error ??
            web.DOMException('IndexedDB request failed', 'UnknownError'),
      );
    }).toJS;
    return done.future;
  }

  /// Waits for a transaction to commit; a transaction abort throws
  /// [StorageWriteException].
  Future<void> _transactionDone(web.IDBTransaction tx, String key) {
    final done = Completer<void>();
    var settled = false;
    void finish(Object? error) {
      if (settled) return;
      settled = true;
      if (error == null) {
        done.complete();
      } else {
        done.completeError(error);
      }
    }

    tx.oncomplete = ((web.Event _) => finish(null)).toJS;
    tx.onabort = ((web.Event _) => finish(StorageWriteException(key))).toJS;
    tx.onerror = ((web.Event _) => finish(StorageWriteException(key))).toJS;
    return done.future;
  }

  /// Waits for a readwrite transaction to commit; a request error or
  /// transaction abort (quota exceeded, blocked) throws
  /// [StorageWriteException], matching the synchronous stores.
  Future<void> _requestDone(
    web.IDBRequest req,
    web.IDBTransaction tx,
    String key,
  ) {
    final done = Completer<void>();
    var settled = false;
    void finish(Object? error) {
      if (settled) return;
      settled = true;
      if (error == null) {
        done.complete();
      } else {
        done.completeError(error);
      }
    }

    tx.oncomplete = ((web.Event _) => finish(null)).toJS;
    tx.onabort = ((web.Event _) => finish(StorageWriteException(key))).toJS;
    req.onerror = ((web.Event _) => finish(StorageWriteException(key))).toJS;
    return done.future;
  }
}

ItemStore defaultItemStore() {
  final IndexedDbItemStore store;
  try {
    store = IndexedDbItemStore();
  } catch (_) {
    // Storage blocked before the store could even be built.
    return KeyValueItemStore(defaultStorage(), isDurable: false);
  }
  return store;
}
