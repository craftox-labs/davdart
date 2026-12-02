# Storage status and the shell notice (review 3, M3)

Branch `notsaved`. One standing notice while the open Space's persistent store
cannot save this session; no storage rule changed, the load only reports its
outcome.

## What changed

- `data/storage_status.dart` (new): `StorageStatus { ok, unavailable,
  readOnlyWaiting }` and `StorageStatusSource`, the interface the three
  persistent stores now implement.
- `data/persistent_records.dart`: `_readOnlyWaiting` is set at the one place
  the tab gives up on the import lock (`_loadAndMigrate`, the `!imported`
  branch, `:272`), and `storageStatus` reports the outcome:
  read-only after a timeout is `readOnlyWaiting` ("another tab is upgrading");
  read-only because the platform has no lock across tabs is `unavailable`
  ("changes will not be saved"), which is also what every write does there.
- `data/persistent_store.dart`, `persistent_task_store.dart`,
  `persistent_event_store.dart`: `storageStatus` forwarded from the engine.
- `state/app_state.dart`: `storageStatus` takes the worst of the open Space's
  note, task and event stores, so a Space without notes still reports through
  its tasks and events. Only a `SpaceNoteSource` can report; anything else is
  `ok`.
- `ui/notice_bar.dart` (new): `NoticeBar`, one tinted strip (dangerTint fill,
  `t.error` text, `triangleAlert` icon, role spacing tokens), and
  `storageNotice(status)` for its wording. No banner existed in `lib/ui`
  before this (the nearest, `EmptyState`, is for a whole pane), so this is the
  shared notice component; a second standing message belongs here too.
- `ui/app.dart`: `Shell._layout` wraps the panel content in a `Column` with the
  bar above everything when the status is not `ok`, so it is shell-level, not
  per page, and stays while the condition does.

## Decision: a blob fallback is not reported

A session-only backend (`ItemStore.isDurable == false`) that still holds the
legacy whole-store blob keeps saving into it, and a later durable session
imports that blob, so its edits do land. Only the fallback that found nothing
to write back (`!_legacyFallback`) loses edits, which is exactly the M3 case:
an install that already migrated, IndexedDB blocked, records unreadable, empty
store over a localStorage marker. The notice therefore keys on
`!isDurable && !_legacyFallback`; a blanket `!isDurable` warning would have told
users their changes were lost while they were being kept.

The read-only case has no such nuance: `_refuseIfReadOnly` fails every write,
so "changes will not be saved" is true, even though the blob it shows is intact.

## Verification

`flutter analyze` (apps/app): 0 errors, 0 warnings; the two pre-existing
`deprecated_member_use` infos in `test/dialog_layout_test.dart` and
`test/stat_tiles_test.dart`. `design_rules_test`: green, no allowlist entry
added or changed (the new UI file uses role spacing tokens, `dangerTint`,
`t.error` and token type styles only).

Tests run (`flutter test -j 1`, not the full suite): `storage_status_test` (5 VM
flag tests with `item_store_fakes.dart`, plus the widget test that the notice
shows and hides), `design_rules_test`, `persistent_load_test`,
`persistent_migration_test`, `persistent_concurrency_test`,
`storage_write_failure_test`, `persistent_revision_cap_test`, `app_test`,
`boot_matrix_test`, `state_sync_space_switch_test`,
`triage_note_save_persist_test`, `tasks_state_test`, `events_state_test` — all
pass. A throwaway test pumped the notice at 320x480, 360x640 and 1280x900 with
no exception or overflow; it is not committed.

Unverified: nothing here has been seen in a browser. Which real IndexedDB
failure lands in `_fallback` (and so reaches `unavailable`) is inferred from
`item_store_web.dart`; the blocked-open path uses a fake (`BlockedOpenItemStore`
in `item_store_fakes.dart`) that flips `isDurable` on the first call, the order
the web store follows.

## Not done

- No `davdart.migrated.v1` marker (the other half of the M3 proposal): refusing
  writes when a durable store should exist is a storage rule change, outside
  this brief.
- The notice is a status line, not a fix: a read-only session still shows the
  blob and refuses edits.
