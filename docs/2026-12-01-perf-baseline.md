# Performance baseline (2026-12-01)

The numbers the budgets in
[2026-11-30-architecture-multi-org.md](2026-11-30-architecture-multi-org.md)
(Update 9) are measured against: tab switch under 100 ms, Home first paint
under 300 ms, cold start to a usable Home under 2 s at ~1,600 notes.

**These are VM numbers, not browser numbers.** They come from the Flutter test
VM (`flutter test`, Dart 3.14.0, JIT) on tm-serve: headless Arch Linux,
x86-64, Intel i5-8350U, 8 threads, 23 GB RAM. Nothing is laid out or painted,
so the widget build and the frame parts of a tab switch and of Home's first
paint are missing; what is measured is the state work in front of them and the
storage parse in front of that. A browser on a phone will be slower, so these
are a floor, not the number a user sees.

## How to run

```
cd apps/app && flutter test --run-skipped test/perf
```

`apps/app/test/perf/perf_baseline_test.dart` is opt-in: the `perf` tag is
skipped by `apps/app/dart_test.yaml`, so the normal suite runs every other
test as before and this one only with `--run-skipped`. It prints one table to
the test output. Five cold runs, each step's median is reported.

## The data

One synthetic Space, built in the test with a fixed seed (`Random(11)`), all
times around 2026-12-01:

- 1,600 notes: one Projects container with 12 projects and 24 project areas,
  23 loose folders and three levels of nesting below them; 1,540 content notes
  (status words inside and outside the fixed set, `status-*` tags, priorities,
  tags, bodies of four paragraphs, some assigned to another person).
- 240 comment notes on notes, and 40 inbox notes (30 open for tm, 10 closed,
  all four reasons), both written the way the app writes them.
- 500 tasks (a third filed under a note, board statuses, priorities, due dates
  past, this week and none, done this week) and 350 events (half with a
  `TZID`, a quarter under a note).
- 150 revisions, as a merge keeps them.

Saved as the app saves it, one string per store: notes and revisions
2,414 KiB, tasks 428 KiB, events 291 KiB (3.1 MiB in all). `ItemService` reads
the same items over an in-memory CalDAV collection (`test/support/fake_caldav`),
never the network.

## Results

Median of 5 runs, milliseconds:

| step | median | min | max | what it includes |
|---|---:|---:|---:|---|
| store open: notes + tasks + events | 201.2 | 199.6 | 306.6 | `jsonDecode` of the three saved strings, `parseNote`/`parseTask`/`parseEvent` for all 2,730 records, `PersistentNoteStore`/`TaskStore`/`EventStore` |
| `AppState.load` (first pump) | 13.5 | 8.6 | 45.6 | `Space.notes()` over the store, `_setNotes` (trees, views, thread stubs), tasks and events, tabs and scope restore |
| cold start (stores + `AppState.load`) | 216.5 | 210.7 | 363.5 | the two rows above, as a launch does them |
| Home data | 20.2 | 17.7 | 48.8 | what `HomePage` reads on a rebuild: the four tiles, the loose task/note/event lists, the inbox card |
| tab switch (state work) | 7.0 | 6.0 | 22.1 | `activateTab` to another project tab (scope move, prefs write, notify) plus the project page's lists: `openTasks`, `notesInScope`, `scopedTasks`, `scopedEvents`, `inboxOfProject`, its stats and counts |
| store save after one edit | 199.9 | 177.6 | 202.2 | one `put` through `PersistentNoteStore`: the whole store serialized again and written |
| `ItemService.list` (500) | 242.2 | 205.4 | 385.2 | three REPORTs over the fake collection, parsing all 2,730 resources, filter, sort, 500 rows |
| `ItemService.list(under: a project)` | 225.1 | 216.4 | 230.6 | the same read plus a tree over every item to find one project's subtree |

(The medians are from one run; three more on the same machine moved them by
up to a third, all in the same direction, when the box was busy — it is a
shared server. Within a run the min/max spread is JIT warm-up and GC. Compare
like with like: same machine, idle, three runs.)

## Against the budgets

- **Tab switch under 100 ms: 7 ms** of state work, warm. 93 ms of the budget
  is left for the widget build and the frame, which are not measured here.
  A switch right after a sync also pays for rebuilding `ProjectIndex`
  (`_setNotes` drops the caches), about 2 ms at 2,000 items per
  [2026-11-25-load-test.md](2026-11-25-load-test.md).
- **Home first paint under 300 ms: 20 ms** of data. The layout and paint of
  the Home page (tiles, five cards, a 30-row inbox and lists over 1,600 notes,
  500 tasks and 350 events) are not in this number, so
  the budget is neither proven nor spent; the data half is cheap.
- **Cold start under 2 s: 217 ms** on the VM at 1,600 notes. The figure tm
  reported today (~9 s) is in a browser and is not reproduced here: the parse
  is 201 ms of it, so the rest is the browser's own storage read, the widget
  build and the first frame. This row says the parse is not the blocker, not
  that launch is fast.
- **"No UI-thread task over 16 ms during sync"** (the same update) is not
  measured: the benchmark is offline and its steps are asynchronous but
  single-isolate, so it cannot say which of these would block a frame. The two
  rows over 16 ms are candidates: `store open`, `store save` and both
  `ItemService.list` rows.

## Where the time goes

**The store, not the state.** Opening 3.1 MiB of saved text costs 201 ms, and
saving after one edit costs 200 ms, because `PersistentNoteStore.changed()`
writes the whole store as one JSON string on every change. That is the storage
finding in Update 10 confirmed at this size: a synced edit that flushes costs
a fifth of a second on this machine before anything is drawn, and the phone
browser will be slower. Parsing is about 74 µs per record: `jsonDecode` plus
an ICS parse of every note (both copies), task and event.

**`ItemService` has no cache**, as in the 2026-11-25 load test: every `list()`
reads and parses all 2,730 resources (242 ms, 225 ms for a scoped list), so
two lists in a row pay twice. That is the P1 "one REPORT per collection" work.

**AppState after the store is in memory is cheap**: 14 ms to build the trees,
the project index and everything Home reads, 7 ms to move scope to another
project and compute its page. Home's 20 ms is mostly the open-task list, which
Home asks for three times (the tile, the overdue tile and the loose filter),
each a scan and sort of all 500 tasks, and one scan of all 1,880 notes to
find the Personal container.

## Not measured

Frames, layout and paint (no browser); sync (`_pull`/`_push`, the 16 ms rule);
browser localStorage reads and writes; a phone's slower CPU; the first-pump
widget build itself. `tool/load_test.dart` still covers the core paths alone
(parsing, sync pulls and merges) for the CLI and for `ItemService`.
