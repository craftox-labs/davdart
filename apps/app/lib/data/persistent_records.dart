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
/// empty, matching the previous behaviour.
///
/// The three persistent stores share this engine, so the load, migration and
/// fallback rules exist once instead of three times.
class PersistentRecords {
  PersistentRecords({
    required this.storage,
    required ItemStore items,
    required this.key,
    String? prefix,
    required this.collection,
    required this.toJson,
    required this.loadJson,
    required this.encodeItem,
    required this.uids,
  }) : _items = items,
       _prefix = prefix ?? key {
    _legacyRaw = storage.read(key);
  }

  final KeyValueStorage storage;
  final ItemStore _items;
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

  /// One item's JSON-ready record, or null when [uid] is no longer stored.
  final Map<String, Object?>? Function(String uid) encodeItem;

  /// Every stored uid.
  final Iterable<String> Function() uids;

  /// The legacy blob as read on creation, before anything parsed it: a load
  /// only spends time on it when no per-item meta record exists.
  String? _legacyRaw;

  bool _legacyFallback = false;

  /// The migration as one future. Every caller waits for it, so a write can
  /// never reach the legacy blob once the migration has started.
  Future<void>? _migrating;

  String get _metaKey => '$_prefix/meta';
  String get _itemPrefix => '$_prefix/item/';
  String _itemKey(String uid) => '$_itemPrefix$uid';

  /// The load (and any migration that follows it) as one future: every
  /// caller awaits the same one, so a slow first load cannot refill the
  /// in-memory copy from its stale snapshot after another caller has edited.
  Future<void>? _ready;

  Future<void> ensureLoaded() => _ready ??= _loadAndMigrate();

  Future<void> _loadAndMigrate() async {
    final meta = await _readMeta();
    if (meta != null) {
      // The meta record is the marker that the per-item store is live, so it
      // is the source of truth and the legacy blob is stale whatever it holds.
      // It is never imported over newer records, and it is left in place
      // rather than deleted on the strength of a read.
      await _loadRecords(meta);
      _legacyFallback = false;
      return;
    }
    if (_loadLegacy()) {
      // The legacy blob is the source until the import is verified.
      _legacyFallback = true;
      await _migrateOnce();
      return;
    }
    // No meta and no usable legacy blob (missing or damaged): the records are
    // all there is, including those of an earlier partial import.
    await _loadRecords(null);
  }

  /// The legacy blob, parsed into memory; false (after keeping a `.unreadable`
  /// copy) when it is missing or damaged.
  bool _loadLegacy() {
    final raw = _legacyRaw;
    _legacyRaw = null;
    if (raw == null || raw.isEmpty) return false;
    try {
      loadJson(jsonDecode(raw) as Map<String, dynamic>);
      return true;
    } catch (_) {
      // Keep the damaged value for recovery, then start from the records.
      storage.write('$key.unreadable', raw);
      loadJson({
        'syncToken': null,
        collection: <String, dynamic>{},
        'revisions': <dynamic>[],
      });
      return false;
    }
  }

  Future<Map<String, dynamic>?> _readMeta() async {
    final raw = await _items.read(_metaKey);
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
  /// cannot be read is skipped and left in place, so one damaged record cannot
  /// make the whole store unloadable.
  Future<void> _loadRecords(Map<String, dynamic>? meta) async {
    final items = <String, dynamic>{};
    for (final k in (await _items.keys()).toList()) {
      if (!k.startsWith(_itemPrefix)) continue;
      final raw = await _items.read(k);
      if (raw == null) continue;
      try {
        items[k.substring(_itemPrefix.length)] = jsonDecode(raw);
      } catch (_) {
        // Leave it where it is: it may still be recoverable by hand.
      }
    }
    final revisions = meta?['revisions'];
    loadJson({
      'syncToken': meta?['syncToken'],
      collection: items,
      'revisions': revisions is List ? revisions : <dynamic>[],
    });
  }

  /// Stores one item (or removes its record when it is gone) and, while the
  /// legacy blob is still the source, rewrites that blob instead.
  Future<void> writeItem(String uid) async {
    if (_legacyFallback) {
      _writeLegacy();
      return;
    }
    final encoded = encodeItem(uid);
    if (encoded == null) {
      await _items.remove(_itemKey(uid));
    } else {
      await _items.write(_itemKey(uid), jsonEncode(encoded));
    }
  }

  /// Stores the sync token and revisions; while the legacy blob is still the
  /// source, rewrites that blob instead.
  Future<void> writeMeta() async {
    if (_legacyFallback) {
      _writeLegacy();
      return;
    }
    await _items.write(_metaKey, _metaJson());
  }

  String _metaJson() {
    final whole = toJson();
    return jsonEncode({
      'syncToken': whole['syncToken'],
      'revisions': whole['revisions'],
    });
  }

  void _writeLegacy() => writeOrThrow(storage, key, jsonEncode(toJson()));

  /// Imports the legacy single-JSON entry into the per-item store once, then
  /// removes it only after a successful write-back read. A failed import keeps
  /// the legacy entry and stays on it, so no data is lost.
  Future<void> _migrateOnce() => _migrating ??= _migrateIfNeeded();

  Future<void> _migrateIfNeeded() async {
    if (!_legacyFallback) return;
    try {
      await _migrate();
    } catch (_) {
      // Keep the legacy entry and the whole-blob fallback, and drop the meta
      // record: it is the marker that the per-item store is live, so a failed
      // import must not leave one behind and hide the legacy blob for good.
      try {
        await _items.remove(_metaKey);
      } catch (_) {
        // Best effort: the legacy blob is still there either way.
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
    for (final k in (await _items.keys()).toList()) {
      if (!k.startsWith(_itemPrefix)) continue;
      if (!snapshot.containsKey(k.substring(_itemPrefix.length))) {
        await _items.remove(k);
      }
    }
    for (final e in snapshot.entries) {
      await _items.write(_itemKey(e.key), e.value);
    }
    final meta = _metaJson();
    await _items.write(_metaKey, meta);
    // Write-back read: the content must come back unchanged, not merely
    // exist, before the legacy blob is dropped.
    if (await _items.read(_metaKey) != meta) {
      throw StateError('meta write-back read failed');
    }
    for (final e in snapshot.entries) {
      if (await _items.read(_itemKey(e.key)) != e.value) {
        throw StateError('${_itemKey(e.key)} write-back read failed');
      }
    }
    storage.remove(key);
    _legacyFallback = false;
  }
}
