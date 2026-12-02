# Storage foundation: per-item IndexedDB + revision cap (2026-12-01)

Scope: P0b (plan item A2). Moves `PersistentNoteStore` off the single-JSON
localStorage blob onto per-item records, adds a revision cap, and records the
one-REPORT sync blocker. Steps 1-4 below are implemented; step 5 is documented
and deferred.

## Current shape

`PersistentNoteStore` / `PersistentTaskStore` / `PersistentEventStore`
(`apps/app/lib/data/persistent_*.dart`) each extend a `Memory*Store` (core
`lib/src/store.dart`, `task_store.dart`, `event_store.dart`) and override
`changed()` to call `writeOrThrow(storage, key, jsonEncode(toJson()))`
(`persistent_store.dart:25-27`). Consequences:

- One JSON string per store keyed in `KeyValueStorage` (localStorage on web,
  `BrowserStorage`): every note/task/event, its base copy, and all revisions.
- Every edit rewrites the whole blob; parse cost grows with item count (the
  ~9 s first pump at ~1,600 notes).
- Revisions are uncapped, so the blob grows without bound inside one ~5 MB
  origin quota shared by every workspace.
- `SpaceCatalog.sourceFor` wires each store to a `PrefixedStorage` scoped by
  Space id (`space_catalog.dart:618-628`); the legacy planning Space keeps
  unprefixed keys.

## Target shape

A new async per-item backend, `ItemStore` (`apps/app/lib/data/item_store.dart`):

```dart
abstract class ItemStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value); // throws StorageWriteException
  Future<void> remove(String key);
  Future<Iterable<String>> keys();
}
```

Implementations:

- Web: `IndexedDbItemStore` (`item_store_web.dart`) — one IndexedDB database
  `davdart`, object store `records`, one record per item keyed by uid, plus a
  small meta record. Isolated behind this thin file (not unit-tested here: no
  browser).
- Stub/native: `MemoryItemStore` (`item_store.dart`) and a `KeyValueItemStore`
  adapter so tests that pass a plain `MemoryStorage` keep round-tripping
  through the same storage.

Each `Persistent*Store` keeps its public `NoteStore`/`TaskStore`/`EventStore`
API (all methods already `Future`), but persists one record per uid
(`<key>/item/<uid>`) and one meta record (`<key>/meta`, sync token + capped
revisions) instead of one blob. The store still extends `Memory*Store` and
reuses `toJson()`/`loadJson()`: `toJson()` is written in shards, and load
reassembles one map and hands it to `loadJson()`.

Record granularity means a single edit writes one small record instead of the
whole store, and load parses only what is needed (per-item parse is a later
optimisation; the first win is write amplification).

## Migration

On first load, if the legacy single-JSON entry exists in `storage`
(localStorage) and the per-item store has no meta yet:

1. Parse the legacy JSON into memory (as today); a damaged blob is kept under
   `<key>.unreadable` and the store starts empty (unchanged).
2. Write the meta record and every item record into the `ItemStore`.
3. Read back the meta and item records; remove the legacy entry only after
   that read-back verifies the item count and meta parse.
4. If import fails at any point, keep the legacy entry and route all reads and
   writes through it (whole-blob, the current behaviour), so no data is lost.

The legacy `KeyValueStorage` is kept as a migration source and fallback; on
the web it is `BrowserStorage` (localStorage), in tests the same
`MemoryStorage`.

## Revision cap

`kRevisionCap = 20` (`item_store.dart`), per item. The merge engine stores the
loser of a conflict in history, so trimming drops only the oldest entries.
Applied in the persistent stores' `addRevision` via a new
`Memory*Store.trimRevisions(uid, cap)` helper (core), so the in-memory list and
the persisted meta record agree.

## Risks

- IndexedDB interop (`item_store_web.dart`) is written but not executed here
  (no browser/dev-server allowed). Marked unverified; the rest is unit-tested.
- Migration is one-way and deletes the legacy entry only after a verified
  read-back; a failed import keeps legacy as the source of truth.
- `SpaceCatalog` must thread the shared `ItemStore` through `sourceFor` while
  keeping the legacy `KeyValueStorage` for migration; record keys are prefixed
  by the full scoped key to stay unique across Spaces.
- The revision cap changes history depth shown in the UI (previously
  unbounded); 20 is a deliberate, small ceiling.

## Step 5 (one sync REPORT): deferred — blockers

Goal: one sync-collection REPORT per collection dispatching responses to
note/task/event handling by component, instead of three.

The server already answers a single `sync-collection` REPORT with every
component (`caldav.dart` `_syncGeneric`); `sync()`, `syncTasks()`,
`syncEvents()` send the identical body and each filters to one type. All three
engines share one `CalDavClient` in `SpaceNoteSource.connect`, so one REPORT
is possible at the client level.

Blocking it:

- Each engine (`SyncEngine`, `TaskSyncEngine`, `EventSyncEngine`) owns its own
  `_pull` loop: sync-token handling (including `SyncTokenInvalid` retry),
  full-listing vs token deletion detection, unparsable-href bookkeeping, and
  `_applyRemote`, all coupled to one `client.syncX()` call and one store.
  Dispatching one multi-component response requires splitting each `_pull`
  into a shared fetch and a per-component apply, and re-deriving per-component
  deletion state from one shared token/response — a coordinated change across
  three engines.
- `SpaceNoteSource.sync` / `syncTasks` / `syncEvents` are separate public
  entry points; `AppState.sync()` sequences them with independent error
  isolation and user-facing messages (`app_state.dart:2954-3040`). A single
  REPORT needs a new combined entry point that keeps per-component failure
  isolation while issuing one request.

Net: doable but it touches `caldav.dart`, all three engines, `note_source.dart`
and `app_state.dart` plus new tests — wide enough that it is left for its own
change after this foundation lands.
