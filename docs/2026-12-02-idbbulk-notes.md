# Bulk reads in the item store: what was done (2026-12-02)

Branch `idbbulk`, worktree `~/bot-repos/davdart-idbbulk`. Two commits. The
finding: an import of 1,600 legacy notes wrote every record in under 5 s, but
the meta record only appeared about 125 s later, and the next cold start paid
the same cost again, because `_loadRecords` and the `_migrate` write-back check
each called `items.read` once per record, one IndexedDB transaction each.

## The change

`ItemStore.readMany(Iterable<String> keys)` returns only the keys that exist,
and a key whose stored value is empty is still found. A read that fails throws,
as `read` does; a missing key is simply absent, so the load's "skip what is not
there" rule is unchanged and its "a failing backend fails the load" rule too.
The abstract class carries the default (one `read` per key) so nothing has to
implement it.

Overrides: `KeyValueItemStore` reads its storage per key (memory/localStorage,
no transactions to save); `GuardedItemStore` delegates, since only writes are
guarded there; `IndexedDbItemStore` opens one readonly transaction, issues
every `get` up front and awaits them together, honouring the existing
`_openOrNull`/fallback path, so a blocked backend still reads from the
fallback store.

`PersistentRecords` uses it in both places: `_loadRecords` lists the item keys
and reads them in one call (then keeps its per-record parse/decode skip), and
`_migrate` compares every written record against one bulk read, still throwing
on any mismatch or missing record, still before the meta record goes in. The
meta record's own write-back read stays a single `read`.

## Design note: `extends`, not `implements`

Dart has no default interface members: a class that `implements` an interface
must implement every member, including concrete ones. So `ItemStore` had to
become a base class for the default to be free, and the ten implementers (three
in `lib`, seven in `test`) now say `extends ItemStore`. Classes that already
extend another class are unaffected, as `MemoryItemStore extends
KeyValueItemStore` shows.

## Tests

`test/item_store_test.dart` (new): found keys only, empty input, the default
being its per-key reads, a failing read failing the bulk read, the guarded
store delegating in one call, the mangling fake mangling the bulk read, and
the key-value store.

`test/persistent_load_test.dart`: a load of three records makes one bulk read
and one single read (the meta), not four reads; a load whose bulk read fails
throws and the next call retries successfully.

`test/persistent_migration_test.dart`: the import verifies in one bulk read of
every record, and one record that reads back changed still fails the import
(blob kept, no meta marker). The existing "read-back differs" test now runs
through the bulk path because `MangledItemStore` mangles `readMany` too.
`ParkingItemStore.readMany` still enters each key, so the concurrency tests
that park and mangle a single record's write-back read keep working unchanged.

## Verified / not verified

- `flutter test` on the five touched test files: 47 pass.
- `flutter analyze`: clean (two pre-existing `material.dart` deprecation infos
  in unrelated tests).
- `flutter build web`: builds (`build/web`), which is the only compile check
  this machine can make for `item_store_web.dart`.
- **Not verified:** the IndexedDB bulk read itself. No browser here, the VM
  test build does not compile `item_store_web.dart`, and the 125 s figure is
  from the headless Chromium run in the finding, not from this branch. Not
  checked either: whether issuing 1,600 `get` requests in one transaction is
  the fastest shape (a cursor was the alternative), and the real end-to-end
  timing on a 1,600-note store.
- Pre-existing and untouched: read failures still surface as raw
  DOMExceptions (L4 of the storage review), and the whole-store load still
  reads the key list before the records, which is one more transaction.
