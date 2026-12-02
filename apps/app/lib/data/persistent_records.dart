import 'dart:async';
import 'dart:convert';

import 'package:davdart/davdart.dart';

import 'item_store.dart';
import 'key_value_storage.dart';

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
/// The three persistent stores share this engine, so the load, migration and
/// fallback rules exist once instead of three times.
class PersistentRecords {
  PersistentRecords({
    required this.storage,
    required this.items,
    required this.key,
    String? prefix,
    required this.collection,
    required this.toJson,
    required this.loadJson,
    required this.decodeItem,
    required this.encodeItem,
    required this.uids,
  }) : _prefix = prefix ?? key {
    _legacyRaw = storage.read(key);
  }

  final KeyValueStorage storage;
  final ItemStore items;
  final String key;

  /// Namespace for per-item records (scoped per Space). Defaults to [key].
  final String _prefix;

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

  /// The legacy blob as read on creation, before anything parsed it: a load
  /// only spends time on it when no per-item meta record exists.
  ///
  /// It is kept until a load settles successfully, because a load can still
  /// fail after the blob filled memory (`writeIfAbsent` refused, a failed poll
  /// read in the wait loop): a retry must then take the same branch instead of
  /// finding "no blob" and replacing memory with the records it never got to
  /// write. See [_loadLegacy].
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

  /// Marks the tab that is importing the blob, so two tabs that start at once
  /// do not import it twice. Removed when the import settles; a claim left by a
  /// tab that was killed is taken as stale after [_importStale].
  String get _importKey => '$_prefix/import';

  static String _stamp() => DateTime.now().toIso8601String();
  static const _importPoll = Duration(milliseconds: 20);
  static const _importStale = Duration(seconds: 60);

  /// How many polls a tab waiting for another tab's import makes before its
  /// load fails. The wait is scaled by the size of the blob this tab is holding
  /// (four polls, 80 ms, per record the winner has to write and read back), so
  /// an import of a few thousand records is not declared stuck after the same
  /// 2 s a handful of them gets. The cap keeps a small blob's wait bounded
  /// (2500 polls, 50 s plus read latency, which can pass [_importStale]); open
  /// item: a crashed claim of a small blob still costs a 60 s stale mark. See
  /// docs/2026-12-02-storage-fixes3-notes.md, review 5.
  int get _importWaitTries {
    final tries = 100 + 4 * uids().length;
    return tries > 2500 ? 2500 : tries;
  }
  /// How many times a tab takes over (or competes for) the import claim after
  /// the tab holding it dropped it without importing. Bounded so a pair of
  /// tabs that keep failing cannot spin here.
  static const _importRounds = 3;

  /// Waits for the tab that holds the import claim to finish its import.
  ///
  /// The claim is the thing waited on, not the meta record: the winner writes
  /// its meta record last, after the records it describes read back unchanged,
  /// and removes that record again when the marker's own read fails, so a meta
  /// record on its own is not a promise that the records are live. The winner
  /// drops the claim only once both verifications passed and the blob is gone,
  /// so a claim that is gone is the completion signal.
  ///
  /// Null means the claim went away without a meta record: that tab's import
  /// failed and left the blob in place, so the caller may claim it itself.
  /// Throws when the wait runs out with a live claim and no meta record,
  /// because that tab may delete the blob at any moment: a tab that gave up
  /// into blob mode would hold stale data for the whole session and rewrite a
  /// blob nobody reads.
  Future<Map<String, dynamic>?> _waitForPeerImport() async {
    final tries = _importWaitTries;
    for (var i = 0; i < tries; i++) {
      await Future<void>.delayed(_importPoll);
      final claim = await items.read(_importKey);
      if (claim == null) {
        // Read the meta record only once the claim is gone: a record read
        // before that can be one the winner is about to disown.
        return _readMeta();
      }
      if (_isStaleClaim(claim)) {
        // The tab that held the claim may have done its job and died before it
        // dropped the claim. A meta record is written only once the records it
        // describes read back unchanged, so a meta record next to a stale claim
        // means the import finished: importing the blob now would write this
        // tab's older snapshot over records later tabs have added since.
        final meta = await _readMeta();
        try {
          await items.remove(_importKey);
        } catch (_) {
          // Best effort: the next load takes the stale claim over again.
        }
        return meta;
      }
    }
    // Held at the deadline: a tab that finished just before it wrote a meta
    // record, and that record is what a waiting tab must settle on. Otherwise
    // fail the load (the next call retries) rather than settle on records no
    // import verified.
    final meta = await _readMeta();
    if (meta != null) return meta;
    throw StateError('the legacy import claim of $_prefix is still held');
  }

  static bool _isStaleClaim(String claim) {
    final at = DateTime.tryParse(claim);
    if (at == null) return true;
    return DateTime.now().difference(at) > _importStale;
  }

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
            _loaded = true;
            _loading = false;
            _settleWaiters(null, null);
          },
          onError: (Object error, StackTrace trace) {
            _loading = false;
            _settleWaiters(error, trace);
          },
        ),
      );
    }
    return waiter.future;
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
    if (_loadLegacy()) {
      // The legacy blob is the source until the import is verified.
      _legacyFallback = true;
      for (var round = 0; round < _importRounds; round++) {
        if (await items.writeIfAbsent(_importKey, _stamp())) {
          // The claim is this tab's now, but a peer may have finished its own
          // import just before handing it over. Re-read the meta record before
          // importing: the blob would write this tab's older snapshot over the
          // verified records, and delete the ones the peer added after them.
          final meta = await _readMeta();
          if (meta != null) {
            try {
              await items.remove(_importKey);
            } catch (_) {
              // Best effort: the claim goes stale on its own.
            }
            await _adoptMeta(meta);
            return;
          }
          await _migrateOnce();
          return;
        }
        // Another tab is importing the same blob. Importing it too would write
        // this tab's stale snapshot over whatever that tab has stored by then
        // (and its cleanup would delete the records it added), so wait for its
        // meta record instead. Nothing is deleted here either way.
        final meta = await _waitForPeerImport();
        if (meta != null) {
          await _adoptMeta(meta);
          return;
        }
        // The claim went without a meta record: the tab that held it failed
        // and left the blob in place, so this tab may take it over.
      }
      // No answer can be trusted without a meta record: fail the load (the next
      // call retries) rather than settle on a blob another tab may delete.
      throw StateError('the legacy import of $_prefix did not settle');
    }
    // No meta and no usable legacy blob (missing or damaged): the records are
    // all there is, including those of an earlier partial import.
    await _loadRecords(null);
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
    final records = <String, dynamic>{};
    for (final k in (await items.keys()).toList()) {
      if (!k.startsWith(_itemPrefix)) continue;
      final raw = await items.read(k);
      if (raw == null) continue;
      final uid = k.substring(_itemPrefix.length);
      try {
        final record = jsonDecode(raw);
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

  /// Writes the meta record that marks the per-item store as live, once.
  Future<void> _writeMarker() async {
    await items.write(_metaKey, _metaJson());
    _metaPresent = true;
  }

  /// Stores the sync token and revisions; while the legacy blob is still the
  /// source, rewrites that blob instead.
  Future<void> writeMeta() async {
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
  /// the legacy entry and stays on it, so no data is lost.
  Future<void> _migrateOnce() async {
    if (!_legacyFallback) return;
    try {
      await _migrate();
    } catch (_) {
      // Keep the legacy entry and the whole-blob fallback, and drop the meta
      // record: it is the marker that the per-item store is live, so a failed
      // import must not leave one behind and hide the legacy blob for good.
      var markerGone = true;
      try {
        await items.remove(_metaKey);
        markerGone = await _readMeta() == null;
      } catch (_) {
        markerGone = false;
      }
      if (!markerGone) {
        // A marker that survived describes records nobody verified, and a tab
        // that reads it takes those records as live. Keeping the claim makes a
        // waiting tab time out and retry instead of trusting them; the claim
        // goes stale on its own if this tab never writes again.
        return;
      }
      try {
        await items.remove(_importKey);
      } catch (_) {
        // Best effort: the legacy blob is still there either way, and the
        // claim goes stale on its own.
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
    // describes records this import checked.
    for (final e in snapshot.entries) {
      if (await items.read(_itemKey(e.key)) != e.value) {
        throw StateError('${_itemKey(e.key)} write-back read failed');
      }
    }
    final meta = _metaJson();
    await items.write(_metaKey, meta);
    if (await items.read(_metaKey) != meta) {
      throw StateError('meta write-back read failed');
    }
    _metaPresent = true;
    // The blob goes before the claim, and the claim goes last: a waiting tab
    // takes a missing claim as "the import settled", so it must not be dropped
    // while the blob is still there to be imported again.
    storage.remove(key);
    try {
      await items.remove(_importKey);
    } catch (_) {
      // Best effort: the import is finished and verified, so a failed cleanup
      // must not disown it (that would drop the meta record and put this tab
      // back on a blob the import already removed). The claim goes stale on its
      // own, and a tab that finds it reads the meta record before taking over.
    }
    _legacyFallback = false;
  }
}
