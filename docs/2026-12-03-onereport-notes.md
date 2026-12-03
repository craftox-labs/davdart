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
  dispatches the retry's full-listing response to the requested components. A
  second rejection, or a transport failure on the retry, is caught with the
  first request's failure and returned to every requested component with the
  same messages as any other fetch failure. The legacy methods keep their
  existing one-retry behaviour.
- **Fetch failure.** One request means one transport failure for the requested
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
- **Component flags.** Only the components requested by `syncPass` are parsed
  and applied. A source with notes disabled still uses the shared REPORT when
  its remaining tokens agree, but the notes parser never runs, so a disabled
  type produces no resource error and no `get(href)` fallback. A single
  requested type uses the legacy single-component method.
- **Space switches.** The combined source applies the requested components
  before `syncPass` reaches its first stale check; the old code checked for a
  Space switch between components. A switch during the shared fetch can still
  mutate the old Space's stores before the pass is abandoned. The session drops
  the results, and `syncPass` now clears `syncing` in a `finally` so a stale or
  failed pass cannot strand the UI on "Syncing…".
- **Request counts in existing tests.** Tests that inject a failure by
  counting sync requests still pass because the initial sync uses the legacy
  path and later passes use the combined path; their assertions were not
  changed.

## Remaining deviations

- Initial and null-token passes still send one request per requested component.
  The combined REPORT runs only when the requested stores share one client and
  one non-empty token.
- Diverged tokens fall back to separate requests; no oldest common token is
  derived.
- A shared fetch failure is returned for every requested component, where the
  old code could fail only the component whose own request failed.
- One resource malformed for two requested types still reports one error per
  type, as it did with three requests; a disabled type reports none.
- A Space switch during the shared fetch can still write to the old Space's
  stores before the first stale check. The session drops the loaded results,
  but those store writes are not rolled back.
- `syncPass` now clears `syncing` on stale returns as well as on success and
  failure; the old code left it set after an abandoned pass.

## Verification

- `dart test -j 1`: 483 tests pass, including the new `test/onereport_test.dart`.
- `flutter test` in `apps/app`: 2225 tests pass, including
  `test/one_report_sync_test.dart` and the untouched sync suites.
- `dart analyze`: no issues. `flutter analyze`: only the two known
  `deprecated_member_use` infos in `test/dialog_layout_test.dart` and
  `test/stat_tiles_test.dart`.
- Fakes only: no real server, network call, browser or dev-server check.
