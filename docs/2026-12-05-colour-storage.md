# Workspace and project colour and icon: storage (2026-12-05)

Both entities store a palette colour key (`indigo`, `blue`, `purple`, `teal`, `pink`, `amber`, `green`, `grey`) and an icon name from one set of 16 (`apps/app/lib/ui/entity_icons.dart`: `globe`, `smartphone`, `megaphone`, `rocket`, `sparkles`, `building`, `layout-grid`, `palette`, `code`, `briefcase`, `target`, `layers`, `zap`, `heart`, `folder`, `shapes`). Names are stored, never colour values or code points, so the palette can be retuned per theme. Both are optional: no colour means the colour hashed from the stable id (`PaletteTokens.indexFor`, a 31-multiplier hash kept to 31 bits, the same on every platform), so every existing workspace and project has a steady colour and nothing is written; no icon shows the initial. An unknown key or icon name (a newer client's) falls back to the same defaults.

## Workspace: collection properties

`{urn:davdart}color` and `{urn:davdart}icon` on the journal collection, read by the discovery PROPFIND next to `{urn:davdart}description` (`CollectionInfo.color` and `.icon`, empty when absent) and written together by one PROPPATCH (`CalDavClient.setAppearance`, built on a new `setProperties`; an empty value clears). In the app `SpaceInfo` keeps `color`, `icon` and `appearancePending`, persisted in the space list. A write that fails keeps the local values and sets the pending flag; discovery then keeps the local values instead of the older server ones until the next successful save, exactly as the description does. A local-only workspace keeps them in `SpaceInfo` alone, and a sign-in that adopts a local copy keeps its values and marks them pending when the server has none.

## Project: raw lines on the folder note

`X-DAVDART-COLOR` and `X-DAVDART-ICON` in the folder note's `Note.extraLines` (`lib/src/appearance.dart`; `Note.color` and `Note.icon` read and write them), the same mechanism as `X-DAVDART-RANK` and `X-DAVDART-ASSIGNEE`.

Why this and not the other two candidates:
- Header fields in the note body (`key: value`, as `lead` or `due`): these live in the DESCRIPTION text, so an old client shows them as text, a text edit in a client that does not parse the header can drop or mangle them, and a conflict on the body is a text conflict.
- A `kind-` tag: tags are a set of words meant for filtering; a colour and an icon are single values that would need a "pick one" rule, and every client lists tags.

Raw lines are invisible in every client that does not read them, are written back unchanged by clients that parse only what they know (`extraLines` is the unknown-property bucket of the VJOURNAL round trip), and need no PROPPATCH because they sync with the note. In the three-way merge (`mergeNotes`) the unknown lines are compared as one block: the side that changed them wins, and if both changed them the preferred side's copy wins; a colour set on one side and a title edit on the other both survive (tested in `test/appearance_test.dart`). A colour and an icon changed on different devices at the same moment therefore resolve as one pair, not per field; accepted for a setting that changes rarely.

Old clients ignore both lines and keep them on a round trip. Tests: `test/appearance_test.dart` (line read/write, iCalendar round trip with other lines kept, merge), `test/discover_test.dart` and `test/create_collection_test.dart` (the XML), `apps/app/test/workspace_colour_test.dart` (catalog, pending, dialogs, avatar, default colour).

## Where the app reads and writes them

- `EntityLook(id, colour, icon)` is what the avatar takes: `AppState.workspaceLook(id)`, `currentWorkspaceLook`, `projectLook(note)`, `projectLookOf(uid)`.
- Writes: `AppState.setWorkspaceAppearance` (catalog, above), `updateNote(setLook: true, colour:, icon:)` for a project, `createSpace(colour:, icon:)` and `addProject(colour:, icon:, text:)` for a new one. A new entity stores the colour its preview showed (the default of a fresh id), so preview and result agree.
- The project About text is the folder note's own text (the same `PlanItem` body the project Overview edits inline); the project dialog's Description field edits that text, with no second storage. The workspace dialog has no Description: the Overview About card edits it.
