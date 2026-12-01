# Storage review fixes: what was done, what was not (2026-12-01)

Branch `arch-storage`, worktree `~/bot-repos/davdart-arch-storage`, six commits
on top of the four the review read. Every finding below has its test in the
same commit as the fix (test written first and seen to fail unless noted).

`c1c95e2` is a prep commit, no behaviour change: the load, migration and
fallback logic of the note, task and event stores was identical in all three,
so it moved into `apps/app/lib/data/persistent_records.dart` (plus
`trimRevisions` and the revision JSON codec in `item_store.dart`). Every
finding below is therefore one code path and one test, not three.

## Fixed

**H1 — edits during migration were lost** (`4a8e499`). The migration is one
future that every read and write awaits, so no call can write the legacy blob
once it started, and the snapshot is taken before the first write (the final
completeness check also uses the snapshot, not the live uid list). Tests: an
edit, an added note and a delete during the import each survive a reload, with
the import still completing (`test/persistent_concurrency_test.dart`).

**H2 — concurrent first loads clobbered edits** (`800a9b6`). The load and the
import are one memoised future per store. Test: a slow first load parked after
its meta and key reads, a second startup call and an edit in between; the edit
survives and the record store has it.

**H3 — legacy blob won over existing records** (`ede4d62`). The meta record
now decides: present, the per-item store is the source and the blob is never
imported; absent, the blob is imported, with stale item records not in its
snapshot removed first, and it is deleted only after the write-back read
matches the written content byte for byte. A failed import removes the meta
record it may have written, so a half-imported store cannot hide the blob for
good. A damaged blob no longer hides the records, and a damaged legacy value is
still kept under `<key>.unreadable` (now written on first load rather than in
the constructor). Tests: stale blob after a migration, a zombie record from a
partial import, a read-back that differs (mangled store), a damaged blob with
records.

**M1 — durability on tab close** (`6a03c4e`). `PendingWrites` counts issued
writes; the IndexedDB store flushes them on `visibilitychange` (hidden) and
`pagehide`, and readwrite transactions ask for strict durability, falling back
to the default where the options dictionary is unknown. `PendingWrites` is
unit-tested (waits for both of two gated writes, ignores a failed write's
error). **Not verified:** the IndexedDB wiring itself — no browser here.

**M2 — IndexedDB unavailable meant no persistence** (`5f4b2a1`). The factory
is resolved on first use instead of in the constructor (which threw during
startup with storage blocked), and an open failure switches the store to
`KeyValueItemStore(defaultStorage())` for the session, with `_opening` cleared.
**Not reproduced in a test:** the failure paths only exist in
`item_store_web.dart`, which the VM test build does not compile; fixed from
unambiguous code reading, unverified in a browser. Known limitation: records
written during such a session live in localStorage and are invisible to a later
session where IndexedDB works (that session keeps to the records it can see),
so those edits are lost on such a later load. The alternative — retrying the
open per call — would interleave two backends inside one session.

**M3 — half-deleted Space** (`b928d5d`). `SpaceCatalog.remove` drops the Space
from the lists and saves before touching the record store, and clearing the
records is best effort, so a throwing item store can no longer abort the
removal or leave the Space listed while ignoring writes. Tests: removal with a
broken item store, neighbour selection, and that a reload does not bring the
Space back (`test/space_catalog_remove_test.dart`).

**L1** is covered by H3: the write-back check compares content, not existence.

## Skipped (noted, not fixed)

- **M4** (meta record rewritten on every revision/token change; two tabs last
  write win on meta). Not in the brief's list, and per-item revision records
  plus a token-only meta is its own change across the engine and both stores.
- **M5 / L2's performance side** (O(n) sequential transactions for load and
  import). Skipped as instructed; the shape is unchanged from the reviewed
  branch. The durable fix is `readAll`/`writeMany` on `ItemStore`.
- **L2 trimming at import**: revisions are still trimmed only on
  `addRevision`, so an oversized legacy revision list is stored once.
- **L3**: no `onversionchange`/`onclose` handler; harmless at version 1, the
  first schema bump will need it.
- **L4**: read failures still surface as raw DOMExceptions, and a synchronous
  `transaction()` throw is not wrapped in `StorageWriteException`.
- **L5** is only partly addressed: a record whose JSON does not parse, or that
  cannot be read, is skipped during load and left in place instead of making
  the store unloadable. A record that parses but decodes badly still throws
  from the store's `loadJson`.
- **L6**: the `as` casts on interop values are unchanged (dart2js only).
- **L7** is only partly addressed: the persistence logic is shared now, but the
  three stores still carry their own typed `toJson`/`loadJson` encoders, so a
  new `Stored*` field still has to be added in three places (the item encoders
  did collapse to one per store).

## Other things to know

- `test/app_test.dart` "edits survive a restart through storage, damaged data
  is ignored" asserted the old behaviour (a damaged blob left the store empty,
  so the space re-seeded 3 notes). It now expects the 4 records, which is the
  H3 rule: records win, the damaged blob is kept under `.unreadable`.
- `test/storage_write_failure_test.dart` now awaits a load before checking
  `.unreadable`, because the blob is read lazily.
- `test/gone_space_remove_test.dart` (two widget tests that load the app twice
  and timed out on `pumpAndSettle`) was a regression from H1, fixed in the
  follow-up commit "storage: let each caller wait for the load in its own
  zone". Cause: the load was memoised as one future, which the first caller
  owned; a later caller awaiting it resumed in that caller's zone, and inside
  `flutter_test`'s `runAsync` zone that means the real event loop, which a
  widget test's pump loop never turns. Every caller now waits through a
  completer of its own, and `test/persistent_concurrency_test.dart` has a
  widget test that fails without it.
