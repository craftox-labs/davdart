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
    _loadLegacy();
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

  bool _loaded = false;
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
    if (!_loaded) {
      await _load();
      _loaded = true;
    }
    await _migrateOnce();
  }

  Future<void> _load() async {
    final metaRaw = await _items.read(_metaKey);
    final items = <String, dynamic>{};
    for (final k in await _items.keys()) {
      if (k.startsWith(_itemPrefix)) {
        final raw = await _items.read(k);
        if (raw != null) {
          items[k.substring(_itemPrefix.length)] = jsonDecode(raw);
        }
      }
    }
    String? token;
    var revisions = <dynamic>[];
    if (metaRaw != null) {
      final meta = jsonDecode(metaRaw) as Map<String, dynamic>;
      token = meta['syncToken'] as String?;
      revisions = meta['revisions'] as List<dynamic>;
    }
    loadJson({'syncToken': token, collection: items, 'revisions': revisions});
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

  void _loadLegacy() {
    final raw = storage.read(key);
    if (raw == null || raw.isEmpty) return;
    try {
      loadJson(jsonDecode(raw) as Map<String, dynamic>);
      _loaded = true;
      _legacyFallback = true;
    } catch (_) {
      // Keep the damaged value for recovery, then start empty.
      storage.write('$key.unreadable', raw);
      loadJson({
        'syncToken': null,
        collection: <String, dynamic>{},
        'revisions': <dynamic>[],
      });
      _loaded = true;
    }
  }

  /// Imports the legacy single-JSON entry into the per-item store once, then
  /// removes it only after a successful write-back read. A failed import keeps
  /// the legacy entry and stays on it, so no data is lost.
  Future<void> _migrateOnce() => _migrating ??= _migrateIfNeeded();

  Future<void> _migrateIfNeeded() async {
    if (!_legacyFallback) return;
    try {
      await _migrate();
    } catch (_) {
      // Keep the legacy entry and the whole-blob fallback.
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
    for (final e in snapshot.entries) {
      await _items.write(_itemKey(e.key), e.value);
    }
    await _items.write(_metaKey, _metaJson());
    // Write-back read: every item must come back before the legacy goes.
    if (await _items.read(_metaKey) == null) {
      throw StateError('meta write-back read failed');
    }
    final seen = <String>{};
    for (final k in await _items.keys()) {
      if (k.startsWith(_itemPrefix)) {
        if (await _items.read(k) == null) {
          throw StateError('$k write-back read failed');
        }
        seen.add(k.substring(_itemPrefix.length));
      }
    }
    if (!snapshot.keys.every(seen.contains)) {
      throw StateError('item write-back read is incomplete');
    }
    storage.remove(key);
    _legacyFallback = false;
  }
}
