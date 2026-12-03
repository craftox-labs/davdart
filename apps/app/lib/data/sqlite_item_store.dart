import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'item_store.dart';
import 'key_value_storage.dart';

/// How many keys one `readMany` query may ask for. SQLite limits a statement's
/// parameters (999 in builds old enough to matter), and a whole store's load
/// asks for thousands of records, so the read goes in batches.
const int _readBatch = 500;

/// How long a call waits for a lock another connection holds on the same file
/// before giving up, and how long each retry pauses for. A second app window or
/// isolate can be mid-write, and a short wait turns that into a slower call
/// rather than a refused one.
const int _busyTimeoutMs = 5000;
const int _busyRetryMs = 20;

/// Per-item store in SQLite, one row per record: `records(key, value)`. The
/// native counterpart of [IndexedDbItemStore] (the web store), with the same
/// guarantees: one record per item, atomic single writes, and a bulk write or
/// bulk read that costs one transaction instead of one per record.
///
/// Every call here is synchronous SQLite work inside an async method: a
/// single-record read or write is small enough that it must not queue behind
/// an isolate, and a bulk import is one transaction.
class SqliteItemStore extends ItemStore {
  /// Records in the database file at [path], which is opened (and its table
  /// created) on the first call, so building the store costs nothing.
  SqliteItemStore(String path)
    : _path = path,
      _locate = null,
      _given = null,
      _reopenable = true;

  /// Records in the database file [locate] names, resolved on first use. The
  /// native app uses this to put the file in the app support directory, which
  /// only the platform knows.
  SqliteItemStore.located(Future<String> Function() locate)
    : _path = null,
      _locate = locate,
      _given = null,
      _reopenable = true;

  /// Records in [db], which the caller opened (and whose schema this store
  /// creates if it is missing). [close] closes it too: the store owns it from
  /// here.
  SqliteItemStore.database(Database db)
    : _path = null,
      _locate = null,
      _given = db,
      _reopenable = false;

  /// A store in an in-memory database, for tests and for a session that must
  /// not outlive itself.
  SqliteItemStore.inMemory() : this.database(sqlite3.openInMemory());

  final String? _path;
  final Future<String> Function()? _locate;
  final Database? _given;

  /// Whether [close] may be followed by another call that reopens the file. A
  /// database handed in (a test's, or an in-memory one) cannot be reopened.
  final bool _reopenable;

  Database? _db;
  Future<Database>? _opening;
  bool _closed = false;

  /// Native storage is a file: a record written is read again by the next
  /// session.
  @override
  bool get isDurable => true;

  /// The open database, opening it (and creating the table) on the first call.
  /// A failed open is retried by the next call rather than remembered.
  Future<Database> _database() {
    final open = _db;
    if (open != null) return Future.value(open);
    if (_closed && !_reopenable) {
      throw StateError('this item store was closed');
    }
    final opening = _opening;
    if (opening != null) return opening;
    final attempt = _opening = _openDatabase();
    // Only a pending open is cached: the entry is cleared when the attempt
    // settles, which is what makes a reopened store reopen and a failed open
    // retry. Attached after the assignment because this call may have returned
    // a future that is already complete (a fixed path, no locate to await).
    attempt.then<void>(
      (_) => _settle(attempt),
      onError: (Object _) => _settle(attempt),
    );
    return attempt;
  }

  void _settle(Future<Database> attempt) {
    if (identical(_opening, attempt)) _opening = null;
  }

  Future<Database> _openDatabase() async {
    final given = _given;
    if (given != null) return _db = _withTable(_withBusyTimeout(given));
    final path = _path ?? await _locate!();
    final db = sqlite3.open(path);
    try {
      return _db = _withTable(_withBusyTimeout(db));
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  /// Waits for another connection's lock instead of failing at once: a second
  /// window or isolate saving at the same moment takes its turn, and a call
  /// that is still locked out after [_busyTimeoutMs] gives up with SQLite's
  /// busy error (a write reports that as [StorageWriteException]).
  ///
  /// The wait is a busy handler rather than `PRAGMA busy_timeout`: the pragma's
  /// sleep happens in C, where a thread interrupt cuts it short (a 5000 ms
  /// pragma gave up after about 75 ms under `flutter test`), so it promises
  /// more waiting than it delivers. The count SQLite passes is how many times
  /// this lock event has already been retried, so the budget needs no clock.
  Database _withBusyTimeout(Database db) {
    db.busyHandler = (count) {
      if (count * _busyRetryMs >= _busyTimeoutMs) return false;
      sleep(const Duration(milliseconds: _busyRetryMs));
      return true;
    };
    return db;
  }

  /// Creates the record table if it is not there yet, so a new file and an
  /// existing one open the same way.
  Database _withTable(Database db) {
    db.execute(
      'CREATE TABLE IF NOT EXISTS records ('
      'key TEXT PRIMARY KEY, value TEXT NOT NULL)',
    );
    return db;
  }

  /// Closes the database. A file-backed store reopens it on its next call; a
  /// store over a database handed in (including [SqliteItemStore.inMemory])
  /// refuses further calls instead.
  void close() {
    final db = _db;
    _db = null;
    _closed = true;
    db?.close();
  }

  @override
  Future<String?> read(String key) async {
    final db = await _database();
    final rows = db.select('SELECT value FROM records WHERE key = ?', [key]);
    if (rows.isEmpty) return null;
    return rows.first['value'] as String;
  }

  /// One query for the whole load: all the wanted keys are asked for together,
  /// in batches that keep the statement's parameter count sane. Records that
  /// are not there are dropped, and the result follows the order asked for.
  @override
  Future<Map<String, String>> readMany(Iterable<String> keys) async {
    final wanted = keys.toList();
    if (wanted.isEmpty) return const {};
    final db = await _database();
    final stored = <String, String>{};
    for (var start = 0; start < wanted.length; start += _readBatch) {
      final batch = wanted.sublist(
        start,
        start + _readBatch > wanted.length ? wanted.length : start + _readBatch,
      );
      final placeholders = List.filled(batch.length, '?').join(', ');
      final rows = db.select(
        'SELECT key, value FROM records WHERE key IN ($placeholders)',
        batch,
      );
      for (final row in rows) {
        stored[row['key'] as String] = row['value'] as String;
      }
    }
    return {
      for (final key in wanted)
        if (stored.containsKey(key)) key: stored[key]!,
    };
  }

  @override
  Future<void> write(String key, String value) async {
    final db = await _database();
    try {
      db.execute(
        'INSERT INTO records (key, value) VALUES (?, ?) '
        'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
        [key, value],
      );
    } catch (_) {
      throw StorageWriteException(key);
    }
  }

  @override
  Future<void> remove(String key) async {
    final db = await _database();
    db.execute('DELETE FROM records WHERE key = ?', [key]);
  }

  /// Every key, in the order its record first arrived: the same order the
  /// memory store lists, so a store's items come back in the order they were
  /// imported or added.
  @override
  Future<Iterable<String>> keys() async {
    final db = await _database();
    return [
      for (final row in db.select('SELECT key FROM records ORDER BY rowid'))
        row['key'] as String,
    ];
  }

  /// One transaction for the whole map, so a bulk import is one commit and a
  /// failure halfway leaves either all of it or none of it. The first entry is
  /// named in the error, as a refused single write names its key.
  @override
  Future<void> writeMany(Map<String, String> entries) async {
    if (entries.isEmpty) return;
    final db = await _database();
    final first = entries.keys.first;
    try {
      db.execute('BEGIN IMMEDIATE');
      final statement = db.prepare(
        'INSERT INTO records (key, value) VALUES (?, ?) '
        'ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      );
      try {
        for (final e in entries.entries) {
          statement.execute([e.key, e.value]);
        }
      } finally {
        statement.close();
      }
      db.execute('COMMIT');
    } catch (_) {
      if (!db.autocommit) {
        try {
          db.execute('ROLLBACK');
        } catch (_) {
          // A transaction that is already gone needs no rollback.
        }
      }
      throw StorageWriteException(first);
    }
  }
}
