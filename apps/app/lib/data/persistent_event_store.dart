import 'dart:convert';

import 'package:davdart/davdart.dart';

import 'item_store.dart';
import 'key_value_storage.dart';

/// An [EventStore] that persists each event as its own record in an
/// [ItemStore] plus a small meta record; see [PersistentNoteStore] for the
/// shared shape and the migration/fallback rules.
class PersistentEventStore implements EventStore {
  PersistentEventStore(
    this.storage, {
    ItemStore? items,
    this.key = 'events.v1',
    String? prefix,
  }) : _prefix = prefix ?? key,
       _items = items ?? KeyValueItemStore(storage) {
    _loadLegacy();
  }

  final KeyValueStorage storage;
  final ItemStore _items;
  final String key;

  /// Namespace for per-item records (scoped per Space). Defaults to [key].
  final String _prefix;

  final Map<String, StoredEvent> _events = {};
  final List<Revision> _revisions = [];
  String? _token;

  bool _loaded = false;
  bool _legacyFallback = false;
  bool _migrationAttempted = false;

  String get _metaKey => '$_prefix/meta';
  String _itemKey(String uid) => '$_prefix/item/$uid';

  static Map<String, Object?> _encodeEvent(Event n) => {
    'ics': serializeEvent(n),
    'href': n.href,
    'etag': n.etag,
  };

  static Event _decodeEvent(Map<String, dynamic> m) =>
      parseEvent(m['ics'] as String)
        ..href = m['href'] as String?
        ..etag = m['etag'] as String?;

  static Map<String, Object?> _encodeItem(StoredEvent s) => {
    'local': _encodeEvent(s.local),
    'base': s.base == null ? null : _encodeEvent(s.base!),
    'dirty': s.dirty,
    'deleted': s.deleted,
  };

  static StoredEvent _decodeItem(Map<String, dynamic> m) => StoredEvent(
    local: _decodeEvent(m['local'] as Map<String, dynamic>),
    base: m['base'] == null
        ? null
        : _decodeEvent(m['base'] as Map<String, dynamic>),
    dirty: m['dirty'] as bool,
    deleted: m['deleted'] as bool,
  );

  static StoredEvent _clone(StoredEvent s) => StoredEvent(
    local: s.local.copyWith(),
    base: s.base?.copyWith(),
    dirty: s.dirty,
    deleted: s.deleted,
  );

  static Map<String, Object?> _revisionJson(Revision r) => {
    'uid': r.uid,
    'at': r.at.toIso8601String(),
    'reason': r.reason,
    'summary': r.summary,
    'body': r.body,
  };

  static Revision _revisionFromJson(Map<String, dynamic> m) => Revision(
    uid: m['uid'] as String,
    at: DateTime.parse(m['at'] as String),
    reason: m['reason'] as String,
    summary: m['summary'] as String,
    body: m['body'] as String,
  );

  /// Keeps at most [kRevisionCap] revisions per item, dropping the oldest.
  void _trimRevisions(String uid) {
    final at = <int>[];
    for (var i = 0; i < _revisions.length; i++) {
      if (_revisions[i].uid == uid) at.add(i);
    }
    final excess = at.length - kRevisionCap;
    if (excess <= 0) return;
    final drop = at.sublist(0, excess).toSet();
    for (var i = _revisions.length - 1; i >= 0; i--) {
      if (drop.contains(i)) _revisions.removeAt(i);
    }
  }

  Map<String, Object?> toJson() => {
    'syncToken': _token,
    'events': {for (final e in _events.entries) e.key: _encodeItem(e.value)},
    'revisions': [for (final r in _revisions) _revisionJson(r)],
  };

  void _loadJson(Map<String, dynamic> j) {
    _events.clear();
    _revisions.clear();
    _token = j['syncToken'] as String?;
    for (final e in (j['events'] as Map<String, dynamic>).entries) {
      _events[e.key] = _decodeItem(e.value as Map<String, dynamic>);
    }
    for (final r in j['revisions'] as List<dynamic>) {
      _revisions.add(_revisionFromJson(r as Map<String, dynamic>));
    }
  }

  void _loadLegacy() {
    final raw = storage.read(key);
    if (raw == null || raw.isEmpty) return;
    try {
      _loadJson(jsonDecode(raw) as Map<String, dynamic>);
      _loaded = true;
      _legacyFallback = true;
    } catch (_) {
      storage.write('$key.unreadable', raw);
      _loadJson({'events': <String, dynamic>{}, 'revisions': <dynamic>[]});
      _loaded = true;
    }
  }

  void _writeLegacy() => writeOrThrow(storage, key, jsonEncode(toJson()));

  Future<void> _ensureLoaded() async {
    if (_loaded) {
      await _maybeMigrate();
      return;
    }
    final metaRaw = await _items.read(_metaKey);
    final events = <String, dynamic>{};
    final prefix = '$_prefix/item/';
    for (final k in await _items.keys()) {
      if (k.startsWith(prefix)) {
        final raw = await _items.read(k);
        if (raw != null) events[k.substring(prefix.length)] = jsonDecode(raw);
      }
    }
    String? token;
    var revisions = <dynamic>[];
    if (metaRaw != null) {
      final meta = jsonDecode(metaRaw) as Map<String, dynamic>;
      token = meta['syncToken'] as String?;
      revisions = meta['revisions'] as List<dynamic>;
    }
    _loadJson({'syncToken': token, 'events': events, 'revisions': revisions});
    _loaded = true;
  }

  Future<void> _maybeMigrate() async {
    if (!_legacyFallback || _migrationAttempted) return;
    _migrationAttempted = true;
    try {
      await _migrate();
    } catch (_) {
      // Keep the legacy entry and the whole-blob fallback.
    }
  }

  Future<void> _migrate() async {
    for (final e in _events.entries) {
      await _items.write(_itemKey(e.key), jsonEncode(_encodeItem(e.value)));
    }
    await _items.write(
      _metaKey,
      jsonEncode({
        'syncToken': _token,
        'revisions': [for (final r in _revisions) _revisionJson(r)],
      }),
    );
    if (await _items.read(_metaKey) == null) {
      throw StateError('meta write-back read failed');
    }
    final seen = <String>{};
    final prefix = '$_prefix/item/';
    for (final k in await _items.keys()) {
      if (k.startsWith(prefix)) {
        if (await _items.read(k) == null) {
          throw StateError('$k write-back read failed');
        }
        seen.add(k.substring(prefix.length));
      }
    }
    if (!_events.keys.every(seen.contains)) {
      throw StateError('item write-back read is incomplete');
    }
    storage.remove(key);
    _legacyFallback = false;
  }

  Future<void> _writeItem(String uid) async {
    if (_legacyFallback) {
      _writeLegacy();
      return;
    }
    final s = _events[uid];
    if (s == null) {
      await _items.remove(_itemKey(uid));
    } else {
      await _items.write(_itemKey(uid), jsonEncode(_encodeItem(s)));
    }
  }

  Future<void> _writeMeta() async {
    if (_legacyFallback) {
      _writeLegacy();
      return;
    }
    await _items.write(
      _metaKey,
      jsonEncode({
        'syncToken': _token,
        'revisions': [for (final r in _revisions) _revisionJson(r)],
      }),
    );
  }

  @override
  Future<StoredEvent?> get(String uid) async {
    await _ensureLoaded();
    final s = _events[uid];
    return s == null ? null : _clone(s);
  }

  @override
  Future<List<StoredEvent>> all() async {
    await _ensureLoaded();
    return [for (final s in _events.values) _clone(s)];
  }

  @override
  Future<void> put(String uid, StoredEvent s) async {
    await _ensureLoaded();
    _events[uid] = _clone(s);
    await _writeItem(uid);
  }

  @override
  Future<void> remove(String uid) async {
    await _ensureLoaded();
    _events.remove(uid);
    await _writeItem(uid);
  }

  @override
  Future<String?> getSyncToken() async {
    await _ensureLoaded();
    return _token;
  }

  @override
  Future<void> setSyncToken(String? token) async {
    await _ensureLoaded();
    _token = token;
    await _writeMeta();
  }

  @override
  Future<void> addRevision(Revision r) async {
    await _ensureLoaded();
    _revisions.add(r);
    _trimRevisions(r.uid);
    await _writeMeta();
  }

  @override
  Future<List<Revision>> revisions(String uid) async {
    await _ensureLoaded();
    return [
      for (final r in _revisions)
        if (r.uid == uid) r,
    ];
  }
}
