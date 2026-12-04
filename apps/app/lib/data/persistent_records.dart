import 'dart:async';
import 'dart:convert';

import 'package:davdart/davdart.dart';

import 'import_lock.dart';
import 'import_lock_stub.dart'
    if (dart.library.js_interop) 'import_lock_web.dart';
import 'item_store.dart';
import 'key_value_storage.dart';
import 'storage_status.dart';

/// One revision as stored in the legacy whole-store JSON and in the meta
/// record, shared by the three persistent stores.
Map<String, Object?> revisionToJson(Revision r) => {
  'uid': r.uid,
  'at': r.at.toIso8601String(),
  'reason': r.reason,
  'summary': r.summary,
  'body': r.body,
};

Revision revisionFromJson(Map<String, dynamic> m) => Revision(
  uid: m['uid'] as String,
  at: DateTime.parse(m['at'] as String),
  reason: m['reason'] as String,
  summary: m['summary'] as String,
  body: m['body'] as String,
);

/// How long a tab waits for another tab's import before it gives up and loads
/// the blob read-only. Long enough for a large store's import (hundreds of
/// records, seconds of IndexedDB work), short enough that a tab whose holder
/// hung on a request that never answers settles instead of spinning.
const Duration defaultImportWait = Duration(seconds: 15);

/// Persists one collection (notes, tasks or events) as one record per item
/// plus a meta record holding the sync token and revisions, instead of one
/// whole-store JSON string.
///
/// The legacy single-JSON entry in [storage] is read on creation and kept as
/// the source until it is migrated into the per-item store; a failed import
/// keeps it, and reads and writes fall back to it, so data is never lost. A
/// damaged legacy value is kept under `<key>.unreadable` and the store starts
/// empty, matching the previous behaviour. Nothing is imported while the item
/// store is not [ItemStore.isDurable], because those records would not be read
/// by the next session: the blob stays the source instead.
///
/// One tab imports the blob, elected by the [ImportLock] of the store: the
/// lock is held for the import, its write-back reads and the meta record, and
/// a tab that waits for it loads the records that import verified. A browser
/// releases the lock when the tab holding it dies, so a crashed import leaves
/// nothing to expire. Where no such lock exists, nothing is imported and the
/// session is read-only.
///
/// The three persistent stores share this engine, so the load, migration and
/// fallback rules exist once instead of three times.
class PersistentRecords {
  PersistentRecords({
    required this.storage,
    required this.items,
    required this.key,
    String? prefix,
    ImportLock? importLock,
    Duration? importWait,
    required this.collection,
    required this.toJson,
    required this.loadJson,
    required this.decodeItem,
    required this.encodeItem,
    required this.uids,
  }) : _prefix = prefix ?? key,
       _importLock = importLock ?? defaultImportLock(),
       _importWait = importWait ?? defaultImportWait {
    _legacyRaw = storage.read(key);
  }

  final KeyValueStorage storage;
  final ItemStore items;
  final String key;

  /// Namespace for per-item records (scoped per Space). Defaults to [key].
  final String _prefix;

  /// Elects one importing tab across the tabs of the origin; see [ImportLock].
  final ImportLock _importLock;

  /// How long a tab waits for the import lock before it gives up and loads the
  /// blob read-only; see [_loadBlobReadOnly].
  final Duration _importWait;

  /// Name of the item map in the whole-store JSON (`notes`, `tasks`, ...).
  final String collection;

  /// The whole store as JSON-ready map, in the same shape the previous
  /// single-JSON store used, so legacy data loads unchanged.
  final Map<String, Object?> Function() toJson;

  /// Replaces the in-memory state from a whole-store JSON-ready map.
  final void Function(Map<String, dynamic> json) loadJson;

  /// Decodes one item's stored record, so a record that parses but cannot be
  /// decoded is skipped on load instead of making the whole store unloadable.
  /// Throws when the record is unusable.
  final Object? Function(String uid, Map<String, dynamic> record) decodeItem;

  /// One item's JSON-ready record, or null when [uid] is no longer stored.
  final Map<String, Object?>? Function(String uid) encodeItem;

  /// Every stored uid.
  final Iterable<String> Function() uids;

  /// The legacy blob as it was last read: on creation, and again under the
  /// import lock (or before a read-only load), because the copy a waiting tab
  /// read on creation can be older than the blob it is finally let in on. A
  /// load only spends time on it when no per-item meta record exists.
  ///
  /// It is kept until a load settles successfully, because a load can still
  /// fail after the blob filled memory (the import failed, a record write
  /// refused, a key listing failed): a retry must then take the same branch
  /// instead of finding "no blob" and replacing memory with the records it
  /// never got to write. See [_loadLegacy].
  String? _legacyRaw;

  /// Whether a damaged legacy value has already been kept under
  /// `<key>.unreadable`, so a retried load does not write it again.
  bool _legacyKept = false;

  bool _legacyFallback = false;

  /// Whether the per-item store already holds a meta record. A store that has
  /// records but no meta looks like an unmigrated one to the next load, which
  /// would import any blob it finds over them, so the first write of a record
  /// writes the marker too.
  bool _metaPresent = false;

  /// The load runs once, and every caller waits for it, so a slow first load
  /// cannot refill the in-memory copy from its stale snapshot after another
  /// caller has edited, and no write can reach the legacy blob once the import
  /// that follows the load has started.
  ///
  /// The waiters hold completers of their own rather than a shared future:
  /// handing a caller a future that another caller created makes it resume in
  /// that caller's zone, and inside `flutter_test`'s `runAsync` zone that means
  /// resuming on the real event loop, which stalls a widget test's second load.
  bool _loading = false;
  bool _loaded = false;
  final List<Completer<void>> _waiters = [];

  String get _metaKey => '$_prefix/meta';
  String get _itemPrefix => '$_prefix/item/';
  String _itemKey(String uid) => '$_itemPrefix$uid';

  /// The name of the lock that elects one importer for this store. Web Locks
  /// names are shared by every tab of the origin, and one store is one prefix,
  /// so two Spaces (and the notes, tasks and events of one Space) import
  /// independently.
  String get _lockName => '$_prefix/import';

  /// Set when the blob could not be imported because the platform has no lock
  /// across tabs (an old browser): the records this session loaded may be only
  /// part of what the blob holds, so every write fails visibly instead of
  /// marking the store as live over a blob nobody imported. The blob itself is
  /// left untouched, so the next browser that can lock still imports it.
  bool _readOnly = false;

  /// Set when [_readOnly] came from a lock wait that ran out rather than from a
  /// platform with no lock at all: another tab is importing, so a reload can
  /// pick its records up, which the notice tells the user.
  bool _readOnlyWaiting = false;

  /// What the load now running has found, applied to [_readOnly] and
  /// [_readOnlyWaiting] when it settles. The flags describe the last settled
  /// attempt, so a retry in flight keeps the warning (writes are still
  /// refused) and it clears only once the retry has succeeded.
  bool _nextReadOnly = false;
  bool _nextReadOnlyWaiting = false;

  void _commitReadOnly() {
    _readOnly = _nextReadOnly;
    _readOnlyWaiting = _nextReadOnlyWaiting;
  }

  /// Whether a legacy blob is there to import: the raw value read on creation,
  /// which is kept until a load settles (see [_legacyRaw]).
  bool get _hasLegacyBlob => _legacyRaw?.isNotEmpty ?? false;

  /// Loads once; a caller that arrives later, or while the load is still
  /// running, waits for the same load through a future of its own.
  ///
  /// A failed load is not remembered: everyone waiting on it fails with the
  /// error, and the next call starts a fresh one, so one transient backend
  /// failure cannot brick the store for the rest of the session.
  Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    final waiter = Completer<void>();
    _waiters.add(waiter);
    if (!_loading) {
      _loading = true;
      unawaited(
        _loadAndMigrate().then(
          (_) {
            // The load settled, so the blob is no longer needed to decide what
            // the source is; a retry can no longer happen.
            _legacyRaw = null;
            _commitReadOnly();
            _loaded = true;
            _loading = false;
            _settleWaiters(null, null);
          },
          onError: (Object error, StackTrace trace) {
            // A failed attempt that already found the store read-only says
            // so; one that found nothing leaves the last answer standing.
            if (_nextReadOnly) _commitReadOnly();
            _loading = false;
            _settleWaiters(error, trace);
          },
        ),
      );
    }
    return waiter.future;
  }

  /// Whether this store's writes are saved where a later session reads them,
  /// so the shell can show one standing notice rather than leaving the user to
  /// work out why an edit did not come back. Read once the load has settled:
  /// the backend is only known to be unusable after it has been tried.
  StorageStatus get storageStatus {
    if (_readOnly) {
      return _readOnlyWaiting
          ? StorageStatus.readOnlyWaiting
          : StorageStatus.unavailable;
    }
    // A session-only backend that still holds the whole-store blob keeps
    // saving into it, and a later session imports it, so only the fallback
    // that found nothing to write back loses the edits.
    if (!items.isDurable && !_legacyFallback) return StorageStatus.unavailable;
    return StorageStatus.ok;
  }

  void _settleWaiters(Object? error, StackTrace? trace) {
    final waiters = List.of(_waiters);
    _waiters.clear();
    for (final waiter in waiters) {
      if (waiter.isCompleted) continue;
      if (error == null) {
        waiter.complete();
      } else {
        waiter.completeError(error, trace);
      }
    }
  }

  Future<void> _loadAndMigrate() async {
    // The flags describe an attempt, not the store: a load that fails after
    // they are set (the read-only copy could not be read, a record listing
    // failed) is retried, and the retry may take a different branch now that
    // the tab holding the lock has finished. Starting from clean means a load
    // that finds the imported records reports ok and accepts writes again.
    _nextReadOnly = false;
    _nextReadOnlyWaiting = false;
    final meta = await _readMeta();
    if (meta != null) {
      await _adoptMeta(meta);
      return;
    }
    if (!items.isDurable) {
      // The backend is a stand-in for this session only (the localStorage
      // fallback while IndexedDB is blocked), so a later session will not read
      // what is imported here. The blob is the only copy both sessions can
      // see: keep it, and keep writing to it rather than migrate.
      if (_loadLegacy()) {
        _legacyFallback = true;
        return;
      }
      await _loadRecords(null);
      return;
    }
    if (!_hasLegacyBlob) {
      // No meta and no legacy blob: the records are all there is, including
      // those of an earlier partial import.
      await _loadRecords(null);
      return;
    }
    try {
      final imported = await _importLock.runExclusive(
        _lockName,
        _importUnderLock,
        wait: _importWait,
      );
      // The tab holding the lock did not finish in time. It may be stuck rather
      // than slow, and its blob is untouchable until it is done, so this tab
      // stops waiting for it rather than spinning for the session.
      if (!imported) {
        _nextReadOnlyWaiting = true;
        await _loadBlobReadOnly();
      }
    } on ImportLockUnavailable {
      await _loadBlobReadOnly();
    }
  }

  /// The blob for this session only, with every write refused: the platform has
  /// no lock across tabs (an old browser), or the tab holding it did not let go
  /// in time.
  ///
  /// Nothing is imported and nothing is written. It never becomes the source
  /// the store writes back to, because a blob-mode session writes its own
  /// snapshot over the blob, and a session that cannot lock has no way to know
  /// whether another tab is importing that same blob: a snapshot written then
  /// would hide the import for every later session.
  Future<void> _loadBlobReadOnly() async {
    // The holder may have finished just after this tab stopped waiting: a meta
    // record means the import is done and the records are the source.
    final meta = await _readMeta();
    if (meta != null) {
      await _adoptMeta(meta);
      return;
    }
    _nextReadOnly = true;
    // Read it again: the copy the constructor saw may be older than the blob
    // the holder wrote since, and this session exists to show what is there.
    _legacyRaw = storage.read(key);
    if (!_loadLegacy()) await _loadRecords(null);
  }

  /// The load while the import lock is held, so no other tab can import.
  ///
  /// A meta record read here means another tab finished its import while this
  /// one waited for the lock (it writes that record last, after the records it
  /// describes read back unchanged, and the browser releases the lock when a
  /// tab dies), so the records are the source and the blob is not imported over
  /// them.
  Future<void> _importUnderLock() async {
    final meta = await _readMeta();
    if (meta != null) {
      await _adoptMeta(meta);
      return;
    }
    // The blob is read again now that no other tab can be writing it: the copy
    // the constructor took can be older. A tab whose import failed stays on the
    // blob and writes its edits there, so importing the snapshot from creation
    // would write those edits away and then remove the only copy of them.
    _legacyRaw = storage.read(key);
    if (!_loadLegacy()) {
      // Damaged (kept under `<key>.unreadable`) and already replaced in memory
      // by an empty store: the records are all there is.
      await _loadRecords(null);
      return;
    }
    // The legacy blob is the source until the import is verified.
    _legacyFallback = true;
    await _migrateOnce();
  }

  /// The legacy blob, parsed into memory; false (after keeping a `.unreadable`
  /// copy) when it is missing or damaged. The blob itself is not forgotten
  /// here: the load may still fail after this point, and a retry has to take
  /// the same branch. [ensureLoaded] drops it once a load settles.
  bool _loadLegacy() {
    final raw = _legacyRaw;
    if (raw == null || raw.isEmpty) return false;
    try {
      loadJson(jsonDecode(raw) as Map<String, dynamic>);
      return true;
    } catch (_) {
      if (!_legacyKept) {
        _legacyKept = true;
        // Keep the damaged value for recovery, then start from the records.
        storage.write('$key.unreadable', raw);
      }
      loadJson({
        'syncToken': null,
        collection: <String, dynamic>{},
        'revisions': <dynamic>[],
      });
      return false;
    }
  }

  /// Takes the per-item records as the source of truth. The meta record is
  /// written only once an import verified the records it describes, so it is
  /// the marker that the per-item store is live: the legacy blob is stale
  /// whatever it holds, it is never imported over these records, and it is left
  /// in place rather than deleted on the strength of a read.
  Future<void> _adoptMeta(Map<String, dynamic> meta) async {
    _metaPresent = true;
    await _loadRecords(meta);
    _legacyFallback = false;
  }

  Future<Map<String, dynamic>?> _readMeta() async {
    final raw = await items.read(_metaKey);
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      // An unreadable meta record is treated as absent; the records it
      // describes stay where they are.
      return null;
    }
  }

  /// Rebuilds the in-memory state from the per-item records. A record that
  /// cannot be read, parsed or decoded is skipped and left in place, so one
  /// damaged record cannot make the whole store unloadable.
  Future<void> _loadRecords(Map<String, dynamic>? meta) async {
    final itemKeys = [
      for (final k in (await items.keys()).toList())
        if (k.startsWith(_itemPrefix)) k,
    ];
    // One bulk read: a read per record is one transaction each on the web, and
    // a cold start pays that cost every time (thousands of records, minutes).
    final stored = await items.readMany(itemKeys);
    final records = <String, dynamic>{};
    for (final e in stored.entries) {
      final uid = e.key.substring(_itemPrefix.length);
      try {
        final record = jsonDecode(e.value);
        if (record is! Map<String, dynamic>) continue;
        decodeItem(uid, record);
        records[uid] = record;
      } catch (_) {
        // Leave it where it is: it may still be recoverable by hand.
      }
    }
    final revisions = meta?['revisions'];
    loadJson({
      'syncToken': meta?['syncToken'],
      collection: records,
      'revisions': revisions is List ? revisions : <dynamic>[],
    });
  }

  /// Stores one item (or removes its record when it is gone) and, while the
  /// legacy blob is still the source, rewrites that blob instead.
  Future<void> writeItem(String uid) async {
    _refuseIfReadOnly();
    if (_legacyFallback) {
      await _writeLegacy();
      return;
    }
    final encoded = encodeItem(uid);
    if (encoded == null) {
      await items.remove(_itemKey(uid));
    } else {
      await items.write(_itemKey(uid), jsonEncode(encoded));
    }
    if (!_metaPresent) await _writeMarker();
  }

  /// A read-only session (no lock across tabs, so no import) must fail its
  /// writes visibly: one that wrote a record would write the meta marker with
  /// it, and every later session would ignore the blob instead of importing it.
  void _refuseIfReadOnly() {
    if (_readOnly) throw StorageWriteException(key);
  }

  /// Writes the meta record that marks the per-item store as live, once.
  Future<void> _writeMarker() async {
    await items.write(_metaKey, _metaJson());
    _metaPresent = true;
  }

  /// Stores the sync token and revisions; while the legacy blob is still the
  /// source, rewrites that blob instead.
  Future<void> writeMeta() async {
    _refuseIfReadOnly();
    if (_legacyFallback) {
      await _writeLegacy();
      return;
    }
    await _writeMarker();
  }

  String _metaJson() {
    final whole = toJson();
    return jsonEncode({
      'syncToken': whole['syncToken'],
      'revisions': whole['revisions'],
    });
  }

  /// Rewrites the legacy blob, unless the per-item store became live while
  /// this tab was on the blob (another tab finished the import): a blob written
  /// then is ignored by every later session, so the write fails visibly instead
  /// of recreating a copy that hides the records.
  Future<void> _writeLegacy() async {
    if (await items.read(_metaKey) != null) throw StorageWriteException(key);
    writeOrThrow(storage, key, jsonEncode(toJson()));
  }

  /// Imports the legacy single-JSON entry into the per-item store once, then
  /// removes it only after a successful write-back read. A failed import keeps
  /// the legacy entry and stays on it, so no data is lost, and the lock is
  /// released when this returns, so the next load (in this tab or another)
  /// imports the blob itself instead of waiting for a lock nobody holds.
  Future<void> _migrateOnce() async {
    if (!_legacyFallback) return;
    try {
      await _migrate();
    } catch (_) {
      // Keep the legacy entry and the whole-blob fallback, and drop the meta
      // record: it is the marker that the per-item store is live, so a failed
      // import must not leave one behind and hide the legacy blob for good.
      try {
        await items.remove(_metaKey);
        if (await _readMeta() == null) _metaPresent = false;
      } catch (_) {
        // Best effort. A marker that survives this describes records that read
        // back unchanged before the import wrote it, which is the same promise
        // an import makes when it returns; only the marker's own read-back is
        // missing, so a tab that loads these records is still on safe ground.
      }
    }
  }

  Future<void> _migrate() async {
    // Snapshot first: nothing else can change the store while this runs,
    // because every write waits for this migration.
    final snapshot = <String, String>{};
    for (final uid in uids().toList()) {
      final encoded = encodeItem(uid);
      if (encoded != null) snapshot[uid] = jsonEncode(encoded);
    }
    // Records left by an earlier partial import are not in the legacy snapshot
    // (the blob stayed authoritative), so they are stale and would otherwise
    // come back as live items once the meta record exists.
    for (final k in (await items.keys()).toList()) {
      if (!k.startsWith(_itemPrefix)) continue;
      if (!snapshot.containsKey(k.substring(_itemPrefix.length))) {
        await items.remove(k);
      }
    }
    // One bulk write for the whole snapshot: a transaction per record would ask
    // for an fsync each time and widen the window in which another tab writes.
    await items.writeMany({
      for (final e in snapshot.entries) _itemKey(e.key): e.value,
    });
    // Write-back reads: the content must come back unchanged, not merely
    // exist, before the legacy blob is dropped. The records are verified before
    // the meta record goes in, so a marker that a waiting tab can see always
    // describes records this import checked. One bulk read, like the load: the
    // verification is worth nothing if it costs longer than the import itself.
    final itemKeys = [for (final e in snapshot.entries) _itemKey(e.key)];
    final written = await items.readMany(itemKeys);
    for (final entry in snapshot.entries) {
      final at = _itemKey(entry.key);
      if (written[at] != entry.value) {
        throw StateError('$at write-back read failed');
      }
    }
    final meta = _metaJson();
    await items.write(_metaKey, meta);
    if (await items.read(_metaKey) != meta) {
      throw StateError('meta write-back read failed');
    }
    _metaPresent = true;
    // The blob goes last, and only now: a load that finds no meta record takes
    // the blob as the source, so the records and the marker must be verified in
    // place before the one copy they came from is dropped. A tab waiting for
    // the lock finds the marker when it is let in, and loads these records
    // instead of importing the blob again.
    storage.remove(key);
    _legacyFallback = false;
  }
}
