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

# Second review (2026-12-01): what was done

Seven commits on top of `6116a85`, the head the second review read, in the
order it asked for. Each finding has its test in the same commit, written and
seen to fail first. The engine is still `apps/app/lib/data/persistent_records.dart`
("PR"); `ItemStore` gained one capability per finding that needed it
(`isDurable`, `writeIfAbsent`, `writeMany`), so the three stores and the web
backend share each rule once.

## Fixed

**H1 — migrating into the localStorage fallback orphaned the data**
(`1059056`). `ItemStore.isDurable` is false for the fallback (both the open
failure and the constructor failure) and true for IndexedDB until an open
attempt fails. With a non-durable backend PR does not migrate, does not write
records and does not delete the blob: the blob stays the source, as before
per-item records, so a later session in which IndexedDB works imports it and
sees every edit made meanwhile. Test: a note loads from the blob, nothing is
imported into the fallback, an edit lands in the blob and a later durable
store reads it (`test/persistent_migration_test.dart`). Still true and
noted here: a session in which IndexedDB works cannot see fallback records
from an earlier session, so a *fresh* store created during a fallback session
(no blob at all) keeps that limitation — nothing was deleted, but those edits
are only visible to fallback sessions.

**M1 — two tabs importing at once** (`2a160c7`). The loading tab claims
`<prefix>/import` with one atomic write (`writeIfAbsent`: the check and the
write in one IndexedDB transaction). A tab that
loses the claim waits for the winner's meta record and then loads its records,
so it never writes a stale snapshot, never rewrites the meta and never runs
the stale-record cleanup. A claim whose timestamp is over 60 s old is treated
as left by a killed tab and dropped, and the claim is removed when the import
settles either way. If the winner does not finish within about 2 s the loser
stays on the blob, which nothing deletes. Tests: one import for two tabs
(the item write happens once) and a record the winner added mid-import
survives a reload (`test/persistent_concurrency_test.dart`). **Superseded in
the third round** (`8703208`): the winner does finish and does delete the blob,
so the loser now fails the load and retries instead of settling on it.

**M2 — no meta marker for a local-only store** (`8fe647f`). The first record
write also writes the meta record (and so does the import and `writeMeta`), so
a store holding records always carries the marker and any blob that turns up
is stale and ignored. Tests: `put` on an empty store leaves a meta record and
an old tab's blob written afterwards is not imported
(`test/persistent_migration_test.dart`). Two existing tests changed with it:
"records from a partial import are dropped" and "a damaged legacy blob does
not hide the records" now remove the marker by hand to recreate the upgrade
state they describe (records written by a build without it), and
`app_test`'s "edits survive a restart" now expects a stale damaged blob to be
ignored rather than copied to `.unreadable`, because with a marker the blob is
never read.

**M3 — a load error or a misshapen record bricked the store** (`bd5cf78`). The
load error is no longer cached: waiters fail with it exactly once and the next
call starts a fresh load. PR validates every record through the store's item
decoder (`decodeItem`), so a record that parses but cannot be decoded is
skipped and left in place like one that does not parse. Tests: a flaky key
listing fails the first load and the second succeeds, two waiters both get the
error, a misshapen record is skipped and left, an unparseable record does not
stop the ones after it (`test/persistent_load_test.dart`). **The blob is not
consumed before it is used, but that alone did not make a retry import it:**
`_loadLegacy` still cleared `_legacyRaw` on success, so a load that failed
after that point (a refused claim write, a failed poll read) retried into the
"no blob" path and replaced memory with the records the failed import never
wrote. Fixed in the third round: the blob is kept until a load settles
(`b844fe7`).

**M4 — strict durability everywhere, and a flush that did nothing**
(`48b37a0`). `ItemStore.writeMany` commits the whole import in one transaction
that asks for `relaxed` durability (its result is read back and verified
anyway); single user edits keep `strict`, and the transaction order is still
the entry order. The `visibilitychange`/`pagehide` listener is gone: the
browser does not wait for it, so it promised durability it could not deliver.
`PendingWrites` and `flush()` stay, documented as best effort. Test: the
import issues one bulk write with both records in order and the meta record on
its own after it; the default `writeMany` stores entries in order
(`test/persistent_migration_test.dart`). Untested here: that IndexedDB accepts
the relaxed option (web-only code).

**M5 — Space removal could leave or resurrect records** (`2226193`). The
removal repeats: a pass that removed something is followed by another, and if
keys are still there after four passes it throws, so the id stays pending
rather than being forgotten. Ids are kept in a persisted set
(`davdart.recordcleanup.v1`) written *before* the records are touched and
cleared only after a pass finds nothing; a later session retries the pending
ids that are not live Spaces, and a Space that gets its id back (a sign-in
finding its collection again, `addOnServer`, or Planning re-created for an old
install) clears its prefix before its stores exist. Tests: a record that lands
during the removal goes too, records a broken store could not delete are
cleared by the next session, and a re-created Space does not pick up its old
records (`test/space_catalog_remove_test.dart`). Not fixed: a blind sweep of
every prefix without a live Space at startup, which the review suggested as an
alternative - it can delete a Space another tab has just created, so only ids
this device removed are swept.

**L1 / L2** (`24f711e`). A connection now closes itself on `versionchange`
(so it never blocks another tab's upgrade) and is dropped on `close`, so the
next call reopens instead of failing every transaction; a synchronous
`transaction()` failure (closed connection) is wrapped in
`StorageWriteException` for writes. Not added: a timeout for an open that is
blocked forever (L1's third part), and read failures still surface as raw
DOMExceptions (L4 of the first review).

## Skipped (noted, not fixed)

- **L3** (a blob left behind by a crash is never deleted once the meta exists):
  deleting it blindly is the opposite of data safety, and the marker now makes
  it harmless. A crash after the meta write still leaves it forever.
- **L4** (two tabs in steady state: the meta record and any `put` are still
  last-write-wins, and nothing tells another tab about a change). Unchanged,
  as the review says; it needs a change-notification channel, not a fix.
- **L5**: trimming at import, `onclose` on a request level, interop `as` casts
  for dart2wasm, and the three per-store encoders are unchanged.

## Unverified

- Everything in `item_store_web.dart`: the fallback flag, the atomic
  `writeIfAbsent` transaction, the relaxed bulk transaction, and the
  connection handlers. No browser here, and the VM test build does not compile
  the file; `flutter analyze` is clean. All of it is covered in the VM only
  through the `ItemStore` interface with fakes.
- The two-tab tests use two store instances over one in-memory backend, so
  they show the rules, not real IndexedDB transaction ordering.

## Tests

Full suite, `cd apps/app && flutter test -j 1`: 2015 pass, 1 skipped, 2 fail —
`events_ui_test` "the repeat picker sets weekly days, at once" and
`date_picker_test` "the calendar moves by exact days with h/j/k/l". Both fail
at `6116a85` in a clean worktree of that commit as well, so they are
pre-existing and unrelated to this branch.
