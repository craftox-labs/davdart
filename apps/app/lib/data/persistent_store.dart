import 'package:davdart/davdart.dart';

import 'import_lock.dart';
import 'item_store.dart';
import 'key_value_storage.dart';
import 'persistent_records.dart';
import 'storage_status.dart';

/// A [NoteStore] that persists each note as its own record in an [ItemStore]
/// (IndexedDB on the web, memory in tests) plus a small meta record holding
/// the sync token and revisions, instead of one whole-store JSON string; see
/// [PersistentRecords] for the load, migration and fallback rules.
class PersistentNoteStore implements NoteStore, StorageStatusSource {
  PersistentNoteStore(
    this.storage, {
    ItemStore? items,
    ImportLock? importLock,
    Duration? importWait,
    this.key = 'davdart.space.v1',
    String? prefix,
  }) : _items = items ?? KeyValueItemStore(storage) {
    _records = PersistentRecords(
      storage: storage,
      items: _items,
      key: key,
      prefix: prefix,
      importLock: importLock,
      importWait: importWait,
      collection: 'notes',
      toJson: toJson,
      loadJson: _loadJson,
      decodeItem: (_, record) => _decodeItem(record),
      encodeItem: _encodeItemFor,
      uids: () => _notes.keys,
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

  final Map<String, StoredNote> _notes = {};
  final List<Revision> _revisions = [];
  String? _token;

  static Map<String, Object?> _encodeNote(Note n) => {
    'ics': serializeNote(n),
    'href': n.href,
    'etag': n.etag,
  };

  static Note _decodeNote(Map<String, dynamic> m) =>
      parseNote(m['ics'] as String)
        ..href = m['href'] as String?
        ..etag = m['etag'] as String?;

  static Map<String, Object?> _encodeItem(StoredNote s) => {
    'local': _encodeNote(s.local),
    'base': s.base == null ? null : _encodeNote(s.base!),
    'dirty': s.dirty,
    'deleted': s.deleted,
  };

  Map<String, Object?>? _encodeItemFor(String uid) {
    final s = _notes[uid];
    return s == null ? null : _encodeItem(s);
  }

  static StoredNote _decodeItem(Map<String, dynamic> m) => StoredNote(
    local: _decodeNote(m['local'] as Map<String, dynamic>),
    base: m['base'] == null
        ? null
        : _decodeNote(m['base'] as Map<String, dynamic>),
    dirty: m['dirty'] as bool,
    deleted: m['deleted'] as bool,
  );

  static StoredNote _clone(StoredNote s) => StoredNote(
    local: s.local.copyWith(),
    base: s.base?.copyWith(),
    dirty: s.dirty,
    deleted: s.deleted,
  );

  /// Keeps at most [kRevisionCap] revisions per item, dropping the oldest (the
  /// merge engine stores the loser of a conflict in history).
  void _trimRevisions(String uid) => trimRevisions(_revisions, uid);

  /// The whole store as a JSON-ready map, in the same shape the previous
  /// single-JSON store used, so legacy data loads unchanged.
  Map<String, Object?> toJson() => {
    'syncToken': _token,
    'notes': {for (final e in _notes.entries) e.key: _encodeItem(e.value)},
    'revisions': [for (final r in _revisions) revisionToJson(r)],
  };

  void _loadJson(Map<String, dynamic> j) {
    _notes.clear();
    _revisions.clear();
    _token = j['syncToken'] as String?;
    for (final e in (j['notes'] as Map<String, dynamic>).entries) {
      _notes[e.key] = _decodeItem(e.value as Map<String, dynamic>);
    }
    for (final r in j['revisions'] as List<dynamic>) {
      _revisions.add(revisionFromJson(r as Map<String, dynamic>));
    }
  }

  @override
  Future<StoredNote?> get(String uid) async {
    await _records.ensureLoaded();
    final s = _notes[uid];
    return s == null ? null : _clone(s);
  }

  @override
  Future<List<StoredNote>> all() async {
    await _records.ensureLoaded();
    return [for (final s in _notes.values) _clone(s)];
  }

  @override
  Future<void> put(String uid, StoredNote s) async {
    await _records.ensureLoaded();
    _notes[uid] = _clone(s);
    await _records.writeItem(uid);
  }

  @override
  Future<void> remove(String uid) async {
    await _records.ensureLoaded();
    _notes.remove(uid);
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
