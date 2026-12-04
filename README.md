<p align="left"><img src="assets/logo/davdart.svg" alt="davdart" width="96"></p>

# davdart

Notes, tasks and events over CalDAV, local-first with sync. Notes are stored as iCalendar `VJOURNAL` resources, tasks as `VTODO` and events as `VEVENT`, so any CalDAV server (for example Radicale) holds them and any client can read them. The app is Flutter with forui; the core is a UI-free Dart library.

<p align="center"><img src="assets/screenshots/home.png" alt="davdart Home: counts, inbox, personal tasks and calendar, with a task open in the side panel"></p>

<p align="center"><img src="assets/screenshots/board.png" alt="A project board with status columns and item cards"></p>

<table align="center">
<tr>
<td><img src="assets/screenshots/calendar-month.png" alt="Month calendar with the day's events and tasks" width="420"></td>
<td><img src="assets/screenshots/calendar-week.png" alt="Week calendar with timed events" width="420"></td>
</tr>
<tr>
<td><img src="assets/screenshots/palette.png" alt="Command palette with this-item actions and recent items" width="420"></td>
<td><img src="assets/screenshots/inbox.png" alt="Inbox panel with captured thoughts" width="420"></td>
</tr>
<tr>
<td><img src="assets/screenshots/settings.png" alt="Settings, including Vim keys and Vim editing" width="420"></td>
<td><img src="assets/screenshots/home-light.png" alt="Home in the light theme" width="420"></td>
</tr>
</table>

On a phone the same Space is a top bar, a side menu and a bottom bar:

<p align="center">
<img src="assets/screenshots/phone-home.png" alt="Phone Home" width="180">
<img src="assets/screenshots/phone-board.png" alt="Phone project board as status accordions" width="180">
<img src="assets/screenshots/phone-task.png" alt="Phone task page" width="180">
<img src="assets/screenshots/phone-calendar.png" alt="Phone calendar" width="180">
</p>

<p align="center"><sub>Demo content only. Work in progress: the layout is still changing.</sub></p>

Status: v0, in development. APIs, note formats and the UI will still change.

## What works today

- A UI-free Dart core: notes, tasks, events, plan items, folders, saved views, a CalDAV client and sync engines for each type.
- A Flutter web app (built on forui 0.28.0): an icon rail driven by a section registry (Home, Notes, Tasks, Calendar, and Projects once a Space has projects, plus Search, Spaces, Account and Settings); a tab strip; a page header row under it (the Space name on Home, the project name on a project); a full-page item view with in-place editing; board and list views; a Home dashboard (counts, projects, personal tasks, personal calendar, recently modified, and a capture box); a project page with Overview, Board, Notes and Calendar views; Notes as a List or Tree; a token-driven theme with shared components (switchers, cards, count badges, empty states) and an optional mirrored layout.
- Inbox and collaboration: quick capture, an Inbox for unsorted and assigned items with filing actions, comments on items, creator and assignee on tasks and events (assigning creates an inbox item for the assignee), `@` mentions, and an unseen dot on items others changed. Edits made by the CLI or an agent go through the same core services.
- Motion and keys: subtle list, board and panel transitions that follow the reduced-motion setting, a command palette with Recent items and per-item actions, and `j`/`k` plus Enter in menus.
- Projects: a Projects container folder whose child folders are projects, with a Personal side for everything outside a project. Move dialogs, project actions and the Home Projects card work on that structure.
- A small board server that serves the app and proxies CalDAV to the upstream server.
- A CLI for listing, creating, moving and exporting notes, with a board view that matches the app's.
- An MCP server (`bin/davdart_mcp.dart`) over the same core services as the CLI, so agents can read and organise a Space (status, priority, rank, folders) without the app.

## Spaces

A Space is a CalDAV collection or a local-only store. Folders and saved views sync as ordinary notes.

Spaces are component-aware. A collection is listed when it holds `VJOURNAL`, `VTODO` or `VEVENT`. One that advertises `VJOURNAL` is a project Space: notes, tasks and events are all available. A collection that does not, such as a calendar made by Fossify Calendar or another `VEVENT`/`VTODO`-only client, shows only the types it advertises or already holds, with no note actions; sync skips the types a collection does not support. The app never creates server collections; new Spaces are local. Removing a Space never deletes server data.

Spaces are discovered at sign-in or with Account > Refresh spaces; collections added on the server later do not appear until you refresh. A fresh install has no Space and starts with a create-a-Space screen.

### Paired workspaces (CLI and MCP)

A server workspace can be a pair: a journal collection holding VJOURNAL notes, folders, comments, inbox items and activity, plus `<name>-cal` holding VTODO tasks and VEVENT events. The journal carries `{urn:davdart}calendar` with the calendar's name. The CLI and MCP read that property once when they start (or when a `collection` argument selects a workspace) and cache it for the run; `--collection NAME` and the MCP `collection` parameter always name the journal, never the calendar. A collection without the property is a legacy single collection and behaves as before, with all three kinds in one place. Parent links are UIDs, so a task in the calendar can sit under a note in the journal. `<name>-cal` is the display name, not the collection id (ids are random); rename changes only the journal's display name and leaves the calendar's name as it was.

`collections create NAME` creates the pair, writes the pairing and rolls back on failure. `collections create NAME --components VJOURNAL,VTODO` (MCP: `components: ["VJOURNAL", "VTODO"]`) instead creates one legacy collection with those components. `collections list` shows the workspace once (its calendar is folded in); `collections rename` changes the journal's display name; `collections delete NAME --confirm NAME` backs up and deletes both halves. Rename and delete refuse a calendar href claimed by a journal: address the journal instead. `ItemService(client, calendarClient: ...)` gives library callers the same routing.

## Layout

- Desktop (880 px and wider): icon rail, a left panel listing notes, tasks or events for the rail section, and tabs in the main area. Items open in a peek pane or a main tab, depending on the open setting. Right-click menus and drag to move work in the tree, boards and Spaces.
- Narrow and mobile: a top bar that shows the page title (the Space name while the menu is open), a side menu that mirrors the desktop rail and panel, a bottom bar, and a grid of open items. Items always open full screen. Swipe right completes a task, with undo; long press opens actions. Open items have an edit/preview toggle and a top-sliding actions sheet, and edits autosave.
- Between 440 and 880 px the board turns into status accordions below 600 px, and Home's calendar collapses to a one-line day stepper.

## Keyboard

- Ctrl/Cmd+K opens a command palette that runs any action and searches the open Space.
- Vim-style navigation across the rail, panels and main pane, a help overlay (`?`) and global chords. Settings > Keyboard turns Vim keys off.
- An optional modal Vim editor (Normal, Insert, Visual) in the body and description fields of notes, tasks and events, and in inline text. It is off on touch devices.

## Dates and timezones

All-day events and date-only due dates are floating dates. Timed values in UTC or with a `TZID` are converted to the viewer's timezone using a bundled timezone database, and recurring events (and tasks) expand in their own zone so daylight saving stays correct. New timed events are written as UTC.

## Planned

Real colours, a table view, bulk actions, an activity log per item, templates, attachments, project status and members, and desktop and phone builds. The planning collection is the source of truth for the roadmap; this list is only a summary.

## Architecture

- Core package (repo root, plain Dart, no Flutter): `Note`, `Task` and `Event` (notes: uid, summary, description, categories, status, timestamps; unmodelled properties such as `ATTACH` are kept so a round trip loses nothing), `PlanItem`, `NoteTree`, `Space`, `SyncEngine` and `TaskSyncEngine`, `CalDavClient` (REPORT, get, put, delete with ETag preconditions; `ConflictException` on 412) and RFC 5545 parsing and serialising for `VJOURNAL`, `VTODO` and `VEVENT`.
- `apps/app`: the Flutter web app. Theme tokens live in `lib/theme/tokens.dart`.
- Logo: `assets/logo/davdart.svg` (the app draws it from the same path data in `apps/app/lib/ui/logo.dart`).
- `apps/web`: a Shelf server for the board, serving the built app at `/app/` and proxying `/dav/` to the CalDAV upstream.

## Getting started

Prerequisites: a Dart SDK (3.5 or newer) and, for the app, a Flutter SDK matching `apps/app/pubspec.yaml`. Local SDK copies under `dart-sdk/` and `flutter-sdk/` are gitignored.

Tests and analysis:

    dart pub get && dart test && dart analyze
    (cd apps/web && dart pub get && dart test && dart analyze)
    (cd apps/app && flutter pub get && flutter test && flutter analyze)

Build and serve the app:

    (cd apps/app && flutter build web --release --base-href /app/)
    (cd apps/web && dart run bin/server.dart 8810)

Set `DAVDART_DAV_UPSTREAM` to the CalDAV server's base URL to enable the `/dav/` proxy the app uses for sync. The server also needs the connection settings below.

CLI: `dart run bin/davdart.dart <command>`. Commands: `list [--status S] [--tag T]`, `board`, `show TEXT`, `add TITLE [BODY]`, `new TITLE [...]`, `set-status MATCH STATUS`, `append MATCH`, `folder TITLE [--under MATCH]`, `move MATCH TARGET|top`, `export DIR`, `rm UID`. Run it without arguments for the full usage line.

`board` prints the notes as columns, in the fixed order backlog, todo, doing, blocked, review, done, canceled. Status words outside that set are not given columns of their own: they all land in one `other` column, after the fixed ones, and notes with no status come last. A known alias prints in the column it means (`cancelled` under canceled, `in-progress` under doing). Inside a column the order is the board order `list --status` uses: manual rank (`X-DAVDART-RANK`) first, then priority, due date, creation and title.

## Tools

- `dart run tool/load_test.dart`: builds a 2000-item Space in memory (nested notes, tasks, events) and times the core paths, `ItemService.list` and `board()`, the scope and parent-chain walks, and a sync merge against a modified copy. It prints a table of milliseconds, flags anything over 50 ms and uses no network. The results are written up in `docs/2026-11-25-load-test.md`.
- `dart run tool/notices.dart`: reads `pubspec.lock` and `apps/app/pubspec.lock`, takes each hosted package's licence from the pub cache (`PUB_CACHE`, else `~/.pub-cache`) and writes `THIRD_PARTY_NOTICES.md` at the repo root: package, version, licence name and text, and source URL. Dart and Flutter SDK packages are skipped, and any package without a licence file is listed on stdout and in the file.

## Configuration

The CLI and board server read `url`, `user` and `password` from a key=value file (`~/.config/davdart/credentials`, or the path in `DAVDART_CONFIG`). `DAVDART_URL`, `DAVDART_USER` and `DAVDART_PASSWORD` override each key.

## Note formats

- Folder: a note tagged `kind-folder`. Notes point at their parent by uid; a note whose parent is missing shows at the top level.
- Saved view: a note tagged `kind-view`. The title is the view name; the body is `key: value` lines: `mode` (`board` or `list`), `search`, `tags` (comma separated), `folder` (uid of a folder to scope to). Unknown keys are kept.

Folders and saved views are hidden from boards and lists.

## Project layout

- `lib/`, `bin/davdart.dart`, `test/`: core package and CLI.
- `tool/`: scripts run with `dart run` (the load test and the third-party notices).
- `docs/`: written findings and reports.
- `apps/app/`: Flutter web app.
- `apps/web/`: board server and CalDAV proxy.

## Licence

AGPL-3.0-or-later. See `LICENSE` and `NOTICE`; the pub.dev packages and their licences are in `THIRD_PARTY_NOTICES.md`.
