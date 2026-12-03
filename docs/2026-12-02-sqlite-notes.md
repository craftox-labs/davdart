# SQLite item store, step 1 (2026-12-02)

Worktree `~/bot-repos/davdart-sqlite`, branch `sqlite`. Implements option B of
`2026-12-02-native-storage-options.md`: native builds keep per-item records in
SQLite, one table, behind the existing `defaultItemStore()` seam.

Commits (oldest first):

```
f2accbf storage: a sqlite item store over one records table
035ce00 test: the persistent suites run against sqlite too
1015d21 storage: native builds keep their records in sqlite
4b7def9 test: the native store lands one file in the app support directory
1bb8ef0 test: a note saved through the sqlite store survives the app closing
```

## What landed

- `apps/app/lib/data/sqlite_item_store.dart` — `SqliteItemStore extends
  ItemStore` over `package:sqlite3` 3.9.2 (no drift), one table
  `records(key TEXT PRIMARY KEY, value TEXT NOT NULL)`.
- `apps/app/lib/data/item_store_native.dart` — the native `defaultItemStore()`:
  a `SqliteItemStore.located(...)` whose file is
  `<app support directory>/records.sqlite3`, from `path_provider`. The directory
  is created on first use.
- `apps/app/lib/ui/app.dart` — the conditional import now has three branches,
  `item_store_stub.dart if (dart.library.io) item_store_native.dart if
  (dart.library.js_interop) item_store_web.dart`. The web branch is untouched.
- `apps/app/pubspec.yaml` — `sqlite3: ^3.9.2`, `path_provider: ^2.1.6`; dev
  `path_provider_platform_interface` (a fake for the seam test).

## Store decisions

- One connection, opened lazily on the first call (a store is built during
  startup; opening there would touch the disk before anything is read). A
  failed open is retried by the next call instead of being remembered. The
  table is created with `IF NOT EXISTS`, so a new file and an existing one open
  the same way.
- `keys()` is `SELECT key FROM records ORDER BY rowid`: insertion order, the
  same order `MemoryItemStore`'s map lists, so an import or a hand-added item
  comes back in the order it arrived. Upserts are `ON CONFLICT(key) DO UPDATE`,
  not `INSERT OR REPLACE`, so a rewritten record keeps its rowid (and its place).
- `readMany` is one `SELECT ... WHERE key IN (...)` per 500 keys (a bulk load
  asks for thousands, and old SQLite builds cap a statement at 999 parameters),
  and the result follows the order asked for; missing keys are dropped.
- `write` is one upsert; any SQLite failure is reported as
  `StorageWriteException(key)`, like the other backends.
- `writeMany` is `BEGIN IMMEDIATE` + one prepared upsert per entry + `COMMIT`,
  rolled back on any failure, and the error names the first entry. A test with a
  trigger that refuses one entry shows the others are not left behind.
- `close()` closes the connection. A file-backed store reopens on its next
  call; a store over a database handed in (`SqliteItemStore.database`, and so
  `inMemory`) refuses further calls instead of using a closed handle.
- Default rollback journal and `synchronous=FULL` (SQLite's defaults), so a
  committed write is fsynced. No WAL yet: there is one connection on one
  isolate, and WAL's win (concurrent readers/writers) does not exist here.
- `isDurable` is true.

Measured on this machine (temporary throwaway test, 10,000 records of ~340-byte
JSON, one file): `writeMany` 83 ms, `keys()` 32 ms, `readMany` 43 ms, one
`write` under 1 ms, file 3.9 MiB. In line with the option-B estimate; no isolate
needed yet.

## Tests

- `test/item_store_contract.dart` — the behaviour every durable backend shares
  (missing key, empty value, overwrite, remove, key order, bulk write and read
  order, 1,200-key read, `isDurable`), run for `MemoryItemStore` and for
  `SqliteItemStore.inMemory()` in `test/item_store_test.dart`.
- `test/sqlite_item_store_test.dart` — file-backed reopen, a note saved through
  `PersistentNoteStore` and read back by the next session's store over the same
  file, the file being named on first use only, bulk-write rollback, a refused
  single write, an unopenable path failing the first call rather than the
  constructor.
- `test/item_store_choice.dart` — the persistent suites' backend:
  `MemoryItemStore` by default, `SqliteItemStore.inMemory()` with
  `flutter test --dart-define=item_store=sqlite`. The 35 tests of
  `persistent_load_test`, `persistent_migration_test` and
  `persistent_concurrency_test` (import, write-back verification, migration,
  the lock election, fallback ownership) pass on both backends unchanged.
- `test/item_store_native_test.dart` — with a fake path provider: the native
  `defaultItemStore()` is a `SqliteItemStore`, it writes one
  `records.sqlite3` in the named directory, and the next session's store reads
  the record back.
- `flutter analyze`: only the 2 known `flutter/material.dart` deprecation infos.
- `flutter build web` still succeeds and the web store is unchanged.
- Full suite: 2,177 pass (1 skipped), plus one failure that is not from this
  work:
  `calendar_view_test.dart` "a drag that starts on a bar is still a range drag"
  fails identically on `main` (1cf2ee3) in a detached worktree.

The contract and sqlite tests were written first and run red (missing
`SqliteItemStore`), then the store was written; the sqlite-specific tests went
red again on the missing table-for-trigger setup before being fixed.

## SQLite from source: what works here and what is blocked

`sqlite3` 3.9.2 uses a Dart build hook. Its default fetches a prebuilt
`libsqlite3.so` from the package's GitHub releases — network beyond pub. That is
what `flutter test` did here; the file sits in
`apps/app/.dart_tool/hooks_runner/shared/sqlite3/build/download-0a658527/libsqlite3.so`.
So tests and the VM target work without any local C compilation.

The F-Droid-safe mode (`hooks: user_defines: sqlite3: source: source, path:
<sqlite3.c>`) needs an amalgamation that the pub package does not ship — its
`assets/` are `sqlite3.h` and `sqlite3_dart_wasm.h` only. Getting `sqlite3.c`
means a download from sqlite.org (network beyond pub) and vendoring it in the
repo. Per the brief I stopped there instead of working around it, so **source
mode is unverified**.

Per target:

- **Linux desktop**: `apps/app` has no `linux/` directory (the project is web
  only, `.metadata` lists web), and `flutter doctor` reports clang, CMake and
  ninja missing, so `flutter build linux` cannot run here; installing them needs
  root. `gcc` and the GTK 3 headers are present, so a source build would have a
  compiler, but the desktop target itself is not set up.
- **Android**: no `android/` directory, no Android SDK or NDK (`ANDROID_HOME`
  empty, `flutter doctor` cannot find an SDK), so neither an AAR route nor a
  source build can be tried here.
- The hook's source mode would also need a C toolchain for the *target* (NDK for
  Android); nothing about that was verifiable in this environment.

## Brief against the code

The brief describes `writeIfAbsent`. `ItemStore` has no such method: the seam is
`read`, `write`, `remove`, `keys`, `readMany` (default: one `read` per key),
`isDurable` and `writeMany`. Nothing was implemented for `writeIfAbsent`; if the
seam gains it, `INSERT OR IGNORE` plus `changes()` gives it in two lines.

## Not done

- Revisions get their own table (option B's second step, the actual hotspot).
- Deciding F-Droid sourcing: vendor `sqlite3.c` (about 9 MB) plus the
  `hooks.user_defines` block, or accept the prebuilt download.
- Closing the database on shutdown or when the app is detached (the OS closes
  the file today); WAL and `busy_timeout` if a second connection ever appears.
- An isolate for SQLite work, if a large import ever blocks the UI (83 ms for
  10,000 records says not yet).

## Review fixes (2026-12-03)

The review is `~/workspace/projects/davdart/docs/2026-12-03-sqlite-review.md`
(findings 1, 2, 3 and 9). Commits, on top of the five above:

```
45b320c storage: a sqlite store reopens, retries a failed open and waits for a lock
b59c571 docs: the third-party notices list sqlite3 and path_provider
```

### A closed or failed open is retried

`_opening` used to keep a completed future. `_openDatabase` cleared the field in
its `finally`, and for a store built from a fixed path (and for
`SqliteItemStore.database`) the whole body runs without an `await`, so the
`finally` ran before `_opening ??=` stored the future. The field then held a
finished open forever: a closed store handed out its closed database instead of
reopening, and a failed open was remembered as a failed future. That
contradicts "a failed open is retried by the next call" and "a file-backed
store reopens on its next call" in the sections above; both claims were only
true for the `located` constructor, which awaits.

Now only a *pending* open is cached. `_database` assigns the attempt, then
attaches `then`/`onError` that clear the field once it settles (guarded by
identity, so a later attempt is never cleared by an earlier one). The two new
tests in `test/sqlite_item_store_test.dart` failed before the change: "a closed
store reopens its file on the next call" (Bad state: this database has already
been closed) and "a failed open is retried by the next call" (the directory
appears between the two calls, as a mounted volume or a fixed permission would).

### Waiting for a second connection: a busy handler, not the pragma

The one-line fix is `PRAGMA busy_timeout = 5000` on open, and that is what was
tried first. Measured here, it does not hold the time it promises:

- `flutter test`, 5000 ms pragma, a second connection holding `BEGIN IMMEDIATE`:
  the write fails with `SQLITE_BUSY` after about 75 ms (holds of 50 ms are
  waited for, 80 ms is not).
- `dart run` on the same code: waits 431 ms for a 400 ms lock and succeeds.
- `dart --observe run`: fails after 72 ms, like the test run.
- The same library driven from C against a lock held by the `sqlite3` CLI:
  `SQLITE_BUSY` after 5013 ms, as asked.

So the library is fine and the VM is what changes the answer: SQLite's default
busy callback sleeps in C with one `nanosleep` per retry and no EINTR loop, and
the VM service's thread interrupts cut each sleep short, so the callback burns
its nominal budget in a fraction of the wall time. A debug app (`flutter run`)
has the VM service too, so the pragma would not keep the promise where it is
most likely to be needed.

The store therefore installs the busy handler itself: `count`, the number of
times SQLite has already retried this lock event, times a 20 ms retry interval,
against a 5000 ms budget; past that it returns `false` and SQLite's
`SQLITE_BUSY` surfaces as before (a write reports `StorageWriteException`, the
reads throw `SqliteException`). Dart's `sleep` is not cut short by those
interrupts, so the wait promised is the wait delivered, in a test and in an app.
The wait is spent on the calling isolate, which is where the C callback would
have spent it too.

The new test is "a write waits for another connection on the same file": a
second isolate opens the same file, takes the write lock with `BEGIN IMMEDIATE`
and an insert, holds it 400 ms, then commits; the store's `write` succeeds
after waiting at least 300 ms and `keys()` lists the three records in order.
Without the handler the write fails at once, so the test ran red first. A second
connection in the *same* isolate cannot be released by a timer while the store's
write blocks the event loop, which is why the holder is an isolate.

Still open: WAL (not needed with one connection on one isolate; it would help
only if several writers appear), and the failure path after the budget runs out
is untested because it costs five seconds.

### Notices

`THIRD_PARTY_NOTICES.md` is regenerated with `dart run tool/notices.dart` from
both lockfiles: 92 packages, every one with a licence file in the pub cache.
The new entries are sqlite3 3.9.2 (MIT, direct main), path_provider 2.1.6 and
its platform packages (BSD-3-Clause, one direct dev), and what the two pull in:
hooks, code_assets, record_use, native_toolchain_c, jni, jni_flutter, jni_util,
objective_c, platform, plugin_platform_interface, process, xdg_directories. The
diff also carries cli_util and coverage one patch up (the root lock was
regenerated; it is gitignored) and material_ui and petitparser, which the app's
lock already pinned but the committed notices predated.

The SQLite library is public domain and is not on pub.dev, so it is not in the
file. Neither is the prebuilt `libsqlite3.so` the build hook downloads from the
package's GitHub releases; that binary is redistributed as part of an app and
needs its own entry or a different source before a release is cut.
`apps/app/pubspec.lock` is gitignored, so the file reflects this machine's pins
and a regenerate needs a `dart pub get` first.

### Contract tests in the default run

Already true on this branch: `test/item_store_test.dart` and
`test/sqlite_item_store_test.dart` both run `runItemStoreContract` against
`SqliteItemStore.inMemory()`, so a plain `flutter test` with no `--dart-define`
covers the store's behaviour. Only the persistent suites still need
`--dart-define=item_store=sqlite` (they run on the memory store by default);
they pass on both backends.

### `source: system`

`sqlite3`'s hook can use a library the app already links instead of downloading
one: `hooks: user_defines: sqlite3: source: system`, with `name:` for the
library per platform (`winsqlite3` on Windows, `sqlite3` elsewhere, or a
framework path on iOS). It avoids the download and the C compile, which is the
F-Droid-shaped route the section above leaves unverified; the caveat is that
the version and compile options are then the platform's, not the pinned
package's, so the UPSERT and `PRAGMA` behaviour used here needs checking per
platform. Not tried here: it changes the build for every target.

### Checks

- `flutter analyze`: the 2 known `flutter/material.dart` deprecation infos only.
- `flutter test` on the three item-store suites plus `persistent_*.dart`: 90
  pass. With `--dart-define=item_store=sqlite` the persistent ones: 38 pass.
- Full suite: 2,180 pass, 1 skipped, and the known
  `calendar_view_test.dart` "a drag that starts on a bar is still a range drag"
  failure, the same as on `main` (1cf2ee3).
