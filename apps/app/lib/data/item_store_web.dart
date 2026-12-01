import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'item_store.dart';
import 'key_value_storage.dart';

/// Per-item store over IndexedDB: one record per key in a single object store
/// (`records`) of the `davdart` database. Not exercised by unit tests here (no
/// browser); kept thin behind [defaultItemStore] and marked unverified.
class IndexedDbItemStore implements ItemStore {
  IndexedDbItemStore({
    web.IDBFactory? factory,
    this.database = 'davdart',
    this.store = 'records',
  }) : _factory = factory ?? web.window.indexedDB;

  final web.IDBFactory _factory;
  final String database;
  final String store;

  web.IDBDatabase? _db;
  Future<web.IDBDatabase>? _opening;

  /// Writes that have been issued but not yet committed, so the page can wait
  /// for them when it is hidden or closed.
  final PendingWrites _pending = PendingWrites();

  /// Waits for every write issued so far to commit.
  Future<void> flush() => _pending.flush();

  Future<web.IDBDatabase> _open() {
    if (_db != null) return Future.value(_db);
    return _opening ??= _doOpen();
  }

  Future<web.IDBDatabase> _doOpen() async {
    final done = Completer<web.IDBDatabase>();
    final req = _factory.open(database, 1);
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
    _opening = null;
    return db;
  }

  web.IDBObjectStore _storeOf(
    web.IDBDatabase db,
    web.IDBTransactionMode mode,
  ) => db.transaction(store.toJS, mode).objectStore(store);

  /// A readwrite transaction that asks for strict durability: a write that
  /// completed is then on disk, not only in a memory cache the browser may
  /// drop when the tab goes. Browsers that do not know the options dictionary
  /// fall back to the default.
  web.IDBObjectStore _writable(web.IDBDatabase db) {
    try {
      return db
          .transaction(
            store.toJS,
            'readwrite',
            web.IDBTransactionOptions(durability: 'strict'),
          )
          .objectStore(store);
    } catch (_) {
      return db.transaction(store.toJS, 'readwrite').objectStore(store);
    }
  }

  @override
  Future<String?> read(String key) async {
    final db = await _open();
    final store = _storeOf(db, 'readonly');
    final result = await _requestResult(store.get(key.toJS));
    return (result as JSString?)?.toDart;
  }

  @override
  Future<void> write(String key, String value) => _tracked(_write(key, value));

  Future<void> _write(String key, String value) async {
    final db = await _open();
    final objectStore = _writable(db);
    final req = objectStore.put(value.toJS, key.toJS);
    await _requestDone(req, objectStore.transaction, key);
  }

  @override
  Future<void> remove(String key) => _tracked(_remove(key));

  Future<void> _remove(String key) async {
    final db = await _open();
    final objectStore = _writable(db);
    final req = objectStore.delete(key.toJS);
    await _requestDone(req, objectStore.transaction, key);
  }

  /// Counts a write as in flight, so [flush] can wait for it; the caller still
  /// gets the same future, and its error.
  Future<void> _tracked(Future<void> write) {
    _pending.add(write);
    return write;
  }

  @override
  Future<Iterable<String>> keys() async {
    final db = await _open();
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
  final store = IndexedDbItemStore();
  _flushWhenHidden(store);
  return store;
}

/// Flushes issued writes when the page is hidden or closed. The stores await
/// their own writes, but an edit's save can pass through an unawaited flush,
/// and the browser makes no promise about in-flight data on unload.
void _flushWhenHidden(IndexedDbItemStore store) {
  void flush(web.Event _) {
    unawaited(store.flush());
  }

  web.document.addEventListener(
    'visibilitychange',
    ((web.Event event) {
      if (web.document.visibilityState == 'hidden') flush(event);
    }).toJS,
  );
  web.window.addEventListener('pagehide', flush.toJS);
}
