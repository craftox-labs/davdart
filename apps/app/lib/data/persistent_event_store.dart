import 'package:davdart/davdart.dart';

import 'import_lock.dart';
import 'item_store.dart';
import 'key_value_storage.dart';
import 'persistent_records.dart';
import 'storage_status.dart';

/// An [EventStore] that persists each event as its own record in an
/// [ItemStore] plus a small meta record; see [PersistentRecords] for the load,
/// migration and fallback rules.
class PersistentEventStore implements EventStore, StorageStatusSource {
  PersistentEventStore(
    this.storage, {
    ItemStore? items,
    ImportLock? importLock,
    Duration? importWait,
    this.key = 'events.v1',
    String? prefix,
  }) : _items = items ?? KeyValueItemStore(storage) {
    _records = PersistentRecords(
      storage: storage,
      items: _items,
      key: key,
      prefix: prefix,
      importLock: importLock,
      importWait: importWait,
      collection: 'events',
      toJson: toJson,
      loadJson: _loadJson,
      decodeItem: (_, record) => _decodeItem(record),
      encodeItem: _encodeItemFor,
      uids: () => _events.keys,
    );
  }

  final KeyValueStorage storage;
  final ItemStore _items;
  final String key;

  /// Whether edits are saved where the next session reads them; see
  /// [PersistentRecords.storageStatus].
  @override
  StorageStatus get storageStatus => _records.storageStatus;

  late final PersistentRecords _records;

  final Map<String, StoredEvent> _events = {};
  final List<Revision> _revisions = [];
  String? _token;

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

  Map<String, Object?>? _encodeItemFor(String uid) {
    final s = _events[uid];
    return s == null ? null : _encodeItem(s);
  }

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

  /// Keeps at most [kRevisionCap] revisions per item, dropping the oldest.
  void _trimRevisions(String uid) => trimRevisions(_revisions, uid);

  Map<String, Object?> toJson() => {
    'syncToken': _token,
    'events': {for (final e in _events.entries) e.key: _encodeItem(e.value)},
    'revisions': [for (final r in _revisions) revisionToJson(r)],
  };

  void _loadJson(Map<String, dynamic> j) {
    _events.clear();
    _revisions.clear();
    _token = j['syncToken'] as String?;
    for (final e in (j['events'] as Map<String, dynamic>).entries) {
      _events[e.key] = _decodeItem(e.value as Map<String, dynamic>);
    }
    for (final r in j['revisions'] as List<dynamic>) {
      _revisions.add(revisionFromJson(r as Map<String, dynamic>));
    }
  }

  @override
  Future<StoredEvent?> get(String uid) async {
    await _records.ensureLoaded();
    final s = _events[uid];
    return s == null ? null : _clone(s);
  }

  @override
  Future<List<StoredEvent>> all() async {
    await _records.ensureLoaded();
    return [for (final s in _events.values) _clone(s)];
  }

  @override
  Future<void> put(String uid, StoredEvent s) async {
    await _records.ensureLoaded();
    _events[uid] = _clone(s);
    await _records.writeItem(uid);
  }

  @override
  Future<void> remove(String uid) async {
    await _records.ensureLoaded();
    _events.remove(uid);
    await _records.writeItem(uid);
  }

  @override
  Future<String?> getSyncToken() async {
    await _records.ensureLoaded();
    return _token;
  }

  @override
  Future<void> setSyncToken(String? token) async {
    await _records.ensureLoaded();
    _token = token;
    await _records.writeMeta();
  }

  @override
  Future<void> addRevision(Revision r) async {
    await _records.ensureLoaded();
    _revisions.add(r);
    _trimRevisions(r.uid);
    await _records.writeMeta();
  }

  @override
  Future<List<Revision>> revisions(String uid) async {
    await _records.ensureLoaded();
    return [
      for (final r in _revisions)
        if (r.uid == uid) r,
    ];
  }
}
