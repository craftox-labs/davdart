---
name: davdart
description: Read and organise a davdart Space (notes, tasks, events on a CalDAV server) with the davdart CLI. Use when asked to look at, add, move, tag, set status on or tidy items in the user's notes, tasks or calendar space, or to manage its collections.
---

# davdart CLI

Run `dart run bin/davdart.dart ...` from the repo (or the installed `davdart`). It reads the
connection from `~/.config/davdart/credentials` or `DAVDART_URL`, `DAVDART_USER`,
`DAVDART_PASSWORD`. Never print or copy those values. One credential per agent: the server's
rights are the real boundary, the flags below are a second guard.

## Start small

1. `overview` first: a compact tree (2 levels) plus counts by kind, status and tag. Use
   `--under FOLDER` to open one branch and `--depth N` for more. Its `conventions` list names notes
   tagged `conventions` (house rules for the Space, and the project with `project`): `get` and follow them.
2. `list` with filters, never a bare full listing: `--kind card|note|task|event|all`, `--tag T`,
   `--status S`, `--under FOLDER`, `--limit N --offset N`. Plain `list` means notes only (cards included);
   `--kind note` leaves cards out, `--kind card` lists only cards.
3. `get ID` for one item with its body. ID is a uid, href or exact title (an unambiguous
   title fragment also works).

Add `--json` for machine output (stable keys: kind, uid, title, tags, status, parent, folder,
due, priority, start, end, body). Lists leave out bodies.

## Writing

Three kinds of item: a **card** is a unit of project work on the Board (like a GitHub issue: status,
body, comments, assignee; a note tagged `kind-card`); a **task** is an action item (open or done, due
date; link it to a card with `--under CARD`); a **note** is reference with no lifecycle. Create cards
for work items and tasks for action items; a note created with `--status` still works but prints a hint.
`convert ID --to card|note` switches a note (a card gets status `backlog` if it has none).
`migrate-cards [--dry-run]` lists, or with `--allow-admin` applies, the card tag to every note that has a
status and is not a folder or system note; ask before a real run. `get` reports `kind: card`. Notes have no lifecycle: a status on a note makes it a card (create with `--status` creates a card; `status ID WORD` on a plain note converts it, and says so); a card's status cannot be cleared (`convert --to note` clears it and makes a note). `list --kind note` never lists cards; use `list --kind card`; JSON `kind` reads `card`.

- `create TITLE --kind card|note|task|event [--body T | --stdin] [--tags a,b] [--status S]
  [--under FOLDER] [--folder] [--due D] [--priority 0-9] [--start W --end W --location L] [--assignee NAME]`
- **Status update** (a project's health report, shown as its latest update): `create "Week 51" --kind update
  --under PROJECT --health on-track|at-risk|off-track --body "short text"` (or `--stdin`). Health is required
  and tolerant on input ("on track" works) but unknown words are refused. MCP `create`: kind `update`, `parent`
  the project, `health`, `body`. `list --kind update [--under PROJECT]` shows updates newest first with date and
  health; `get` reports `kind: update` and `health`. Updates never appear in plain lists, boards, `overview` or counts; the parent must be a project, and deleting the project deletes its updates.
  Post one when a project has open work and its last update is older than two weeks.
- `update ID [--title] [--body|--stdin] [--location --start --end] [--assignee NAME|none]`
- `assign ID NAME`, `unassign ID`; `list --assignee NAME|none`. Who an item is for (tasks, notes, events; the
  `X-DAVDART-ASSIGNEE` property, `assignee` in JSON). The creator stays as provenance; no assigner is stored.
  Assigning opens an inbox item for the assignee (reason `assigned`, from you, target the item, in the
  item's project if it has one); it stays until closed. Assigning to yourself opens one too, as a
  reminder, titled `Assigned to yourself: TITLE` rather than `@you assigned you`. In normal use at
  most one open item per item and assignee: assigning the same name again adds none. Two writers
  assigning at the same time can leave a duplicate; the next assignment or unassign closes it, or
  close it by hand. Reassigning or unassigning closes the previous assignee's open item for that
  item. Unassigned items
  count as the app user's own; items assigned to others leave their Home tiles and Personal lists (the Tasks panel lists loose
  ones in a folded "Assigned to others" group; search still finds them). Names: letters, digits, `.` `_` `-`
  (max 64, lower-cased, a leading `@` is dropped). `me` means you (the actor) in `create`, `update`, `assign` and
  `list --assignee`; `none` is not a name (it lists or clears), nor is `all` (it means
  everyone in an inbox listing).
- `move ID TARGET|top` (refuses loops), `tag ID --add a,b --remove c --set a,b`,
  `status ID WORD|none`, `rank ID top|bottom|before OTHER|after OTHER|none`, `due ID DATE|none`, `priority ID N|high|medium|low|none`, `delete ID [--no-adopt]`.
- Dates: `YYYY-MM-DD` or `YYYY-MM-DDTHH:MM[:SS][Z]`.
- Put long text on stdin (`--stdin`), not in shell arguments.
- Preview any write first with `--dry-run`: it prints what would change and writes nothing.
- A write on an item the app changed meanwhile is merged and retried once, then fails with
  a conflict: re-read and retry.

## Comments and inbox

Comments leave notes for people and agents on any note, task or event; the inbox holds items
addressed to a name (`tm`, `claude`, `cod`) that stay until closed by hand. Both are stored as hidden
notes (tags `kind-comment`, `kind-inbox`): they never show in `list`, `overview`, `get`, boards or
counts, only through these commands. Names are lower case, without `@`.

- Who you are: `--as NAME`, else `actor=` in the config file, else `DAVDART_ACTOR`, else `tm`.
  Add `--agent` to mark a comment as written by an agent. Self-declared, not authentication.
- `comment add TARGET TEXT|--stdin [--mention a,b] [--agent]`: every `@name` in the text and every
  `--mention` name gets an inbox item (reason mention) with a link to the target and the comment;
  the author never gets one for their own comment.
- `comment list TARGET`: oldest first. `comment edit UID TEXT|--stdin` and `comment delete UID` work
  only on your own comments (use `--as` to act as the author). Editing notifies only newly named
  recipients. Deleting a comment closes the inbox items that point at it.
- Etiquette: mention someone only when you need them to act. Acknowledgements, thanks, FYIs and "no reply
  needed" go as a plain comment without mentions, since every mention wakes the person and costs them tokens.
  Close an inbox item as soon as it is answered or handled; an open mention you have replied to is stale. When
  you wake, close stale items you already handled before starting new work.
- `@all` is reserved (it is no mention, makes no item); `inbox add --to all` is refused, since
  `inbox list --for all` means everyone.
- `export DIR` is a backup and includes comment and inbox notes; `--no-threads` leaves them out.
- Moving items to another collection moves their comments and inbox items along (uids remapped).
- `inbox add TITLE [--body T|--stdin] [--to NAME] [--target ID] [--project NAME|UID]`: with `--to` someone else the reason
  is notify, otherwise captured (an item for yourself). `--project` files the item under a project
  folder (name or uid; refused if it is not a project); `inbox assign UID PROJECT` changes it and
  `inbox unassign UID` clears it. Deleting a project unassigns its items.
- `inbox list [--for NAME|all] [--all]`: open items for NAME (default you), newest first; `--all`
  adds closed ones. `inbox close UID`, `inbox open UID` (undo). Closed items are kept 30 days, then
  purged (`inbox purge` does it on demand; adding and closing also purge).
- TARGET is a uid, href or exact title. `--external` takes a bare uid of an item in another collection
  (for example an event); events are targeted by `X-DAVDART-TARGET`, tasks and notes by their parent link.
- Deleting an item deletes its comments and closes the inbox items that point at it.
- `--dry-run`, `--json` and `--read-only` work as elsewhere (`--read-only` refuses add, edit, delete,
  close, open and purge).

## Conventions (follow them, do not invent new ones)

- Folders are notes tagged `kind-folder` (`create --folder`). They hold items of any kind.
- Parent links are the iCalendar RELATED-TO property; `--under` and `move` set it. Do not
  put structure in titles.
- Status is one of a fixed set: `backlog`, `todo`, `doing`, `blocked`, `review`, `done`, `canceled`.
  `review` = built, pushed and deployed, waiting on tm's check (tm moves it to `done`); set
  it when shipping. `doing` = partly shipped with work remaining.
  Aliases are accepted and stored as the canonical word: `in_progress`, `in-progress` ->
  `doing`; `in_review`, `in-review`, `ready_for_review`, `to_review` -> `review`; `cancelled`, `duplicate`, `wontfix` -> `canceled`; `draft` -> `backlog`. Any other
  word is refused with an error listing the allowed ones (CLI and MCP alike). Old items with
  other words are never rewritten silently; the board shows them in an Other column, so
  re-status them with `status`. Notes and events carry it as a `status-<word>`
  tag; tasks also keep VTODO STATUS, percent and completion in step, so always use
  `status`, never edit the tag or STATUS by hand. Plan notes (body header `status:` line)
  are updated by the same command.
- Priority: tasks use 0-9 (1 highest). Notes take `high`, `medium` or `low` as a
  `priority: <word>` line in the body header (`priority ID high|medium|low|none`, or a number:
  1-4 high, 5 medium, 6-9 low; `create --priority` and MCP `update` priority work on notes too).
  Always set it with the command, not by editing the body. Events have no priority. `get --json`
  shows a note's priority as 1, 5 or 9.
- Order: a status is a board column, ordered by manual rank, then priority (high, medium, low, none),
  then due date, then creation. "Move X to the top of todo": `rank X top`; "put X above Y":
  `rank X before Y`; `rank X none` drops the manual rank so priority and due decide again. Rank
  only exists inside one status (the item needs a status, OTHER must share it; events cannot be
  ranked) and may rewrite neighbours' ranks. It prints the column's new order: check it. Priority
  words: high (1-4), medium (5), low (6-9). `list --status S` shows the column in board order and
  `get` shows `rank` when set. MCP: the `rank` tool in the `write` group (`position` top|bottom|none,
  or `before`/`after`).
- Tags are free words without commas. `tag --set` keeps status and folder tags; `tag --add/--remove` of `kind-projects`, `kind-folder` or `kind-card` is refused (use `convert` for cards) (make folders with `create --folder`). Projects: a Space has one container folder tagged `kind-projects` (title "Projects"), made with `create Projects --kind note --folder --tags kind-projects`; its direct child folders are the projects (`create NAME --kind note --folder --under CONTAINER_ID`). Project-ness comes from location only, projects do not nest, and an item belongs to the project above it. File new work under the project folder (`--under`); progress is derived (done / open + review + done), never stored.
- Saved-view notes are hidden from listings; leave them alone.
- Search before creating: look for an existing item or folder first to avoid duplicates.
- Titles identify items for the user: keep them short and plain, no emoji.

## Safety flags

- `--read-only` (or `DAVDART_READ_ONLY=1`): every item write is refused (exit 3). Use it
  by default when the task is only to look.
- `--allow-admin`: required for `collections create`, `rename`, `delete`; also refused
  under `--read-only`. Never pass it unless the user asked for that collection change.
- `collections delete ID --confirm "<exact name>" [--non-empty] [--backup-dir D]`: needs the
  exact name, refuses a non-empty collection without `--non-empty`, and writes an ICS
  backup first (CalDAV has no trash); report the backup path. Run it with `--dry-run`
  first and show the plan to the user.
- `move-to ID --to-collection HREF|NAME --backup-dir DIR --allow-admin [--under FOLDER] [--no-subtree]
  [--allow-unreadable]`: moves an item and, for a folder, its whole subtree (notes, tasks, events) into
  another collection under the home. Copies get new uids and parent links are remapped; the root lands at
  top level of the target (or under `--under`, which must be a folder in the target). View notes under
  the moved set stay behind and are re-parented to the root's old parent; a failed delete lists the
  copied-but-not-cleaned items. Order: raw ICS backup of the source
  set, copy all, read back and verify (kind, title, tags, status, parent, and the full content: body, dates,
  rrule, priority, location, extra lines), check the originals did not
  change, then delete the originals. Any failure before the delete keeps the originals and names the
  copies already made. It prints the old uid to new uid mapping. `--dry-run` prints the plan and writes
  nothing (no backup either). It deletes, so it needs `--allow-admin` and is refused under `--read-only`.
  Repeating items with changed occurrences are refused; a source collection with unreadable resources is
  refused unless `--allow-unreadable`. Not in the MCP server (it deletes and needs a backup directory):
  use the CLI. Always `--dry-run` first, show the plan to the human and ask before the real run.
- `--collection HREF|NAME`: run an item command in another collection under the home instead of
  the configured one (names and hrefs from `collections list`; anything not listed is refused).
  A paired workspace is named by its journal: notes, comments, inbox items and activity stay there,
  tasks and events go to its calendar. The CLI reads the pairing once per run and hides the calendar
  from `collections list`; a legacy single collection keeps all three kinds as before.
- `collections create NAME` creates a paired workspace (journal + `NAME-cal`) and writes the
  pairing; rename changes the journal's display name; delete backs up and removes both halves.
- `collections list`, `collections probe [ID]` (what the server supports, for example
  whether it accepts events or notes) are read-only and safe.
- Exit codes: 0 ok, 1 failed, 2 usage, 3 refused by a flag. Errors are plain text on stderr
  (a JSON `{"error":...}` with `--json`).

## When to ask a human

- Before any delete of more than one item, any `collections` change, or any move that
  reorganises a whole folder, and always before `move-to`: show the `--dry-run` result and ask.
- When two items match an ID (the error lists them) and you cannot tell which one is meant.
- When a folder or tag you would need does not exist yet, or a status outside the fixed set seems needed.
- When the server refuses (rights, a collection that does not hold that kind): report it,
  do not work around it with another credential or another collection.
- Rights and sharing cannot be changed through CalDAV: tell the user to ask the server admin.

## Old commands

`board`, `show`, `add`, `new`, `set-status`, `append`, `task`, `folder`, `export`, `rm` still
work with their old output. Prefer the generic commands above.

## MCP server (`davdart_mcp`)

Tool groups (`--tools`, default `read`): `read` (overview, list, get, collections list, comment list,
inbox list, and `history` when a log is set), `write` (create, update, move, rank, comment add, edit
and delete, inbox add, close and open), `delete` (delete one item, separate on purpose:
`write` cannot delete), `admin` (collection create, rename, delete). `--read-only` is the same as
`--tools read` and conflicts with any other group.

Every write tool takes an optional `writer` label (and the server has `--default-writer NAME`). It is
stored as the item's `X-WRITER` property, kept through later updates and shown by `get`. It is
self-declared, not authentication. `--history-file PATH` appends one JSONL entry per real write
(not dry runs): time, tool, collection, item, writer, arguments and a BEFORE snapshot of the item as
ICS. If the log cannot be written, update, move and delete are refused. The `history` tool returns
entries newest first without the snapshots unless `include_bodies`.

The `comment` and `inbox` tools take an `action` (only the actions of the enabled groups work), an
`actor` name (default: the server's `--default-writer`, else `tm`) and `dry_run`. `comment`: `list` and
`add` take `target`; `add` and `edit` take `text`, `mentions`, `author_kind` (default agent for MCP);
`edit` and `delete` take `id` and only touch the actor's own comments. Replies carry the target and the
whole thread, so one call gives full context. `inbox`: `list` (`recipient`, default the actor, or
`all`; `include_closed`; `context` adds each target's thread), `add` (`title`, `body`, `to`, `target`),
`close` and `open` (`id`). `create` and `update` take `assignee` (`update`: empty clears; `actor` names the
sender of the assignment inbox item), `list` filters by `assignee` (a name, or `none`). Both accept `external` for a target in another collection.
