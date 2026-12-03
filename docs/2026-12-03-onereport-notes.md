# One sync REPORT per collection: notes (2026-12-03)

Implemented on `onereport`. One `sync-collection` REPORT is fetched and parsed
into notes, tasks and events by `CalDavClient.syncAll`; the three engines now
have a separate `applyFetched` / `applyFetchedAndPush` step, and
`SpaceNoteSource.syncAll` dispatches one response to the three stores.

## Behaviour that was uncertain, and what was chosen

- **When one request is safe.** The combined path runs only when the note,
  task and event clients are the same object and every requested component
  holds the same non-empty sync token. Different tokens mean the stores may
  have different server baselines, so the source falls back to today's
  separate `sync()` / `syncTasks()` / `syncEvents()` calls; this is counted in
  `apps/app/test/one_report_sync_test.dart`.
- **Initial sync.** A null or empty token is treated as "not safe to share":
  the first sync still sends three requests. All three would be doing a full
  listing with independent deletion detection against their own local bases,
  and an initial full listing has no shared token to anchor the three stores.
  This is the largest deviation from "one per pass" and is deliberate.
- **Stored tokens.** No new token format was added. The three stores keep
  their existing per-component tokens. The shared request uses their common
  value; each applier then writes the response token to its own store exactly
  as the old single-component fetch did. When the tokens diverge, no shared
  token is derived — the code falls back rather than guessing an oldest token.
- **`SyncTokenInvalid`.** The combined path retries once with no token, then
  dispatches the retry's full-listing response to all three components. A
  second rejection is returned as a failure. The legacy methods keep their
  existing one-retry behaviour.
- **Fetch failure.** One request means one transport failure for all three
  components. The source returns the same error object for every requested
  component, so the notes message becomes `Sync failed: …` and task/event
  messages get their `Tasks:` / `Events:` prefixes. In the old code a failed
  request affected only the component that sent it. There is no way to
  attribute a shared request failure to one component; this was not changed
  into a silent per-component retry.
- **Apply and push failure.** Each component is caught separately after the
  shared fetch. If its apply throws, its token is not advanced and the other
  components still apply and push. If its push throws, the token has already
  been written, which matches the old `_pull`-then-`_push` order.
- **Deletions.** A shared response carries one set of deleted hrefs; each
  typed result keeps that set and each engine still matches it against its own
  base/local hrefs. In full-listing mode each engine builds its `present` set
  from its own changed and unreadable hrefs. A resource unreadable by tasks
  but readable by notes therefore protects the local note but not the local
  task, as before.
- **Unreadable resources.** Each component parser reports its own malformed
  resource through `onResourceError` and the existing
  `<href>: cannot be read, left as is` message. One resource malformed for two
  component types would produce two reports, as it did with three requests.
- **Component flags.** Only the components requested by `syncPass` are
  applied. A source with notes disabled still uses the shared REPORT when its
  remaining tokens agree, but does not write into the notes store.
- **Space switches.** The combined source applies all three components before
  `syncPass` reaches its first stale check; the old code checked for a Space
  switch between components. A switch during the shared fetch can still
  mutate the old Space's stores before the pass is abandoned. No behaviour
  change was made here because the session already drops the results.
- **Request counts in existing tests.** Tests that inject a failure by
  counting sync requests still pass because the initial sync uses the legacy
  path and later passes use the combined path; their assertions were not
  changed.

## Verification

- `dart test -j 1`: 480 tests pass, including the new `test/onereport_test.dart`.
- `flutter test` in `apps/app`: 2213 tests pass, including
  `test/one_report_sync_test.dart` and the untouched sync suites.
- `dart analyze`: no issues. `flutter analyze`: only the two known
  `deprecated_member_use` infos in `test/dialog_layout_test.dart` and
  `test/stat_tiles_test.dart`.
- Fakes only: no real server, network call, browser or dev-server check.
