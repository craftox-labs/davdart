import 'dart:math';

import 'activity.dart';
import 'assignee.dart';
import 'board_order.dart';
import 'caldav.dart';
import 'collection_backup_stub.dart'
    if (dart.library.io) 'collection_backup_io.dart';
import 'collection_service.dart' show BackupWriter;
import 'comment.dart';
import 'creator.dart';
import 'extra_lines.dart';
import 'inbox.dart';
import 'event.dart';
import 'ical.dart' show serializeEvent, serializeNote, serializeTask;
import 'merge.dart';
import 'note.dart';
import 'note_tree.dart';
import 'plan_item.dart';
import 'projects.dart' show ProjectIndex, isProjectsContainer, projectsTag;
import 'card.dart';
import 'project_update.dart';
import 'personal.dart' show isPersonalContainer, personalTag;
import 'rank.dart' show planRanks;
import 'saved_view.dart';
import 'status.dart';
import 'task.dart';

/// Which resource type an item is stored as.
enum ItemKind {
  note,
  task,
  event;

  static ItemKind parse(String s) => ItemKind.values.firstWhere(
        (k) => k.name == s.toLowerCase().trim(),
        orElse: () => throw ItemServiceException(
          'unknown kind "$s" (expected note, task or event)',
        ),
      );
}

/// A refused or impossible item operation (not found, ambiguous, bad move,
/// wrong kind for the operation).
class ItemServiceException implements Exception {
  ItemServiceException(this.message);
  final String message;
  @override
  String toString() => 'ItemServiceException: $message';
}

/// The status a new card gets when none is given: the Board's first open
/// column.
const cardDefaultStatus = 'backlog';

/// The board column for notes that carry no status word at all; it comes
/// after [otherStatusColumn].
const noStatusColumn = 'no status';

/// Plain, JSON-ready view of one item. Dates are raw iCalendar text
/// (`20261225`, `20261225T090000Z`) for due, start and end, ISO 8601 for
/// created and modified.
class ItemData {
  const ItemData({
    required this.kind,
    required this.uid,
    required this.title,
    this.href,
    this.etag,
    this.body = '',
    this.tags = const [],
    this.status,
    this.parentUid,
    this.isFolder = false,
    this.due,
    this.start,
    this.end,
    this.location,
    this.priority,
    this.created,
    this.modified,
    this.writer,
    this.rank,
    this.assignee,
    this.dueParams,
    this.startParams,
    this.endParams,
  });

  /// Raw parameter text (`;TZID=...`) of due, start and end when they carry
  /// a time zone, else null. Not in the JSON.
  final String? dueParams, startParams, endParams;

  final ItemKind kind;
  final String uid;
  final String title;
  final String? href;
  final String? etag;
  final String body;
  final List<String> tags;

  /// Board status word (`todo`, `doing`, `done`, ...), or null.
  final String? status;
  final String? parentUid;
  final bool isFolder;
  final String? due;
  final String? start;
  final String? end;
  final String? location;
  final int? priority;
  final DateTime? created;
  final DateTime? modified;

  /// Self-declared name of whoever wrote the item last (its `X-WRITER`
  /// property). Not authentication.
  final String? writer;

  /// Manual board order (lower first), or null; notes and tasks only.
  final double? rank;

  /// Who the item is assigned to (its `X-DAVDART-ASSIGNEE`), or null.
  final String? assignee;

  /// True for a note marked as a card ([cardTag]).
  bool get isCard => kind == ItemKind.note && tags.contains(cardTag);

  /// True for a note marked as a project status update ([updateTag]).
  bool get isUpdate => kind == ItemKind.note && tags.contains(updateTag);

  /// Health of a status update (from the body header), else null.
  String? get health => isUpdate
      ? healthOf(Note(uid: uid, description: body, categories: tags))
      : null;

  /// [full] false leaves out the body, for lists. A card reports kind `card`.
  Map<String, Object?> toJson({bool full = true}) => {
        'kind': isCard ? 'card' : (isUpdate ? 'update' : kind.name),
        if (health != null) 'health': health,
        'uid': uid,
        'title': title,
        if (href != null) 'href': href,
        if (etag != null) 'etag': etag,
        if (full) 'body': body,
        'tags': tags,
        if (status != null) 'status': status,
        if (parentUid != null) 'parent': parentUid,
        if (isFolder) 'folder': true,
        if (due != null) 'due': due,
        if (start != null) 'start': start,
        if (end != null) 'end': end,
        if (location != null && location!.isNotEmpty) 'location': location,
        if (priority != null) 'priority': priority,
        if (created != null) 'created': created!.toIso8601String(),
        if (modified != null) 'modified': modified!.toIso8601String(),
        if (writer != null) 'writer': writer,
        if (rank != null) 'rank': rank,
        if (assignee != null) 'assignee': assignee,
      };
}

/// One page of [ItemData].
class ItemPage {
  const ItemPage(this.items, this.total, this.offset, this.limit);
  final List<ItemData> items;
  final int total;
  final int offset;
  final int limit;
  bool get hasMore => offset + items.length < total;
  Map<String, Object?> toJson() => {
        'total': total,
        'offset': offset,
        'limit': limit,
        'hasMore': hasMore,
        'items': [for (final i in items) i.toJson(full: false)],
      };
}

/// Tag marking a note as the house rules for where it lives.
const conventionsTag = 'conventions';

/// A node of the compact [Overview] tree.

class OverviewNode {
  OverviewNode(this.kind, this.uid, this.title, this.status, this.folder);
  final ItemKind kind;
  final String uid;
  final String title;
  final String? status;
  final bool folder;
  final List<OverviewNode> children = [];

  /// Children left out because of the depth limit.
  int hiddenChildren = 0;

  Map<String, Object?> toJson() => {
        'kind': kind.name,
        'uid': uid,
        'title': title,
        if (status != null) 'status': status,
        if (folder) 'folder': true,
        if (children.isNotEmpty)
          'children': [for (final c in children) c.toJson()],
        if (hiddenChildren > 0) 'hidden': hiddenChildren,
      };
}

/// Compact picture of a collection: tree plus counts.
class Overview {
  Overview(
    this.roots,
    this.total,
    this.byKind,
    this.byStatus,
    this.byTag, {
    this.project,
    this.conventions = const [],
  });

  /// Notes tagged `conventions`: house rules for the Space, plus the
  /// requested project's. Entries are {uid, title, folder, project?}.
  final List<Map<String, Object?>> conventions;

  /// With a project requested: its uid, title, item count and `byStatus`.
  final Map<String, Object?>? project;
  final List<OverviewNode> roots;
  final int total;
  final Map<String, int> byKind;
  final Map<String, int> byStatus;
  final Map<String, int> byTag;
  Map<String, Object?> toJson() => {
        'total': total,
        'byKind': byKind,
        'byStatus': byStatus,
        'byTag': byTag,
        if (project != null) 'project': project,
        'conventions': conventions,
        'tree': [for (final r in roots) r.toJson()],
      };
}

/// Outcome of a write. With [dryRun] nothing was changed: [item] is what the
/// item would look like and [changes] what would be done.
class ItemChange {
  const ItemChange(
    this.action,
    this.dryRun,
    this.changes,
    this.item, {
    this.inbox = const [],
    this.inboxClosed = const [],
  });
  final String action;
  final bool dryRun;
  final List<String> changes;
  final ItemData item;

  /// Inbox items an assignment opened (reason assigned), and the previous
  /// assignee's items it closed.
  final List<InboxItem> inbox;
  final List<InboxItem> inboxClosed;
  Map<String, Object?> toJson() => {
        'action': action,
        'dryRun': dryRun,
        'changes': changes,
        'item': item.toJson(),
        if (inbox.isNotEmpty) 'inbox': [for (final i in inbox) i.toJson()],
        if (inboxClosed.isNotEmpty)
          'inboxClosed': [for (final i in inboxClosed) i.toJson()],
      };
}

/// One card of a column after [ItemService.rankItem].
class RankedItem {
  const RankedItem(this.uid, this.title, this.rank);
  final String uid;
  final String title;
  final double? rank;
  Map<String, Object?> toJson() => {
        'uid': uid,
        'title': title,
        if (rank != null) 'rank': rank,
      };
}

/// Outcome of [ItemService.rankItem]: what was written (the moved item and
/// any neighbours whose rank had to change) and the column's order after.
class RankChange {
  const RankChange(this.dryRun, this.status, this.changes, this.order);
  final bool dryRun;
  final String status;
  final List<String> changes;
  final List<RankedItem> order;
  Map<String, Object?> toJson() => {
        'action': 'rank',
        'dryRun': dryRun,
        'status': status,
        'changes': changes,
        'order': [for (final r in order) r.toJson()],
      };
}

final _writerLine = RegExp(r'^X-WRITER:(.*)$', caseSensitive: false);

/// A writer label made safe for an iCalendar line: letters, digits and
/// `._@:/ -` only, at most 64 characters; null when nothing is left.
String? cleanWriter(String? name) {
  if (name == null) return null;
  var w = name.replaceAll(RegExp(r'[^A-Za-z0-9._@:/ -]'), '_').trim();
  if (w.length > 64) w = w.substring(0, 64);
  return w.isEmpty ? null : w;
}

// ---- internal: one wrapper over the three resource types ----

class _Ref {
  _Ref(this.raw);
  final Object raw; // Note, Task or Event

  ItemKind get kind => switch (raw) {
        Note() => ItemKind.note,
        Task() => ItemKind.task,
        _ => ItemKind.event,
      };

  String get uid => switch (raw) {
        Note n => n.uid,
        Task t => t.uid,
        Event e => e.uid,
        _ => '',
      };
  String? get href => switch (raw) {
        Note n => n.href,
        Task t => t.href,
        Event e => e.href,
        _ => null,
      };
  String get title => switch (raw) {
        Note n => n.summary,
        Task t => t.summary,
        Event e => e.summary,
        _ => '',
      };
  set title(String v) => switch (raw) {
        Note n => n.summary = v,
        Task t => t.summary = v,
        Event e => e.summary = v,
        _ => null,
      };
  String get body => switch (raw) {
        Note n => n.description,
        Task t => t.description,
        Event e => e.description,
        _ => '',
      };
  set body(String v) => switch (raw) {
        Note n => n.description = v,
        Task t => t.description = v,
        Event e => e.description = v,
        _ => null,
      };
  List<String> get tags => switch (raw) {
        Note n => n.categories,
        Task t => t.categories,
        Event e => e.categories,
        _ => <String>[],
      };
  set tags(List<String> v) => switch (raw) {
        Note n => n.categories = v,
        Task t => t.categories = v,
        Event e => e.categories = v,
        _ => null,
      };
  String? get parentUid => switch (raw) {
        Note n => n.parentUid,
        Task t => t.parentUid,
        Event e => e.parentUid,
        _ => null,
      };
  set parentUid(String? v) => switch (raw) {
        Note n => n.parentUid = v,
        Task t => t.parentUid = v,
        Event e => e.parentUid = v,
        _ => null,
      };
  DateTime? get created => switch (raw) {
        Note n => n.created ?? n.dtstamp,
        Task t => t.created ?? t.dtstamp,
        Event e => e.created ?? e.dtstamp,
        _ => null,
      };

  /// Creation time for sorting: a missing CREATED is a fixed epoch (DTSTAMP
  /// defaults to "now" on parse, which would shuffle the order each sync).
  DateTime get sortCreated =>
      switch (raw) {
        Note n => n.created,
        Task t => t.created,
        Event e => e.created,
        _ => null,
      } ??
      DateTime.utc(1970);

  List<String> get _extra => switch (raw) {
        Note n => n.extraLines,
        Task t => t.extraLines,
        Event e => e.extraLines,
        _ => <String>[],
      };

  /// The `X-WRITER` value, or null.
  String? get writer {
    for (final l in _extra) {
      final m = _writerLine.firstMatch(l);
      if (m != null) return m.group(1);
    }
    return null;
  }

  /// Stamps [name] as the writer (replacing an earlier stamp). A null or
  /// empty name leaves the item untouched, so an existing stamp is kept.
  void stampWriter(String? name) {
    final w = cleanWriter(name);
    if (w == null) return;
    final extra = _extra;
    final at = extra.indexWhere(_writerLine.hasMatch);
    if (at >= 0) {
      extra[at] = 'X-WRITER:$w';
    } else {
      extra.add('X-WRITER:$w');
    }
  }

  String? get etag => switch (raw) {
        Note n => n.etag,
        Task t => t.etag,
        Event e => e.etag,
        _ => null,
      };

  bool get hasSiblings => switch (raw) {
        Note n => n.siblingLines.isNotEmpty,
        Task t => t.siblingLines.isNotEmpty,
        Event e => e.siblingLines.isNotEmpty,
        _ => false,
      };

  /// A copy with a new uid and parent, without href or etag, for creating
  /// the item in another collection.
  _Ref reuid(String uid, String? parent) => _Ref(switch (raw) {
        Note n => Note(
            uid: uid,
            summary: n.summary,
            description: n.description,
            categories: List.of(n.categories),
            status: n.status,
            parentUid: parent,
            created: n.created,
            lastModified: n.lastModified,
            extraLines: List.of(n.extraLines),
            calendarLines: List.of(n.calendarLines),
            propertyParams: Map.of(n.propertyParams),
          ),
        Task t => Task(
            uid: uid,
            summary: t.summary,
            description: t.description,
            categories: List.of(t.categories),
            status: t.status,
            percentComplete: t.percentComplete,
            priority: t.priority,
            due: t.due,
            dtstart: t.dtstart,
            completed: t.completed,
            rrule: t.rrule,
            parentUid: parent,
            created: t.created,
            lastModified: t.lastModified,
            extraLines: List.of(t.extraLines),
            calendarLines: List.of(t.calendarLines),
            propertyParams: Map.of(t.propertyParams),
          ),
        Event e => Event(
            uid: uid,
            summary: e.summary,
            description: e.description,
            location: e.location,
            categories: List.of(e.categories),
            status: e.status,
            dtstart: e.dtstart,
            dtend: e.dtend,
            duration: e.duration,
            rrule: e.rrule,
            exdates: List.of(e.exdates),
            rdates: List.of(e.rdates),
            parentUid: parent,
            created: e.created,
            lastModified: e.lastModified,
            extraLines: List.of(e.extraLines),
            calendarLines: List.of(e.calendarLines),
            propertyParams: Map.of(e.propertyParams),
          ),
        _ => raw,
      });

  /// The item as iCalendar text, for comparing copies.
  String get ics => switch (raw) {
        Note n => serializeNote(n),
        Task t => serializeTask(t),
        _ => serializeEvent(raw as Event),
      };

  /// Content lines (unfolded) without the ones that legitimately change in
  /// a move: uid, stamps, the parent link (checked on its own) and the
  /// writer stamp.
  List<String> get contentLines {
    final text = ics.replaceAll(RegExp(r'\r?\n[ \t]'), '');
    return [
      for (final l in text.split(RegExp(r'\r?\n')))
        if (l.isNotEmpty &&
            !RegExp(r'^(UID|DTSTAMP|CREATED|LAST-MODIFIED|PRODID|X-WRITER)[:;]')
                .hasMatch(l) &&
            !l.startsWith('RELATED-TO;RELTYPE=PARENT:'))
          l,
    ];
  }

  /// Creates this item (no etag: only if absent) through [c].
  Future<void> putNew(CalDavClient c) async {
    switch (raw) {
      case Note n:
        await c.putNote(n);
      case Task t:
        await c.putTask(t);
      default:
        await c.putEvent(raw as Event);
    }
  }

  _Ref clone() => _Ref(switch (raw) {
        Note n => n.copyWith(),
        Task t => t.copyWith(),
        Event e => e.copyWith(),
        _ => raw,
      });

  /// The board view of a note or task; null for an event.
  BoardItem? get boardItem => switch (raw) {
        Note n => BoardItem.note(n),
        Task t => BoardItem.task(t),
        _ => null,
      };

  double? get rank => switch (raw) {
        Note n => n.rank,
        Task t => t.rank,
        _ => null,
      };

  set rank(double? v) => switch (raw) {
        Note n => n.rank = v,
        Task t => t.rank = v,
        _ => null,
      };

  String? get status => switch (raw) {
        Note n => PlanItem.fromNote(n).status,
        Task t => t.boardStatus,
        Event e => e.categories
            .where((c) => c.startsWith('status-'))
            .map((c) => c.substring(7))
            .firstOrNull,
        _ => null,
      };

  /// [base] is the collection URL: a href the server returned relative to it
  /// (after a PUT) is made absolute-path, as list returns it.
  ItemData toData([Uri? base]) {
    final d = _toData();
    final h = d.href;
    if (base == null || h == null || h.startsWith('/')) return d;
    return ItemData(
      kind: d.kind,
      uid: d.uid,
      title: d.title,
      href: base.resolve(h).path,
      etag: d.etag,
      body: d.body,
      tags: d.tags,
      status: d.status,
      parentUid: d.parentUid,
      isFolder: d.isFolder,
      due: d.due,
      start: d.start,
      end: d.end,
      location: d.location,
      priority: d.priority,
      created: d.created,
      modified: d.modified,
      writer: d.writer,
      rank: d.rank,
      assignee: d.assignee,
      dueParams: d.dueParams,
      startParams: d.startParams,
      endParams: d.endParams,
    );
  }

  ItemData _toData() => _withWriter(_toData0());

  ItemData _withWriter(ItemData d) {
    final w = writer;
    if (w == null) return d;
    return ItemData(
      kind: d.kind,
      uid: d.uid,
      title: d.title,
      href: d.href,
      etag: d.etag,
      body: d.body,
      tags: d.tags,
      status: d.status,
      parentUid: d.parentUid,
      isFolder: d.isFolder,
      due: d.due,
      start: d.start,
      end: d.end,
      location: d.location,
      priority: d.priority,
      created: d.created,
      modified: d.modified,
      writer: w,
      rank: d.rank,
      assignee: d.assignee,
      dueParams: d.dueParams,
      startParams: d.startParams,
      endParams: d.endParams,
    );
  }

  ItemData _toData0() {
    switch (raw) {
      case Note n:
        return ItemData(
          kind: ItemKind.note,
          uid: n.uid,
          title: n.summary,
          href: n.href,
          etag: n.etag,
          body: n.description,
          tags: List.of(n.categories),
          status: status,
          parentUid: n.parentUid,
          isFolder: isFolderNote(n),
          priority: PlanItem.fromNote(n).priority,
          created: n.created,
          modified: n.lastModified,
          rank: n.rank,
          assignee: assigneeOf(n.extraLines),
        );
      case Task t:
        return ItemData(
          kind: ItemKind.task,
          uid: t.uid,
          title: t.summary,
          href: t.href,
          etag: t.etag,
          body: t.description,
          tags: List.of(t.categories),
          status: t.boardStatus,
          parentUid: t.parentUid,
          due: t.due?.value,
          start: t.dtstart?.value,
          dueParams: _tz(t.due),
          startParams: _tz(t.dtstart),
          priority: t.priority,
          created: t.created,
          modified: t.lastModified,
          rank: t.rank,
          assignee: assigneeOf(t.extraLines),
        );
      default:
        final e = raw as Event;
        return ItemData(
          kind: ItemKind.event,
          uid: e.uid,
          title: e.summary,
          href: e.href,
          etag: e.etag,
          body: e.description,
          tags: List.of(e.categories),
          status: status,
          parentUid: e.parentUid,
          start: e.dtstart?.value,
          end: e.dtend?.value,
          startParams: _tz(e.dtstart),
          endParams: _tz(e.dtend),
          location: e.location,
          created: e.created,
          modified: e.lastModified,
          assignee: assigneeOf(e.extraLines),
        );
    }
  }

  /// PUT through the client. On a 412 the server copy is fetched, merged
  /// three-way against [base] and written once more; a second conflict throws.
  Future<_Ref> put(CalDavClient c, _Ref base) async {
    switch (raw) {
      case Note n:
        try {
          return _Ref(await c.putNote(n));
        } on ConflictException {
          final remote = await c.getNote(n.href!);
          return _Ref(
            await c.putNote(mergeNotes(base.raw as Note, n, remote).note),
          );
        }
      case Task t:
        try {
          return _Ref(await c.putTask(t));
        } on ConflictException {
          final remote = await c.getTask(t.href!);
          return _Ref(
            await c.putTask(mergeTasks(base.raw as Task, t, remote).task),
          );
        }
      default:
        final e = raw as Event;
        try {
          return _Ref(await c.putEvent(e));
        } on ConflictException {
          final remote = await c.getEvent(e.href!);
          return _Ref(
            await c.putEvent(mergeEvents(base.raw as Event, e, remote).event),
          );
        }
    }
  }

  Future<void> delete(CalDavClient c) => switch (raw) {
        Note n => c.deleteNote(n),
        Task t => c.deleteTask(t),
        _ => c.deleteEvent(raw as Event),
      };
}

String? _tz(ICalDate? d) =>
    d != null && d.params.toUpperCase().contains('TZID') ? d.params : null;

/// The plain [ItemData] of a Note, Task or Event (for the activity log).
ItemData activityItemData(Object raw) => _Ref(raw).toData();

/// Puts [value] (the text [activityFieldValue] gives) into [field] of the
/// Note, Task or Event [raw], in place: pass a copy. Throws
/// [ItemServiceException] when the field does not apply to that kind.
void restoreActivityField(
  Object raw,
  String field,
  String? value, {
  DateTime? now,
}) =>
    ItemService._applyField(_Ref(raw), field, value, now ?? DateTime.now());

/// A date from the text the activity log keeps: the value, with its
/// `;TZID=...` parameter text when it had one.
ICalDate? _restoreDate(String? v) {
  if (v == null) return null;
  final i = v.indexOf(';');
  if (i < 0) return parseWhen(v);
  final d = parseWhen(v.substring(0, i));
  return ICalDate(d.value, v.substring(i));
}

/// Parses `YYYY-MM-DD`, `YYYY-MM-DDTHH:MM[:SS][Z]` or the compact iCalendar
/// forms into an [ICalDate]. A timed value without Z is floating.
ICalDate parseWhen(String s) {
  final m = RegExp(
    r'^(\d{4})-?(\d{2})-?(\d{2})(?:[T ](\d{2}):?(\d{2})(?::?(\d{2}))?(Z)?)?$',
  ).firstMatch(s.trim());
  if (m == null) {
    throw ItemServiceException(
      'cannot read date "$s" (use YYYY-MM-DD or '
      'YYYY-MM-DDTHH:MM[:SS][Z])',
    );
  }
  final y = m.group(1)!, mo = m.group(2)!, d = m.group(3)!;
  if (m.group(4) == null) return ICalDate('$y$mo$d', ';VALUE=DATE');
  return ICalDate(
    '$y$mo${d}T${m.group(4)}${m.group(5)}${m.group(6) ?? '00'}'
    '${m.group(7) ?? ''}',
  );
}

/// Item operations over a CalDAV collection, generic over note, task and
/// event, for any front-end (CLI, MCP, app). With [calendarClient], notes
/// (including comments, inbox items and activity) stay in [client] while tasks
/// and events live in the paired calendar; without it, everything is in
/// [client] as before. Every write goes through a [CalDavClient] (ETag
/// preconditions; a lost race is merged and retried on that client) and has
/// a `dryRun` option that changes nothing.
class ItemService {
  ItemService(
    this.client, {
    this.calendarClient,
    DateTime Function()? now,
    String? actor,
    String actorKind = 'human',
  })  : _now = now ?? DateTime.now,
        defaultActor = cleanName(actor) ?? 'tm',
        defaultActorKind =
            authorKinds.contains(actorKind) ? actorKind : 'human';

  /// The journal collection: notes, folders, comments, inbox items and views.
  final CalDavClient client;

  /// The paired calendar collection, when tasks and events live apart.
  final CalDavClient? calendarClient;

  /// The collection that stores [kind]. Legacy services use [client] for all
  /// three kinds.
  CalDavClient clientFor(ItemKind kind) => switch (kind) {
        ItemKind.note => client,
        _ => calendarClient ?? client,
      };

  final DateTime Function() _now;

  /// Actor recorded in the item's activity trail when a call names neither
  /// `actor` nor `writer`, and its kind (`human` or `agent`).
  final String defaultActor;
  final String defaultActorKind;

  /// This service with a different (or no) paired calendar client, keeping
  /// the journal, clock and actor.
  ItemService withCalendar(CalDavClient? calendar) => ItemService(
        client,
        calendarClient: calendar,
        now: _now,
        actor: defaultActor,
        actorKind: defaultActorKind,
      );

  /// This service writing as [actor] of [actorKind] (the MCP server: agents).
  ItemService withActor(String? actor, String actorKind) => ItemService(
        client,
        calendarClient: calendarClient,
        now: _now,
        actor: actor ?? defaultActor,
        actorKind: actorKind,
      );

  ActivityStamper _stamper(String? actor, String? writer, [String? revertOf]) =>
      ActivityStamper(
        actor: () => cleanName(actor ?? writer) ?? defaultActor,
        kind: defaultActorKind,
        revertOf: revertOf == null ? null : () => revertOf,
        now: _now,
      );

  /// The activity of the items, newest first (read from the trails the
  /// items carry): of [uid] only, by [actor], at most [limit].
  Future<List<ActivityEntry>> history({
    String? uid,
    String? actor,
    int limit = 50,
  }) async =>
      activityFeed(
        [for (final r in await _load()) r.raw],
        uids: uid == null ? null : {uid},
        actor: actor,
        limit: limit,
      );

  Future<List<_Ref>> _load([ItemKind? only]) async {
    final out = <_Ref>[];
    if (only == null || only == ItemKind.note) {
      out.addAll((await client.listNotes()).map(_Ref.new));
    }
    if (only == null || only == ItemKind.task) {
      out.addAll((await clientFor(ItemKind.task).listTasks()).map(_Ref.new));
    }
    if (only == null || only == ItemKind.event) {
      out.addAll((await clientFor(ItemKind.event).listEvents()).map(_Ref.new));
    }
    return out
        .where(
          (r) => !(r.raw is Note &&
              (isViewNote(r.raw as Note) || isThreadNote(r.raw as Note))),
        )
        .toList();
  }

  /// Comment and inbox notes (hidden by [_load]).
  Future<List<Note>> _loadThread() async => [
        for (final n in await client.listNotes())
          if (isThreadNote(n)) n,
      ];

  static bool _pointsAt(Note n, String uid) =>
      n.parentUid == uid ||
      extraValue(n.extraLines, commentTargetProperty) == uid;

  /// Saved-view notes (hidden by [_load]).
  Future<List<_Ref>> _loadViews() async => [
        for (final n in await client.listNotes())
          if (isViewNote(n)) _Ref(n),
      ];

  /// The first difference between two items' content, as "FIELD", or null.
  static String? _contentDiff(_Ref o, _Ref c) {
    final a = o.contentLines, b = c.contentLines;
    String name(String l) => l.split(RegExp(r'[:;]')).first;
    final rest = List.of(b);
    for (final l in a) {
      if (!rest.remove(l)) return name(l);
    }
    if (rest.isNotEmpty) return name(rest.first);
    return null;
  }

  /// One note-shaped proxy per item so [NoteTree] can arrange all kinds.
  NoteTree _tree(List<_Ref> refs) => NoteTree.build([
        for (final r in refs)
          Note(
            uid: r.uid,
            summary: r.title,
            parentUid: r.parentUid,
            created: r.created,
          ),
      ]);

  _Ref _find(List<_Ref> refs, String id, {ItemKind? kind}) {
    final low = id.toLowerCase();
    var hits = refs
        .where(
          (r) =>
              (kind == null || r.kind == kind) && (r.uid == id || r.href == id),
        )
        .toList();
    if (hits.isEmpty) {
      hits = refs
          .where(
            (r) =>
                (kind == null || r.kind == kind) &&
                r.title.toLowerCase() == low,
          )
          .toList();
    }
    if (hits.isEmpty) throw ItemServiceException('no item matches "$id"');
    if (hits.length > 1) {
      throw ItemServiceException(
        '${hits.length} items match "$id": ${hits.map((h) => '${h.title} (${h.uid})').join(' | ')}',
      );
    }
    return hits.single;
  }

  /// Compact tree (to [maxDepth] levels, default 2) plus tag and status
  /// counts. [under] limits the tree to one folder or item.
  ///
  /// [project] (a folder name or uid directly under a Projects container)
  /// shows that project's subtree instead and adds [Overview.project] with the
  /// counts by status of the items inside it.
  Future<Overview> overview({
    int maxDepth = 2,
    String? under,
    String? project,
  }) async {
    // Status updates are structural: neither nodes nor counts here.
    final refs = [
      for (final r in await _load())
        if (!(r.raw is Note && isUpdate(r.raw as Note))) r,
    ];
    final tree = _tree(refs);
    _Ref? proj;
    if (project != null) {
      if (under != null) {
        throw ItemServiceException('use either project or under, not both');
      }
      final boxes = {
        for (final r in refs)
          if (r.raw is Note && isProjectsContainer(r.raw as Note)) r.uid,
      };
      final low = project.trim().toLowerCase();
      final hits = [
        for (final r in refs)
          if (r.raw is Note &&
              isFolderNote(r.raw as Note) &&
              boxes.contains(r.parentUid) &&
              (r.uid == project.trim() || r.title.toLowerCase() == low))
            r,
      ];
      if (hits.isEmpty) {
        throw ItemServiceException(
          'no project "$project" under Projects (call overview to list them)',
        );
      }
      if (hits.length > 1) {
        throw ItemServiceException(
          '${hits.length} projects match "$project": '
          '${hits.map((h) => '${h.title} (${h.uid})').join(' | ')}',
        );
      }
      proj = hits.single;
      under = proj.uid;
    }
    final byUid = {for (final r in refs) r.uid: r};
    OverviewNode node(NoteNode n, int depth) {
      final r = byUid[n.note.uid]!;
      final o = OverviewNode(
        r.kind,
        r.uid,
        r.title,
        r.status,
        r.raw is Note && isFolderNote(r.raw as Note),
      );
      if (depth >= maxDepth) {
        o.hiddenChildren = n.children.length;
      } else {
        for (final c in n.children) {
          o.children.add(node(c, depth + 1));
        }
      }
      return o;
    }

    final List<NoteNode> start;
    if (under == null) {
      start = tree.roots;
    } else {
      start = tree.find(_find(refs, under).uid)!.children;
    }
    final byKind = <String, int>{};
    final byStatus = <String, int>{};
    final byTag = <String, int>{};
    for (final r in refs) {
      byKind[r.kind.name] = (byKind[r.kind.name] ?? 0) + 1;
      final s = r.status;
      if (s != null) byStatus[s] = (byStatus[s] ?? 0) + 1;
      for (final t in r.tags) {
        if (t.startsWith('status-') || t == folderTag || t == projectsTag) {
          continue;
        }
        byTag[t] = (byTag[t] ?? 0) + 1;
      }
    }
    Map<String, Object?>? projectJson;
    if (proj != null) {
      final inside = tree.descendants(proj.uid).map((n) => n.uid).toSet();
      final counts = <String, int>{};
      var n = 0;
      for (final r in refs) {
        if (!inside.contains(r.uid)) continue;
        if (r.raw is Note && isFolderNote(r.raw as Note)) continue;
        n++;
        final s = r.status;
        if (s != null) counts[s] = (counts[s] ?? 0) + 1;
      }
      projectJson = {
        'uid': proj.uid,
        'title': proj.title,
        'items': n,
        'byStatus': counts,
      };
    }
    // Conventions: notes tagged `conventions`. Space level = not inside any
    // project; with a project, also those inside that project's folder.
    final boxes = {
      for (final r in refs)
        if (r.raw is Note && isProjectsContainer(r.raw as Note)) r.uid,
    };
    _Ref? projectOf(_Ref r) {
      var cur = r;
      for (var i = 0; i < 100; i++) {
        final pu = cur.parentUid;
        if (pu == null) return null;
        if (boxes.contains(pu)) return cur;
        final up = byUid[pu];
        if (up == null) return null;
        cur = up;
      }
      return null;
    }

    final conventions = <Map<String, Object?>>[];
    for (final r in refs) {
      if (r.raw is! Note || isFolderNote(r.raw as Note)) continue;
      if (!r.tags.contains(conventionsTag)) continue;
      final pr = projectOf(r);
      if (pr != null && pr.uid == r.uid) continue; // a Projects child itself
      if (pr != null && pr.uid != proj?.uid) continue;
      final parent = r.parentUid == null ? null : byUid[r.parentUid];
      conventions.add({
        'uid': r.uid,
        'title': r.title,
        'folder': parent?.title ?? '',
        if (pr != null) 'project': pr.title,
      });
    }
    return Overview(
      [for (final n in start) node(n, 1)],
      refs.length,
      byKind,
      byStatus,
      byTag,
      project: projectJson,
      conventions: conventions,
    );
  }

  /// Filtered, paged list without bodies. [under] is a folder (or any item)
  /// uid or title: everything below it. Folders are left out unless
  /// [includeFolders]. [card] true lists cards only (notes tagged
  /// [cardTag]); false leaves cards out of the notes (tasks and events are
  /// not affected). Status updates ([updateTag]) are left out unless [update]
  /// is true, which lists only them, newest first.
  Future<ItemPage> list({
    ItemKind? kind,
    String? tag,
    String? status,
    String? under,
    String? assignee,
    bool includeFolders = false,
    bool? card,
    bool? update,
    int limit = 50,
    int offset = 0,
  }) async {
    final refs = await _load(kind);
    // `none` lists the unassigned.
    final who = assignee == null ? null : cleanName(assignee);
    final unassigned = who == 'none';
    Set<String>? below;
    if (under != null) {
      final all = kind == null ? refs : await _load();
      below = _tree(all)
          .descendants(_find(all, under).uid)
          .map((n) => n.uid)
          .toSet();
    }
    final raw = status?.toLowerCase();
    final low = status == null ? null : canonicalStatus(status) ?? raw;
    final hits = refs.where((r) {
      if (!includeFolders &&
          r.raw is Note &&
          (isFolderNote(r.raw as Note) || isPersonalContainer(r.raw as Note))) {
        return false;
      }
      // Status updates only show when asked for ([update] true).
      final isU = r.raw is Note && isUpdate(r.raw as Note);
      if (update == true ? !isU : isU) return false;
      if (card != null) {
        final isC = r.raw is Note && isCard(r.raw as Note);
        if (card ? !isC : isC) return false;
      }
      if (tag != null && !r.tags.contains(tag)) return false;
      if (low != null && r.status != low && r.status != raw) return false;
      if (below != null && !below.contains(r.uid)) return false;
      if (who != null) {
        final a = assigneeOf(r._extra);
        if (unassigned ? a != null : a != who) return false;
      }
      return true;
    }).toList()
      ..sort((a, b) {
        // A status list is a board column: board order for notes and tasks
        // (rank first), events after them by creation.
        if (status != null) {
          final ba = a.boardItem, bb = b.boardItem;
          if (ba != null && bb != null) return compareBoardItems(ba, bb);
          if (ba != null) return -1;
          if (bb != null) return 1;
        }
        final c = update == true
            ? b.sortCreated.compareTo(a.sortCreated)
            : a.sortCreated.compareTo(b.sortCreated);
        if (c != 0) return c;
        final t = a.title.compareTo(b.title);
        return t != 0 ? t : a.uid.compareTo(b.uid);
      });
    final lim = limit.clamp(1, 500);
    final off = offset < 0 ? 0 : offset;
    return ItemPage(
      [for (final r in hits.skip(off).take(lim)) r.toData()],
      hits.length,
      off,
      lim,
    );
  }

  /// One item by uid, href or exact title.
  Future<ItemData> get(String id, {ItemKind? kind}) async =>
      _find(await _load(kind), id, kind: kind).toData();

  /// The board columns of the open collection's cards (notes tagged
  /// [cardTag]; plain status notes need `migrate-cards`), the same as the
  /// app's board: the fixed statuses in use ([allowedStatuses] order, aliases
  /// resolved), then one [otherStatusColumn] column for words outside the
  /// set, then the notes with no status at all. Each column is in board order
  /// ([compareBoardItems]), so the manual rank decides before priority and
  /// creation.
  Future<List<(String, List<PlanItem>)>> board({int limit = 500}) async {
    // list() caps a page at 500; walk the pages so no note is dropped.
    final items = <ItemData>[];
    for (var off = 0;;) {
      final page = await list(
        kind: ItemKind.note,
        includeFolders: false,
        card: true,
        limit: limit,
        offset: off,
      );
      items.addAll(page.items);
      off += page.items.length;
      if (!page.hasMore || page.items.isEmpty) break;
    }
    final by = <String, List<(PlanItem, BoardItem)>>{};
    for (final i in items) {
      final n = _noteOf(i);
      final pi = PlanItem.fromNote(n);
      final raw = pi.status;
      final key = raw == null ? noStatusColumn : statusColumnOf(raw);
      (by[key] ??= []).add((pi, BoardItem.note(n)));
    }
    final keys = [
      ...allowedStatuses.where(by.containsKey),
      if (by.containsKey(otherStatusColumn)) otherStatusColumn,
      if (by.containsKey(noStatusColumn)) noStatusColumn,
    ];
    return [
      for (final k in keys)
        (
          k,
          ([...by[k]!]..sort((a, b) => compareBoardItems(a.$2, b.$2)))
              .map((e) => e.$1)
              .toList(),
        ),
    ];
  }

  /// The note behind [i]: [list] leaves out the body's header lines but keeps
  /// the rank line in [ItemData.rank], which [compareBoardItems] needs.
  static Note _noteOf(ItemData i) {
    final n = Note(
      uid: i.uid,
      summary: i.title,
      description: i.body,
      categories: List.of(i.tags),
      created: i.created,
      lastModified: i.modified,
    );
    if (i.rank != null) n.rank = i.rank;
    return n;
  }

  String _newUid() =>
      '${_now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32).toRadixString(16)}@davdart';

  List<String> _cleanTags(Iterable<String> t) => {
        for (final x in t)
          if (x.trim().isNotEmpty) x.trim().replaceAll(',', '-'),
      }.toList();

  /// Creates an item. [due] and [priority] apply to tasks; [start], [end] and
  /// [location] to events (start required); [folder] makes a note a folder.
  /// [creator] (and [creatorKind], human or agent) records who made it.
  Future<ItemChange> create(
    ItemKind kind,
    String title, {
    String body = '',
    List<String> tags = const [],
    String? status,
    String? parent,
    bool folder = false,
    String? due,
    int? priority,
    String? start,
    String? end,
    String? location,
    String? writer,
    String? creator,
    String creatorKind = 'human',
    String? assignee,
    bool card = false,
    bool update = false,
    String? health,
    bool dryRun = false,
  }) async {
    if (title.trim().isEmpty) {
      throw ItemServiceException('title is empty: pass a short title');
    }
    if (card && (kind != ItemKind.note || folder)) {
      throw ItemServiceException(
        'a card is a note: use kind card, not a task, event or folder',
      );
    }
    if (kind == ItemKind.note) _checkHeader(body);
    if (update) {
      if (kind != ItemKind.note || folder || card || status != null) {
        throw ItemServiceException(
          'a status update is a note: use kind update, not a task, event, '
          'folder or card, and no status',
        );
      }
      if (parent == null) {
        throw ItemServiceException(
          'a status update belongs to a project: pass the project in parent',
        );
      }
      final pu = _find(await _load(), parent).uid;
      if (!ProjectIndex(await client.listNotes()).isProject(pu)) {
        throw ItemServiceException(
          '"$parent" is not a project: a status update goes directly under a '
          'project folder (a folder in Projects)',
        );
      }
      if (parseHealth(health) == null) {
        throw ItemServiceException(invalidHealthMessage(health));
      }
      body = formatUpdateBody(health!, body);
    } else if (health != null) {
      throw ItemServiceException('health applies to kind update only');
    }
    final who = _validAssignee(assignee, cleanName(creator ?? writer) ?? 'tm');
    if (folder && kind != ItemKind.note) {
      throw ItemServiceException(
        'only notes can be folders: use kind note with folder true',
      );
    }
    if (kind != ItemKind.task && due != null) {
      throw ItemServiceException(
        'due applies to tasks only: create a task, or put the date in the '
        'body or an event\'s start',
      );
    }
    if (kind == ItemKind.event && priority != null) {
      throw ItemServiceException(
        'priority applies to tasks and notes only: omit it for an event',
      );
    }
    if (kind != ItemKind.event &&
        (start != null || end != null || location != null)) {
      throw ItemServiceException(
        'start, end and location apply to events only',
      );
    }
    String? parentUid;
    if (parent != null) parentUid = _find(await _load(), parent).uid;
    final now = _now();
    final cats = _cleanTags([
      ...tags,
      if (folder) folderTag,
      if (card) cardTag,
      if (update) updateTag,
    ]);
    final uid = _newUid();
    final _Ref ref;
    var autoCard = false;
    switch (kind) {
      case ItemKind.note:
        final n = Note(
          uid: uid,
          summary: title,
          description: body,
          categories: cats,
          parentUid: parentUid,
          created: now,
          lastModified: now,
        );
        ref = _Ref(n);
        final st = status ?? (card ? cardDefaultStatus : null);
        if (st != null) _setStatus(ref, st, now);
        if (priority != null) _setNotePriority(n, priority);
        // Notes have no lifecycle: a status makes a note a card.
        if (!card && !folder && PlanItem.fromNote(n).status != null) {
          n.categories.add(cardTag);
          autoCard = true;
        }
      case ItemKind.task:
        final t = Task(
          uid: uid,
          summary: title,
          description: body,
          categories: cats,
          status: 'NEEDS-ACTION',
          priority: priority,
          due: due == null ? null : parseWhen(due),
          parentUid: parentUid,
          created: now,
          lastModified: now,
        );
        ref = _Ref(t);
        if (status != null) _setStatus(ref, status, now);
      case ItemKind.event:
        if (start == null) {
          throw ItemServiceException(
            'an event needs a start: pass start as YYYY-MM-DD or '
            'YYYY-MM-DDTHH:MM',
          );
        }
        final e = Event(
          uid: uid,
          summary: title,
          description: body,
          location: location ?? '',
          categories: cats,
          dtstart: parseWhen(start),
          dtend: end == null ? null : parseWhen(end),
          parentUid: parentUid,
          created: now,
          lastModified: now,
        );
        ref = _Ref(e);
        if (status != null) _setStatus(ref, status, now);
    }
    ref.stampWriter(writer);
    // Provenance: who created it, when known (see creator.dart).
    stampCreator(ref._extra, creator, creatorKind);
    if (who != null) setAssigneeLine(ref._extra, who);
    final desc = [
      'create ${folder ? 'folder' : card ? 'card' : update ? 'update' : kind.name} "$title"',
      if (autoCard) 'a note with a status is a card: created as a card',
      if (who != null) 'assignee: - -> $who',
    ];
    final by = cleanName(creator ?? writer) ?? 'tm';
    if (dryRun) {
      final d = ref.toData();
      final r = await _syncAssignInbox(d, null, who, by, true);
      return ItemChange('create', true, desc, d, inbox: r.$1);
    }
    _stamper(creator, writer).stamp(null, ref.raw, ref._extra);
    final c = clientFor(kind);
    final saved = (await ref.put(c, ref)).toData(c.collection);
    final r = await _syncAssignInbox(saved, null, who, by, false);
    return ItemChange('create', false, desc, saved, inbox: r.$1);
  }

  /// [validAssignee], as a service error.
  /// The alias `me` stands for [actor], the person making the change.
  static String? _validAssignee(String? name, String actor) {
    try {
      final v = validAssignee(name);
      return v == 'me' ? actor : v;
    } on FormatException catch (e) {
      throw ItemServiceException(
        '${e.message}. Use a short name without spaces; the members tool '
        'lists the names in use',
      );
    }
  }

  /// Names seen in this collection as assignee, creator or writer, sorted,
  /// each with the roles it was seen in (`assignee`, `creator`, `writer`).
  /// Names that could not be an assignee are left out.
  Future<Map<String, Set<String>>> seenNames() async {
    final out = <String, Set<String>>{};
    void add(String? raw, String role) {
      final n = cleanName(raw);
      if (n == null) return;
      try {
        if (validAssignee(n) != n) return;
      } on FormatException {
        return;
      }
      (out[n] ??= <String>{}).add(role);
    }

    for (final r in await _load()) {
      add(assigneeOf(r._extra), 'assignee');
      add(creatorOf(r._extra), 'creator');
      add(r.writer, 'writer');
    }
    return {for (final k in (out.keys.toList()..sort())) k: out[k]!};
  }

  /// Sets or clears (null or empty [name]) who an item is assigned to, for a
  /// note, task or event. [actor] (default [writer], else `tm`) is the
  /// person making the change. Assigning opens an inbox item for the new
  /// assignee (reason assigned, from [actor], pointing at the item, in the
  /// item's project when it has one); assigning to [actor] themself opens one
  /// too, as a reminder. Clearing or changing the assignee closes the previous
  /// assignee's open item for the item.
  Future<ItemChange> setAssignee(
    String id,
    String? name, {
    ItemKind? kind,
    String? writer,
    String? actor,
    bool dryRun = false,
  }) async {
    final next = _validAssignee(name, cleanName(actor ?? writer) ?? 'tm');
    String? prev;
    final c = await _edit(
      id,
      'assignee',
      kind,
      dryRun,
      (e, _) {
        prev = assigneeOf(e._extra);
        if (prev == next) return [];
        setAssigneeLine(e._extra, next);
        return ['assignee: ${prev ?? '-'} -> ${next ?? '-'}'];
      },
      writer,
      actor,
    );
    return _withAssignInbox(c, prev, next, actor ?? writer, dryRun);
  }

  Future<ItemChange> _withAssignInbox(
    ItemChange c,
    String? prev,
    String? next,
    String? actor,
    bool dryRun,
  ) async {
    final r = await _syncAssignInbox(
      c.item,
      prev,
      next,
      cleanName(actor) ?? 'tm',
      dryRun,
    );
    if (r.$1.isEmpty && r.$2.isEmpty) return c;
    return ItemChange(
      c.action,
      c.dryRun,
      c.changes,
      c.item,
      inbox: r.$1,
      inboxClosed: r.$2,
    );
  }

  /// The inbox side of an assignment change from [prev] to [next] by
  /// [actor] on [item], following [planAssignInbox]: closes the open items it
  /// names and opens one for [next] when the plan says so. Returns (opened,
  /// closed); nothing is written for [dryRun]. A repeat assignment of the same
  /// name still runs the plan, which is how a lost close gets repaired.
  Future<(List<InboxItem>, List<InboxItem>)> _syncAssignInbox(
    ItemData item,
    String? prev,
    String? next,
    String actor,
    bool dryRun,
  ) async {
    final thread = await _loadThread();
    final notes = {
      for (final n in thread)
        if (isInboxNote(n)) n.uid: n,
    };
    final plan = planAssignInbox(
      items: [for (final n in notes.values) InboxItem.fromNote(n)],
      targetUid: item.uid,
      prev: prev,
      next: next,
    );
    final opened = <InboxItem>[], closed = <InboxItem>[];
    for (final id in plan.close) {
      final n = notes[id];
      if (n == null) continue;
      closed.add(
        InboxItem.fromNote(
          dryRun ? n.copyWith(status: 'FINAL') : await _setClosed(n, true),
        ),
      );
    }
    if (plan.open) {
      // Built per new assignment (a rare, single write), not cached.
      String? project;
      try {
        project = _projectUidOf(
          ProjectIndex(
            await client.listNotes(),
            await clientFor(ItemKind.task).listTasks(),
            await clientFor(ItemKind.event).listEvents(),
          ),
          item,
        );
      } catch (_) {
        project = null;
      }
      final n = buildInboxNote(
        uid: _newUid(),
        title: assignNoticeTitle(
          actor: actor,
          recipient: next!,
          itemTitle: item.title,
        ),
        body: '',
        recipient: next,
        from: actor,
        reason: InboxReason.assigned,
        targetUid: item.uid,
        projectUid: project,
        now: _now(),
      );
      final saved = dryRun ? n : await client.putNote(n, touch: false);
      opened.add(InboxItem.fromNote(saved));
    }
    if (!dryRun && closed.isNotEmpty) await _purgeQuietly();
    return (opened, closed);
  }

  /// The project uid for [item]'s assignment notice. An item the index does
  /// not know yet (a dry-run create) is resolved from where it will live: the
  /// project above its parent, or itself when it is a folder created directly
  /// in a Projects container.
  static String? _projectUidOf(ProjectIndex idx, ItemData item) {
    final known = idx.projectOf(item.uid);
    if (known != null) return known.uid;
    final parent = item.parentUid;
    if (parent == null) return null;
    if (item.isFolder && idx.containers().any((c) => c.uid == parent)) {
      return item.uid;
    }
    return idx.projectOf(parent)?.uid;
  }

  Future<ItemChange> _edit(
    String id,
    String action,
    ItemKind? kind,
    bool dryRun,
    List<String> Function(_Ref edit, List<_Ref> all) apply, [
    String? writer,
    String? actor,
    String? revertOf,
  ]) async {
    final all = await _load(kind);
    final base = _find(all, id, kind: kind);
    final edit = base.clone();
    final changes = apply(edit, all);
    edit.stampWriter(writer);
    if (changes.isEmpty || dryRun) {
      return ItemChange(action, dryRun, changes, edit.toData());
    }
    final titles = {for (final r in all) r.uid: r.title};
    _stamper(actor, writer, revertOf).stamp(
      base.raw,
      edit.raw,
      edit._extra,
      labelOf: (u) => titles[u],
    );
    final c = clientFor(edit.kind);
    final saved = (await edit.put(c, base)).toData(c.collection);
    return ItemChange(action, false, changes, saved);
  }

  /// Changes title, body, location (events) or start and end (events).
  /// Null leaves a field as it is.
  Future<ItemChange> update(
    String id, {
    ItemKind? kind,
    String? title,
    String? body,
    String? location,
    String? start,
    String? end,
    String? assignee,
    String? actor,
    String? writer,
    bool dryRun = false,
  }) async {
    // Null leaves the assignee; an empty string clears it.
    final next = assignee == null
        ? null
        : _validAssignee(assignee, cleanName(actor ?? writer) ?? 'tm');
    String? prev;
    var changed = false;
    final c = await _edit(
      id,
      'update',
      kind,
      dryRun,
      (e, _) {
        final ch = <String>[];
        if (assignee != null) {
          prev = assigneeOf(e._extra);
          if (prev != next) {
            changed = true;
            setAssigneeLine(e._extra, next);
            ch.add('assignee: ${prev ?? '-'} -> ${next ?? '-'}');
          }
        }
        if (title != null && title != e.title) {
          ch.add('title: "${e.title}" -> "$title"');
          e.title = title;
        }
        if (body != null && body != e.body) {
          if (e.raw is Note) {
            _checkHeader(
              body,
              allow: PlanItem.fromNote(e.raw as Note).fields.keys.toSet(),
            );
          }
          ch.add('body: ${e.body.length} -> ${body.length} chars');
          _setBody(e, body);
          // Notes have no lifecycle: a status in the new header makes a plain
          // note a card, as choosing a status does (the tag follows).
          final raw = e.raw;
          if (raw is Note && !isStructuralNote(raw) && !isFolderNote(raw)) {
            final p = PlanItem.fromNote(raw);
            final line = p.fields['status'];
            final word = line == null ? null : p.status;
            // Only a known Board status converts; anything else stays text.
            if (word != null && canonicalStatus(word) != null) {
              p.setStatus(line!);
              if (!isCard(raw)) {
                raw.categories.add(cardTag);
                ch.add('a note with a status is a card: made a card');
              }
              p.apply();
            }
          }
        }
        final raw = e.raw;
        if (location != null || start != null || end != null) {
          if (raw is! Event) {
            throw ItemServiceException(
              'location, start and end apply to events only',
            );
          }
          if (location != null && location != raw.location) {
            ch.add('location: "${raw.location}" -> "$location"');
            raw.location = location;
          }
          if (start != null) {
            ch.add('start: ${raw.dtstart?.value} -> $start');
            raw.dtstart = parseWhen(start);
          }
          if (end != null) {
            ch.add('end: ${raw.dtend?.value} -> $end');
            raw.dtend = parseWhen(end);
            raw.duration = null;
          }
        }
        return ch;
      },
      writer,
      actor,
    );
    return changed || assignee != null
        ? _withAssignInbox(c, prev, next, actor ?? writer, dryRun)
        : c;
  }

  /// Sets the body. A note keeps the managed header lines (priority,
  /// status) the new body does not carry.
  static void _checkHeader(String body, {Set<String> allow = const {}}) {
    try {
      checkHeaderKeys(body, allow: allow);
    } on FormatException catch (x) {
      throw ItemServiceException(x.message);
    }
  }

  static void _setBody(_Ref e, String body) {
    final raw = e.raw;
    if (raw is Note) {
      final old = PlanItem.fromNote(raw).fields;
      raw.description = body;
      final p = PlanItem.fromNote(raw);
      for (final k in const ['priority', 'status', 'health', 'due']) {
        if (old[k] != null && !p.fields.containsKey(k)) {
          p.fields[k] = old[k]!;
        }
      }
      p.apply();
    } else {
      e.body = body;
    }
  }

  /// Puts [v] (the text [activityFieldValue] gives) into [field] of [e].
  static void _applyField(_Ref e, String field, String? v, DateTime now) {
    switch (field) {
      case 'title':
        e.title = v ?? '';
      case 'body':
        _setBody(e, v ?? '');
      case 'status':
        _setStatus(e, v, now);
      case 'due':
        if (e.raw is! Task) throw ItemServiceException('due is for tasks');
        (e.raw as Task).due = _restoreDate(v);
      case 'priority':
        final n = v == null ? null : int.tryParse(v);
        switch (e.raw) {
          case Task t:
            t.priority = n;
          case Note n2:
            _setNotePriority(n2, n);
          default:
            throw ItemServiceException('events have no priority');
        }
      case 'tags':
        e.tags = [
          ...e.tags.where(
            (x) => x.startsWith('status-') || x.startsWith('kind-'),
          ),
          if (v != null && v.isNotEmpty) ...v.split(','),
        ];
      case 'parent':
        e.parentUid = v;
      case 'assignee':
        setAssigneeLine(e._extra, v);
      case 'location' || 'start' || 'end':
        final ev = e.raw;
        if (ev is Task && field == 'start') {
          ev.dtstart = _restoreDate(v);
          return;
        }
        if (ev is! Event) {
          throw ItemServiceException('$field applies to events only');
        }
        if (field == 'location') {
          ev.location = v ?? '';
        } else if (field == 'start') {
          ev.dtstart = _restoreDate(v);
        } else {
          ev.dtend = _restoreDate(v);
          ev.duration = null;
        }
      default:
        throw ItemServiceException('cannot restore "$field"');
    }
  }

  /// Restores the previous value of the fields entry [entryId] changed. When
  /// the item no longer has the entry's new value in one of them, nothing is
  /// written and the result carries the conflict ("changed since"); call
  /// again with [force] to override. Not covered: deleted items (the delete is
  /// final), comments, values over [activityValueMax] characters. The
  /// revert is itself in the item's trail (and revertable).
  Future<RevertResult> revert(
    String entryId, {
    String? actor,
    String? writer,
    bool force = false,
    bool dryRun = false,
  }) async {
    final all = await _load();
    ActivityEntry? entry;
    _Ref? hit;
    for (final r in all) {
      for (final e in activityOf(r._extra, r.uid)) {
        if (e.id == entryId) {
          entry = e;
          hit = r;
        }
      }
    }
    if (entry == null || hit == null) {
      throw ItemServiceException(
        'no activity entry $entryId (the item may be deleted: deleted '
        'items cannot be restored)',
      );
    }
    final why = entry.notRevertableReason;
    if (why != null) throw ItemServiceException('cannot revert: $why');
    final now = hit.toData();
    final conflict = [
      for (final c in entry.changes)
        if (activityFieldValue(now, c.field) != c.newValue)
          ActivityChange(c.field, activityFieldValue(now, c.field), c.newValue),
    ];
    if (conflict.isNotEmpty && !force) {
      return RevertResult(
        entry: entry,
        reverted: false,
        conflict: conflict,
        dryRun: dryRun,
      );
    }
    final rc = await _edit(
      entry.uid,
      'revert',
      null,
      dryRun,
      (e, all) {
        final ch = <String>[];
        for (final x in entry!.changes) {
          if (x.field == 'parent' && !_tree(all).canMove(e.uid, x.oldValue)) {
            throw ItemServiceException('cannot move "${e.title}" back there');
          }
          _applyField(e, x.field, x.oldValue, _now());
          ch.add('${x.field}: ${x.newValue ?? '-'} -> ${x.oldValue ?? '-'}');
        }
        return ch;
      },
      writer,
      actor,
      entry.id,
    );
    final asg = entry.changes.where((x) => x.field == 'assignee').firstOrNull;
    if (asg != null && !dryRun) {
      // Same inbox sync as a normal assign: the previous assignee's item
      // closes, the restored assignee's opens.
      await _withAssignInbox(
        rc,
        now.assignee,
        asg.oldValue,
        actor ?? writer,
        false,
      );
    }
    return RevertResult(
      entry: entry,
      reverted: !dryRun,
      conflict: conflict,
      dryRun: dryRun,
    );
  }

  /// Moves an item under [parent] (uid or title), or to the top level when
  /// [parent] is null. Refuses a move that would make a loop.
  Future<ItemChange> move(
    String id,
    String? parent, {
    String? writer,
    bool dryRun = false,
  }) =>
      _edit(id, 'move', null, dryRun, (e, all) {
        final target = parent == null ? null : _find(all, parent);
        if (!_tree(all).canMove(e.uid, target?.uid)) {
          throw ItemServiceException(
            'cannot move "${e.title}" under "${target?.title}"',
          );
        }
        if (e.parentUid == target?.uid) return [];
        final from = e.parentUid;
        e.parentUid = target?.uid;
        return ['parent: ${from ?? 'top'} -> ${target?.uid ?? 'top'}'];
      }, writer);

  /// Replaces ([set]), adds to ([add]) or removes from ([remove]) the tags.
  /// Status tags are managed by [setStatus]; this leaves them alone unless
  /// named explicitly.
  Future<ItemChange> setTags(
    String id, {
    List<String>? set,
    List<String> add = const [],
    List<String> remove = const [],
    ItemKind? kind,
    String? writer,
    bool dryRun = false,
  }) =>
      _edit(id, 'tags', kind, dryRun, (e, _) {
        final before = List.of(e.tags);
        bool reserved(String x) => x.startsWith('kind-');
        for (final x in [..._cleanTags(add), ..._cleanTags(remove)]) {
          if (reserved(x)) {
            throw ItemServiceException(
              '"$x" cannot be added or removed with '
              'tags: kind-* tags ($folderTag, $projectsTag, $personalTag, '
              '$viewTag, $cardTag) decide what a note is. Use create '
              '--folder or --kind card, or convert (or the Projects and '
              'Personal actions in the app) instead',
            );
          }
        }
        for (final x in _cleanTags(set ?? const [])) {
          if (reserved(x) && !before.contains(x)) {
            throw ItemServiceException(
              '"$x" cannot be set with tags: '
              'kind-* tags decide what a note is',
            );
          }
        }
        var t = set == null
            ? List.of(before)
            : [
                ..._cleanTags(set).where((x) => !reserved(x)),
                ...before.where((x) => x.startsWith('status-') || reserved(x)),
              ];
        for (final a in _cleanTags(add)) {
          if (!t.contains(a)) t.add(a);
        }
        t.removeWhere(remove.contains);
        t = t.toSet().toList();
        if (_same(t, before)) return [];
        e.tags = t;
        return ['tags: ${before.join(',')} -> ${t.join(',')}'];
      }, writer);

  static bool _same(List<String> a, List<String> b) =>
      a.length == b.length && a.toSet().containsAll(b);

  static void _setStatus(_Ref e, String? word, DateTime now) {
    var w = word?.trim().toLowerCase();
    if (w != null && w.isNotEmpty) {
      w = canonicalStatus(w);
      if (w == null) {
        throw ItemServiceException(
          'unknown status "${word!.trim()}"; '
          'allowed: ${allowedStatuses.join(', ')}',
        );
      }
    }
    switch (e.raw) {
      case Task t:
        if (w == null || w.isEmpty) {
          throw ItemServiceException(
            'a task always has a status: pass one of '
            '${allowedStatuses.join(', ')}',
          );
        }
        t.setBoardStatus(w, now);
      case Note n:
        final p = PlanItem.fromNote(n);
        if (w == null || w.isEmpty) {
          p.clearStatus();
        } else if (p.statusLine != null) {
          p.setStatus(w);
        } else {
          n.categories
            ..removeWhere((c) => c.startsWith('status-'))
            ..add('status-$w');
        }
        p.apply();
      default:
        final ev = e.raw as Event;
        ev.categories.removeWhere((c) => c.startsWith('status-'));
        if (w != null && w.isNotEmpty) ev.categories.add('status-$w');
    }
  }

  /// Makes the note [id] a card ([toCard] true: adds [cardTag], and gives it
  /// [cardDefaultStatus] when it has no status) or a plain note again (removes
  /// the tag; the status stays). Notes only; folders and system notes are
  /// refused. Nothing is written when it already is that kind.
  Future<ItemChange> convert(
    String id, {
    required bool toCard,
    String? writer,
    bool dryRun = false,
  }) =>
      _edit(id, 'convert', ItemKind.note, dryRun, (e, _) {
        final n = e.raw as Note;
        if (isStructuralNote(n) || isProjectsContainer(n)) {
          throw ItemServiceException(
            '"${e.title}" is a folder or system note, not a note or card',
          );
        }
        if (isCard(n) == toCard) return [];
        final ch = [toCard ? 'kind: note -> card' : 'kind: card -> note'];
        if (toCard) {
          e.tags = [...e.tags, cardTag];
          if (e.status == null) {
            _setStatus(e, cardDefaultStatus, _now());
            ch.add('status: - -> $cardDefaultStatus');
          }
        } else {
          e.tags = [...e.tags.where((x) => x != cardTag)];
          // Notes have no lifecycle: the status goes, so migrate-cards never
          // makes it a card again.
          final before = e.status;
          if (before != null) {
            _setStatus(e, null, _now());
            ch.add('status: $before -> -');
          }
        }
        return ch;
      }, writer);

  /// The notes that should be cards (a status, not a folder or system note,
  /// not a card yet), as [cardMigrationCandidates] decides. Read-only.
  Future<List<ItemData>> cardCandidates() async {
    final refs = await _load(ItemKind.note);
    final hit = {
      for (final n in cardMigrationCandidates(
        [for (final r in refs) r.raw as Note],
      ))
        n.uid,
    };
    return [
      for (final r in refs)
        if (hit.contains(r.uid)) r.toData(),
    ];
  }

  /// Tags every [cardCandidates] note as a card (one write each). With
  /// [dryRun] nothing is written. Returns the candidates.
  Future<List<ItemData>> migrateCards({
    String? writer,
    bool dryRun = false,
  }) async {
    final hit = await cardCandidates();
    if (!dryRun) {
      for (final i in hit) {
        await convert(i.uid, toCard: true, writer: writer);
      }
    }
    return hit;
  }

  /// Sets the board status word. Tasks keep STATUS, percent and completion
  /// in step (via [Task.setBoardStatus]); notes and events use `status-*`
  /// tags (and the body header of a plan note). A null [status] clears it
  /// (not for tasks).
  Future<ItemChange> setStatus(
    String id,
    String? status, {
    ItemKind? kind,
    String? writer,
    bool dryRun = false,
  }) =>
      _edit(id, 'status', kind, dryRun, (e, _) {
        final before = e.status;
        final ch = <String>[];
        final raw = e.raw;
        if (raw is Note && !isStructuralNote(raw) && !isFolderNote(raw)) {
          final clearing = status == null || status.trim().isEmpty;
          if (isCard(raw) && clearing) {
            throw ItemServiceException(
              'a card always has a status: use convert --to note to make it a '
              'note without one',
            );
          }
          if (!isCard(raw) && !clearing) {
            // Notes have no lifecycle: a status makes a note a card.
            e.tags = [...e.tags, cardTag];
            ch.add('kind: note -> card');
          }
        }
        _setStatus(e, status, _now());
        final after = e.status;
        if (before != after) {
          ch.add('status: ${before ?? '-'} -> ${after ?? '-'}');
        }
        return ch;
      }, writer);

  /// Sets the due date of a task ([due] null clears it), or of a card (a
  /// note: the `due: YYYY-MM-DD` header line; null removes it).
  Future<ItemChange> setDue(
    String id,
    String? due, {
    ItemKind? kind,
    String? writer,
    bool dryRun = false,
  }) =>
      _edit(id, 'due', kind ?? ItemKind.task, dryRun, (e, _) {
        final raw = e.raw;
        if (raw is Note) {
          if (!isCard(raw)) {
            throw ItemServiceException(
              'due applies to tasks and cards only; "${e.title}" is a note',
            );
          }
          final p = PlanItem.fromNote(raw);
          final cur = p.fields['due'];
          if (due == null) {
            p.setDue(null);
          } else {
            final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(due);
            final d = m == null
                ? null
                : DateTime.utc(
                    int.parse(m[1]!),
                    int.parse(m[2]!),
                    int.parse(m[3]!),
                  );
            if (d == null || d.month != int.parse(m![2]!)) {
              throw ItemServiceException(
                'a card due is YYYY-MM-DD (or none): $due',
              );
            }
            p.setDue(d);
          }
          if (cur == p.fields['due']) return [];
          p.apply();
          return ['due: ${cur ?? '-'} -> ${p.fields['due'] ?? '-'}'];
        }
        if (raw is! Task) {
          throw ItemServiceException('due applies to tasks and cards only');
        }
        final t = raw;
        final nd = due == null ? null : parseWhen(due);
        if (nd == t.due) return [];
        final ch = ['due: ${t.due?.value ?? '-'} -> ${nd?.value ?? '-'}'];
        t.due = nd;
        return ch;
      }, writer);

  /// Sets a note's `priority` body field from a task-style number (1-4 high,
  /// 5 medium, 6-9 low; null or 0 clears it).
  static void _setNotePriority(Note n, int? priority) {
    final p = PlanItem.fromNote(n)..setPriority(priorityWordOf(priority));
    p.apply();
  }

  /// Sets the priority of a task or note (1 highest .. 9 lowest; null clears
  /// it). A note keeps it as a `priority: high|medium|low` body line (1-4 high,
  /// 5 medium, 6-9 low; 1, 5 and 9 are what it reads back as).
  Future<ItemChange> setPriority(
    String id,
    int? priority, {
    ItemKind? kind,
    String? writer,
    bool dryRun = false,
  }) {
    if (priority != null && (priority < 0 || priority > 9)) {
      throw ItemServiceException(
        'priority is 0..9 (1-4 high, 5 medium, 6-9 low; 0 or -1 clears)',
      );
    }
    return _edit(id, 'priority', kind, dryRun, (e, _) {
      switch (e.raw) {
        case Task t:
          if (t.priority == priority) return [];
          final ch = ['priority: ${t.priority ?? '-'} -> ${priority ?? '-'}'];
          t.priority = priority;
          return ch;
        case Note n:
          final before = PlanItem.fromNote(n).priority;
          final after = notePriorities[priorityWordOf(priority)];
          if (before == after) return [];
          _setNotePriority(n, priority);
          return ['priority: ${before ?? '-'} -> ${after ?? '-'}'];
        default:
          throw ItemServiceException(
            'priority applies to tasks and notes only; "${e.title}" is an event',
          );
      }
    }, writer);
  }

  /// Puts a note or task at a place in its status column (the board order of
  /// [compareBoardItems]): exactly one of [top], [bottom], [before] (an item
  /// in the same column), [after], or [clear] (drop its manual rank so
  /// priority and due decide again). Rank only exists inside a status. Like
  /// the app's drag, this may also write neighbours (unranked cards above the
  /// spot, or a re-spread of the column). Returns the column order after.
  Future<RankChange> rankItem(
    String id, {
    bool top = false,
    bool bottom = false,
    String? before,
    String? after,
    bool clear = false,
    String? writer,
    bool dryRun = false,
  }) async {
    final n = [
      top,
      bottom,
      before != null,
      after != null,
      clear,
    ].where((x) => x).length;
    if (n != 1) {
      throw ItemServiceException(
        'rank needs exactly one of top, bottom, before, after, clear',
      );
    }
    final all = await _load();
    final base = _find(all, id);
    final bi = base.boardItem;
    if (bi == null) {
      throw ItemServiceException(
        'rank applies to notes and tasks only; "${base.title}" is an event',
      );
    }
    if (base.raw is Note && isFolderNote(base.raw as Note)) {
      throw ItemServiceException(
        'rank applies to notes and tasks, not folders; "${base.title}" is a folder',
      );
    }
    final st = base.status;
    if (st == null) {
      throw ItemServiceException(
        'cannot rank "${base.title}": it has no status (rank orders a status column)',
      );
    }
    String col(String s) => canonicalStatus(s) ?? s;
    final column = <_Ref>[
      for (final r in all)
        if (r.boardItem != null &&
            r.status != null &&
            col(r.status!) == col(st) &&
            !(r.raw is Note && isFolderNote(r.raw as Note)))
          r,
    ]..sort((a, b) => compareBoardItems(a.boardItem!, b.boardItem!));
    final others = [
      for (final r in column)
        if (r.uid != base.uid) r,
    ];
    _Ref sibling(String q) {
      final r = _find(all, q);
      if (r.uid == base.uid) {
        throw ItemServiceException(
          'cannot place "${base.title}" relative to itself',
        );
      }
      if (!others.any((o) => o.uid == r.uid)) {
        throw ItemServiceException(
          '"${r.title}" is not in the ${col(st)} column with "${base.title}"',
        );
      }
      return r;
    }

    final Map<String, double?> plan;
    if (clear) {
      plan = {base.uid: null};
    } else {
      final int at;
      if (top) {
        at = 0;
      } else if (bottom) {
        at = others.length;
      } else if (before != null) {
        at = others.indexWhere((o) => o.uid == sibling(before).uid);
      } else {
        at = others.indexWhere((o) => o.uid == sibling(after!).uid) + 1;
      }
      plan = planRanks([for (final o in others) (o.uid, o.rank)], at, base.uid);
    }
    final byUid = {for (final r in column) r.uid: r};
    final edits = <_Ref, _Ref>{}; // original -> edited clone
    final changes = <String>[];
    for (final e in plan.entries) {
      final orig = byUid[e.key]!;
      if (orig.rank == e.value) continue;
      final c = orig.clone()..rank = e.value;
      edits[orig] = c;
      changes.add(
        '${orig.title}: rank ${orig.rank ?? '-'} -> ${e.value ?? '-'}',
      );
    }
    for (final c in edits.values) {
      c.stampWriter(writer);
    }
    final after0 = [for (final r in column) edits[r] ?? r]
      ..sort((a, b) => compareBoardItems(a.boardItem!, b.boardItem!));
    if (!dryRun) {
      for (final en in edits.entries) {
        await en.value.put(clientFor(en.key.kind), en.key);
      }
    }
    return RankChange(dryRun, col(st), changes, [
      for (final r in after0) RankedItem(r.uid, r.title, r.rank),
    ]);
  }

  /// Deletes an item. With [adoptChildren] (default) its children move up to
  /// its own parent first, so none are left dangling.
  Future<ItemChange> delete(
    String id, {
    ItemKind? kind,
    bool adoptChildren = true,
    String? writer,
    String? actor,
    bool dryRun = false,
  }) async {
    final all = await _load();
    final ref = _find(all, id, kind: kind);
    bool isUpd(_Ref r) => r.raw is Note && isUpdate(r.raw as Note);
    // A project's status updates go with it, like comments.
    final updates =
        all.where((r) => r.parentUid == ref.uid && isUpd(r)).toList();
    final kids = adoptChildren
        ? all.where((r) => r.parentUid == ref.uid && !isUpd(r)).toList()
        : <_Ref>[];
    final changes = [
      'delete ${ref.kind.name} "${ref.title}"',
      for (final k in kids) 'move "${k.title}" to ${ref.parentUid ?? 'top'}',
    ];
    final thread = await _loadThread();
    final comments = [
      for (final n in thread)
        if (isCommentNote(n) && _pointsAt(n, ref.uid)) n,
    ];
    final openInbox = [
      for (final n in thread)
        if (isInboxNote(n) &&
            n.status?.toUpperCase() != 'FINAL' &&
            extraValue(n.extraLines, commentTargetProperty) == ref.uid)
          n,
    ];
    final assigned = [
      for (final n in thread)
        if (isInboxNote(n) &&
            extraValue(n.extraLines, inboxProjectProperty) == ref.uid)
          n,
    ];
    if (assigned.isNotEmpty) {
      changes.add('unassign ${assigned.length} inbox item(s) from the project');
    }
    if (updates.isNotEmpty) {
      changes.add('delete ${updates.length} status update(s)');
    }
    if (comments.isNotEmpty) {
      changes.add('delete ${comments.length} comment(s)');
    }
    if (openInbox.isNotEmpty) {
      changes.add('close ${openInbox.length} inbox item(s)');
    }
    if (!dryRun) {
      for (final k in kids) {
        final edit = k.clone()..parentUid = ref.parentUid;
        edit.stampWriter(writer);
        await edit.put(clientFor(k.kind), k);
      }
      // Comments and inbox items first: if the target delete then fails, a
      // retry still finds the target.
      for (final c in comments) {
        await client.deleteNote(c);
      }
      for (final u in updates) {
        await u.delete(clientFor(u.kind));
      }
      for (final n in openInbox) {
        await _setClosed(n, true);
      }
      for (final n in assigned) {
        await _putProject(n, null);
      }
      await ref.delete(clientFor(ref.kind));
    }
    return ItemChange('delete', dryRun, changes, ref.toData());
  }

  // ---- comments and inbox ----

  /// The target of a comment or inbox item: an item of this collection found
  /// like any other id, or, with [external], a bare uid of an item that lives
  /// elsewhere (an event in another collection).
  Future<({String uid, String title, bool local, bool asParent})> _target(
    String id,
    bool external,
  ) async {
    try {
      final r = _find(await _load(), id);
      return (
        uid: r.uid,
        title: r.title,
        local: true,
        asParent: r.kind != ItemKind.event,
      );
    } on ItemServiceException catch (x) {
      if (!external || !x.message.startsWith('no item matches')) rethrow;
      return (uid: id, title: id, local: false, asParent: false);
    }
  }

  Future<Note> _findThread(
    String id,
    bool Function(Note) isKind,
    String what,
  ) async {
    final hits = [
      for (final n in await _loadThread())
        if (isKind(n) && (n.uid == id || n.href == id)) n,
    ];
    if (hits.isEmpty) throw ItemServiceException('no $what matches "$id"');
    return hits.first;
  }

  /// Writes a comment or inbox note with the service clock as its change
  /// time (the client would stamp the wall clock), merging once on a lost
  /// race like [_Ref.put].
  Future<Note> _putThread(Note edit, Note base) async {
    try {
      return await client.putNote(edit, touch: false);
    } on ConflictException {
      final remote = await client.getNote(edit.href!);
      final m = mergeNotes(base, edit, remote).note
        ..lastModified = edit.lastModified;
      return client.putNote(m, touch: false);
    }
  }

  Future<Note> _setClosed(Note base, bool closed) {
    final edit = base.copyWith(
      status: closed ? 'FINAL' : 'DRAFT',
      lastModified: _now(),
    );
    return _putThread(edit, base);
  }

  /// Comments on [target] (uid, href or title of an item here; with
  /// [external] any uid), oldest first.
  Future<List<Comment>> listComments(
    String target, {
    bool external = false,
  }) async {
    final t = await _target(target, external);
    return [
      for (final n in await _loadThread())
        if (isCommentNote(n) && _pointsAt(n, t.uid)) Comment.fromNote(n),
    ]..sort(_byCreated);
  }

  static int _byCreated(Comment a, Comment b) {
    final c = (a.created ?? DateTime.utc(1970)).compareTo(
      b.created ?? DateTime.utc(1970),
    );
    return c != 0 ? c : a.uid.compareTo(b.uid);
  }

  /// The target and its comments, for a front-end that shows both. The item
  /// is null for an [external] target.
  Future<CommentThread> getThread(
    String target, {
    bool external = false,
  }) async {
    final t = await _target(target, external);
    final item = t.local ? await get(t.uid) : null;
    return CommentThread(item, await listComments(t.uid, external: true));
  }

  /// Adds a comment by [author] on [target]. Every recipient in [mentions]
  /// and every `@name` in [body] (the author included) gets one inbox item
  /// (reason mention) pointing at the target and the comment.
  Future<CommentResult> addComment(
    String target,
    String body, {
    String? author,
    String authorKind = 'human',
    List<String> mentions = const [],
    bool external = false,
    bool dryRun = false,
  }) async {
    if (body.trim().isEmpty) throw ItemServiceException('comment is empty');
    if (!authorKinds.contains(authorKind)) {
      throw ItemServiceException(
        'author kind must be ${authorKinds.join(' or ')}',
      );
    }
    final who = cleanName(author) ?? 'tm';
    final t = await _target(target, external);
    final now = _now();
    final to = _recipients([...mentions, ...mentionsIn(body)], who);
    final note = buildCommentNote(
      uid: _newUid(),
      targetUid: t.uid,
      asParent: t.asParent,
      author: who,
      authorKind: authorKind,
      body: body,
      mentions: to,
      now: now,
    );
    final saved = dryRun ? note : await client.putNote(note, touch: false);
    final notified = await _notify(
      to,
      who,
      t.title,
      t.uid,
      saved.uid,
      body,
      dryRun,
    );
    return CommentResult('add', dryRun, Comment.fromNote(saved), notified);
  }

  static List<String> _recipients(Iterable<String> names, String author) => [
        for (final n in {...names.map(cleanName).nonNulls})
          if (n != reservedRecipient) n,
      ];

  Future<List<InboxItem>> _notify(
    List<String> recipients,
    String author,
    String targetTitle,
    String targetUid,
    String commentUid,
    String body,
    bool dryRun,
  ) async {
    final out = <InboxItem>[];
    for (final r in recipients) {
      final n = buildInboxNote(
        uid: _newUid(),
        title: '@$author mentioned you on "$targetTitle"',
        body: body,
        recipient: r,
        from: author,
        reason: InboxReason.mention,
        targetUid: targetUid,
        commentUid: commentUid,
        now: _now(),
      );
      out.add(
        InboxItem.fromNote(dryRun ? n : await client.putNote(n, touch: false)),
      );
    }
    return out;
  }

  void _ownOnly(String? actor, Comment c, String verb) {
    final a = cleanName(actor);
    if (a != null && a != c.author) {
      throw ItemServiceException(
        'only the author (${c.author}) can $verb this comment; '
        'you are $a',
      );
    }
  }

  /// Changes a comment's body and adds [mentions]. With [actor] only the
  /// author may do it. A recipient not mentioned before (by the stored list
  /// or an earlier edit) gets an inbox item; earlier mentions are kept.
  Future<CommentResult> editComment(
    String id, {
    String? body,
    List<String> mentions = const [],
    String? actor,
    bool dryRun = false,
  }) async {
    final base = await _findThread(id, isCommentNote, 'comment');
    final old = Comment.fromNote(base);
    _ownOnly(actor, old, 'edit');
    final text = body ?? old.body;
    if (text.trim().isEmpty) throw ItemServiceException('comment is empty');
    final all = _recipients([
      ...old.mentions,
      ...mentions,
      ...mentionsIn(text),
    ], old.author);
    final fresh = [
      for (final m in all)
        if (!old.mentions.contains(m)) m,
    ];
    final edit = base.copyWith(description: text, lastModified: _now());
    setExtraValues(edit.extraLines, commentMentionProperty, all);
    final changed = text != old.body || fresh.isNotEmpty;
    final saved = dryRun || !changed ? edit : await _putThread(edit, base);
    final titleOf = {for (final r in await _load()) r.uid: r.title};
    final notified = changed
        ? await _notify(
            fresh,
            old.author,
            titleOf[old.targetUid] ?? old.targetUid,
            old.targetUid,
            old.uid,
            text,
            dryRun,
          )
        : <InboxItem>[];
    return CommentResult(
      'edit',
      dryRun,
      Comment.fromNote(changed ? saved : base),
      notified,
    );
  }

  /// Deletes a comment (with [actor], only its author may). Inbox items that
  /// point at the comment are closed.
  Future<CommentResult> deleteComment(
    String id, {
    String? actor,
    bool dryRun = false,
  }) async {
    final base = await _findThread(id, isCommentNote, 'comment');
    final c = Comment.fromNote(base);
    _ownOnly(actor, c, 'delete');
    if (!dryRun) {
      for (final n in await _loadThread()) {
        if (isInboxNote(n) &&
            n.status?.toUpperCase() != 'FINAL' &&
            extraValue(n.extraLines, inboxCommentProperty) == base.uid) {
          await _setClosed(n, true);
        }
      }
      await client.deleteNote(base);
    }
    return CommentResult('delete', dryRun, c, const []);
  }

  /// Adds an inbox item for [recipient], from [from]. [reason] defaults to
  /// captured when the item is for its creator, else notify. [target] is an
  /// item the entry points at (uid, href or title; with [external] any uid).
  /// Also purges closed items past [inboxKeepDays].
  Future<InboxChange> addInboxItem(
    String title, {
    String body = '',
    String? recipient,
    String? from,
    InboxReason? reason,
    String? target,
    String? commentUid,
    String? project,
    bool external = false,
    bool dryRun = false,
  }) async {
    if (title.trim().isEmpty) throw ItemServiceException('title is empty');
    final f = cleanName(from) ?? 'tm';
    final r = cleanName(recipient) ?? f;
    if (r == reservedRecipient) {
      throw ItemServiceException(
        '"$reservedRecipient" is reserved (it means everyone in a listing)',
      );
    }
    final t = target == null ? null : await _target(target, external);
    final proj = project == null ? null : await _projectUid(project);
    final n = buildInboxNote(
      uid: _newUid(),
      title: title.trim(),
      body: body,
      recipient: r,
      from: f,
      reason: reason ?? (r == f ? InboxReason.captured : InboxReason.notify),
      targetUid: t?.uid,
      commentUid: commentUid,
      projectUid: proj,
      now: _now(),
    );
    if (dryRun) return InboxChange('add', true, InboxItem.fromNote(n));
    final saved = await client.putNote(n, touch: false);
    await _purgeQuietly();
    return InboxChange('add', false, InboxItem.fromNote(saved));
  }

  /// Inbox items, newest first. [recipient] limits to one person (case
  /// ignored); closed items are left out unless [includeClosed]; [reason]
  /// limits to one reason.
  Future<List<InboxItem>> listInbox({
    String? recipient,
    bool includeClosed = false,
    InboxReason? reason,
  }) async {
    final who = cleanName(recipient);
    return [
      for (final n in await _loadThread())
        if (isInboxNote(n)) InboxItem.fromNote(n),
    ]
        .where(
          (i) =>
              (who == null || i.recipient == who) &&
              (includeClosed || !i.closed) &&
              (reason == null || i.reason == reason),
        )
        .toList()
      ..sort((a, b) {
        final c = (b.created ?? DateTime.utc(1970)).compareTo(
          a.created ?? DateTime.utc(1970),
        );
        return c != 0 ? c : b.uid.compareTo(a.uid);
      });
  }

  /// The uid of the project folder [id] names (uid, href or exact title,
  /// case ignored). Throws when it is not a project.
  Future<String> _projectUid(String id) async {
    final idx = ProjectIndex(await client.listNotes());
    final low = id.trim().toLowerCase();
    final hits = [
      for (final p in idx.projects())
        if (p.uid == id || p.href == id) p,
    ];
    if (hits.isEmpty) {
      hits.addAll([
        for (final p in idx.projects())
          if (p.summary.trim().toLowerCase() == low) p,
      ]);
    }
    if (hits.isEmpty) throw ItemServiceException('no project matches "$id"');
    if (hits.length > 1) {
      throw ItemServiceException(
        'several projects match "$id": '
        '${hits.map((p) => p.uid).join(', ')}; use the uid',
      );
    }
    return hits.first.uid;
  }

  Future<Note> _putProject(Note base, String? projectUid) {
    final edit = base.copyWith(lastModified: _now());
    setExtraValue(edit.extraLines, inboxProjectProperty, projectUid);
    return _putThread(edit, base);
  }

  /// Assigns an inbox item to [project] (uid, href or title of a project
  /// folder), or unassigns it when [project] is null.
  Future<InboxChange> assignInbox(
    String id, {
    String? project,
    bool dryRun = false,
  }) async {
    final base = await _findThread(id, isInboxNote, 'inbox item');
    final was = InboxItem.fromNote(base);
    final pu = project == null ? null : await _projectUid(project);
    final action = pu == null ? 'unassign' : 'assign';
    if (was.projectUid == pu) return InboxChange(action, dryRun, was);
    if (dryRun) {
      final n = base.copyWith();
      setExtraValue(n.extraLines, inboxProjectProperty, pu);
      return InboxChange(action, true, InboxItem.fromNote(n));
    }
    return InboxChange(
      action,
      false,
      InboxItem.fromNote(await _putProject(base, pu)),
    );
  }

  /// Closes an inbox item (it stays for [inboxKeepDays] days, then is purged).
  Future<InboxChange> closeInbox(String id, {bool dryRun = false}) =>
      _setInbox(id, true, dryRun);

  /// Reopens a closed inbox item.
  Future<InboxChange> reopenInbox(String id, {bool dryRun = false}) =>
      _setInbox(id, false, dryRun);

  /// Deletes one inbox item, open or closed, for good (a person's own act:
  /// the MCP server does not offer it). Throws when there is no such item.
  Future<InboxChange> deleteInbox(String id, {bool dryRun = false}) async {
    final base = await _findThread(id, isInboxNote, 'inbox item');
    if (!dryRun) await client.deleteNote(base);
    return InboxChange('delete', dryRun, InboxItem.fromNote(base));
  }

  Future<InboxChange> _setInbox(String id, bool closed, bool dryRun) async {
    final base = await _findThread(id, isInboxNote, 'inbox item');
    final was = InboxItem.fromNote(base);
    final action = closed ? 'close' : 'open';
    if (was.closed == closed) return InboxChange(action, dryRun, was);
    if (dryRun) {
      return InboxChange(
        action,
        true,
        InboxItem.fromNote(base.copyWith(status: closed ? 'FINAL' : 'DRAFT')),
      );
    }
    final saved = await _setClosed(base, closed);
    if (closed) await _purgeQuietly();
    return InboxChange(action, false, InboxItem.fromNote(saved));
  }

  /// Deletes closed inbox items closed more than [olderThan] ago (default
  /// [inboxKeepDays] days). Items with no known close time are kept. Returns
  /// the purged items.
  Future<List<InboxItem>> purgeInbox({
    Duration olderThan = const Duration(days: inboxKeepDays),
    bool dryRun = false,
  }) async {
    final cutoff = _now().subtract(olderThan);
    final out = <InboxItem>[];
    for (final n in await _loadThread()) {
      if (!isInboxNote(n)) continue;
      final i = InboxItem.fromNote(n);
      final at = i.modified ?? i.created;
      if (!i.closed || at == null || !at.isBefore(cutoff)) continue;
      if (!dryRun) await client.deleteNote(n);
      out.add(i);
    }
    return out;
  }

  Future<void> _purgeQuietly() async {
    try {
      await purgeInbox();
    } catch (_) {
      // housekeeping must never fail the write that triggered it
    }
  }

  /// Moves an item, and with [subtree] (default) everything below it, into
  /// the collection served by [target]. Copies get new uids; parent links are
  /// remapped inside the moved set; the moved root becomes top level in the
  /// target, or goes under [under] (uid, href or title there).
  ///
  /// Order: plan, raw ICS backup of the source set into [backupDir] (required
  /// unless [dryRun]), copy everything, read the target back and check every
  /// copy (kind, title, tags, status, parent), check the originals did not
  /// change, and only then delete the originals. Any failure before the
  /// delete leaves the originals untouched (copies already made stay in the
  /// target and are named in the error). Recurring items with per-occurrence
  /// overrides are refused. A collection holding unreadable resources is
  /// refused unless [allowUnreadable] (they are never moved or deleted).
  /// Without [subtree], children left behind move up to the moved item's
  /// own parent.
  Future<MoveResult> moveToCollection(
    ItemService target,
    String id, {
    String? under,
    bool subtree = true,
    String? backupDir,
    bool allowUnreadable = false,
    bool dryRun = false,
    String? writer,
    BackupWriter? backupWriter,
  }) async {
    String norm(Uri u) =>
        '${u.host}:${u.port}${u.path.endsWith('/') ? u.path : '${u.path}/'}';
    bool same(CalDavClient? a, CalDavClient? b) => a == null || b == null
        ? a == b
        : norm(a.collection) == norm(b.collection);
    if (same(client, target.client) &&
        same(calendarClient, target.calendarClient)) {
      throw ItemServiceException('source and target are the same collection');
    }
    if (!dryRun && (backupDir == null || backupDir.isEmpty)) {
      throw ItemServiceException('a move needs a backup directory');
    }
    final all = await _load();
    final root = _find(all, id);
    final byUid = {for (final r in all) r.uid: r};
    final tree = _tree(all);
    final set = <_Ref>[
      root,
      if (subtree)
        for (final n in tree.descendants(root.uid)) byUid[n.uid]!,
    ];
    final inSet = {for (final r in set) r.uid};
    for (final r in set) {
      if (r.hasSiblings) {
        throw ItemServiceException(
          '"${r.title}" is a repeating item with '
          'changed occurrences; it cannot be moved',
        );
      }
    }
    // Unreadable resources in either half of the source workspace. Paths
    // are per client: the two collections can use the same href names.
    final sources = <CalDavClient>[
      client,
      if (calendarClient != null) calendarClient!
    ];
    final rawEntries = [
      for (final c in sources)
        for (final r in await c.listRaw()) (c: c, r: r),
    ];
    final readable = <(CalDavClient, String)>{
      for (final n in await client.listNotes())
        if (n.href != null) (client, client.pathOf(n.href!)),
      for (final t in await clientFor(ItemKind.task).listTasks())
        if (t.href != null)
          (clientFor(ItemKind.task), clientFor(ItemKind.task).pathOf(t.href!)),
      for (final e in await clientFor(ItemKind.event).listEvents())
        if (e.href != null)
          (
            clientFor(ItemKind.event),
            clientFor(ItemKind.event).pathOf(e.href!)
          ),
    };
    final unreadable = [
      for (final x in rawEntries)
        if (!readable.contains((x.c, x.c.pathOf(x.r.href)))) x.r.href,
    ];
    if (unreadable.isNotEmpty && !allowUnreadable) {
      throw ItemServiceException(
        'the source holds ${unreadable.length} '
        'unreadable resource(s) (${unreadable.take(5).join(', ')}); nothing '
        'was moved. Allow unreadable to move anyway (they stay untouched)',
      );
    }
    final tAll = await target._load();
    final under0 = under == null ? null : target._find(tAll, under);
    if (under0 != null &&
        !(under0.raw is Note && isFolderNote(under0.raw as Note))) {
      throw ItemServiceException(
        '--under "${under0.title}" is not a folder '
        'in the target collection; nothing was moved',
      );
    }
    final views = [
      for (final v in await _loadViews())
        if (inSet.contains(v.parentUid)) v,
    ];
    final fresh = {for (final r in set) r.uid: target._newUid()};
    // Comments and inbox items on the moved set travel with it.
    final threadSet = [
      for (final n in await _loadThread())
        if (inSet.contains(n.parentUid) ||
            inSet.contains(extraValue(n.extraLines, commentTargetProperty)))
          n,
    ];
    final threadFresh = {for (final n in threadSet) n.uid: target._newUid()};
    final kids =
        subtree ? <_Ref>[] : all.where((r) => r.parentUid == root.uid).toList();
    final entries = [
      for (final r in set)
        MoveEntry(
          r.kind,
          r.uid,
          fresh[r.uid]!,
          r.title,
          r.uid == root.uid
              ? under0?.uid
              : (inSet.contains(r.parentUid) ? fresh[r.parentUid] : null),
        ),
    ];
    final stamp = _now()
        .toUtc()
        .toIso8601String()
        .replaceAll(RegExp(r'[:.]'), '')
        .replaceAll('-', '');
    final dir = backupDir == null ? null : '$backupDir/move-$stamp';
    final plan = [
      'move ${set.length} item(s) from ${client.collection.path} to '
          '${target.client.collection.path}'
          '${under0 == null ? '' : ' under "${under0.title}"'}',
      if (dir != null) 'back up ${set.length} source item(s) to $dir',
      for (final x in entries)
        '${x.kind.name} "${x.title}" ${x.oldUid} -> ${x.newUid}'
            '${x.newParent == null ? ' (top)' : ' (parent ${x.newParent})'}',
      for (final k in kids)
        'children left behind: "${k.title}" moves to '
            '${root.parentUid ?? 'top'}',
      if (threadSet.isNotEmpty)
        '${threadSet.length} comment/inbox note(s) move with the items',
      if (views.isNotEmpty)
        'left behind, ${views.length} view notes: they are re-parented to '
            '${root.parentUid ?? 'top level'}, not moved',
      if (unreadable.isNotEmpty)
        '${unreadable.length} unreadable resource(s) stay untouched',
      'delete the ${set.length} original(s) after every copy is verified',
    ];
    if (dryRun) {
      return MoveResult(true, plan, entries, dir, false, views.length);
    }

    // Backup of the raw source set.
    final rawByClient = <CalDavClient, Map<String, RawResource>>{
      for (final c in sources) c: {},
    };
    for (final x in rawEntries) {
      rawByClient[x.c]![x.c.pathOf(x.r.href)] = x.r;
    }
    final files = <String, String>{};
    final total = set.length + threadSet.length;
    final width = '$total'.length;
    var i = 0;
    for (final (title, h, c) in [
      for (final r in set) (r.title, r.href, clientFor(r.kind)),
      for (final n in threadSet) ('thread note ${n.uid}', n.href, client),
    ]) {
      final body = h == null ? null : rawByClient[c]?[c.pathOf(h)]?.data;
      if (h == null || body == null || body.trim().isEmpty) {
        throw ItemServiceException(
          'cannot back up "$title": no raw copy or it is empty; '
          'nothing was moved',
        );
      }
      final label = c.pathOf(h).split('/').where((x) => x.isNotEmpty).last;
      final safe = label
          .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
          .replaceAll(RegExp(r'^\.+'), '_');
      files['${'${++i}'.padLeft(width, '0')}-$safe'
          '${safe.endsWith('.ics') ? '' : '.ics'}'] = body;
    }
    if (files.length != total || files.values.any((t) => t.trim().isEmpty)) {
      throw ItemServiceException(
        'backup set is incomplete (${files.length} of $total, or an '
        'empty file); nothing was moved',
      );
    }
    final written = (backupWriter ?? writeBackupFiles)(dir!, files);
    if (written != null && written != files.length) {
      throw ItemServiceException(
        'backup wrote $written of ${files.length} files; nothing was moved',
      );
    }

    // Copy everything first.
    final made = <String>[];
    String madeText() => made.isEmpty
        ? 'no copies were made'
        : 'copies already in the target: ${made.join(', ')}';
    try {
      for (final x in entries) {
        final copy = byUid[x.oldUid]!.reuid(x.newUid, x.newParent);
        copy.stampWriter(writer);
        await copy.putNew(target.clientFor(copy.kind));
        made.add(x.newUid);
      }
      for (final n in threadSet) {
        final nu = threadFresh[n.uid]!;
        final tgt = extraValue(n.extraLines, commentTargetProperty);
        final copy = _Ref(n)
            .reuid(nu, inSet.contains(n.parentUid) ? fresh[n.parentUid] : null);
        final cn = copy.raw as Note;
        if (tgt != null && fresh.containsKey(tgt)) {
          setExtraValue(cn.extraLines, commentTargetProperty, fresh[tgt]);
        }
        final cu = extraValue(n.extraLines, inboxCommentProperty);
        if (cu != null && threadFresh.containsKey(cu)) {
          setExtraValue(cn.extraLines, inboxCommentProperty, threadFresh[cu]);
        }
        // A project outside the copied set stays behind: the copy is unassigned.
        final pj = extraValue(n.extraLines, inboxProjectProperty);
        if (pj != null) {
          setExtraValue(cn.extraLines, inboxProjectProperty, fresh[pj]);
        }
        copy.stampWriter(writer);
        await copy.putNew(target.client);
        made.add(nu);
      }
    } catch (e) {
      throw ItemServiceException(
        'copy failed ($e); the originals were kept; '
        '${madeText()}',
      );
    }
    // Read the target back and check every copy.
    final back = {for (final r in await target._load()) r.uid: r};
    for (final x in entries) {
      final o = byUid[x.oldUid]!, c = back[x.newUid];
      String? bad;
      if (c == null) {
        bad = 'missing';
      } else if (c.kind != o.kind) {
        bad = 'wrong kind';
      } else if (c.title != o.title) {
        bad = 'title differs';
      } else if (c.parentUid != x.newParent) {
        bad = 'parent differs';
      } else if (c.status != o.status) {
        bad = 'status differs';
      } else if (!_same((List.of(c.tags)..sort()), (List.of(o.tags)..sort()))) {
        bad = 'tags differ';
      } else {
        final f = _contentDiff(o, c);
        if (f != null) bad = 'field $f differs';
      }
      if (bad != null) {
        throw ItemServiceException(
          'verification failed for "${x.title}" '
          '(${x.newUid}): $bad; the originals were kept; ${madeText()}',
        );
      }
    }
    if (made.length != total) {
      throw ItemServiceException(
        'verification failed: ${made.length} copies '
        'for $total items; the originals were kept; ${madeText()}',
      );
    }
    // The originals must be unchanged since they were read.
    final now = {for (final r in await _load()) r.uid: r};
    for (final r in set) {
      final n = now[r.uid];
      if (n == null || n.etag != r.etag) {
        throw ItemServiceException(
          '"${r.title}" changed while moving; the '
          'originals were kept; ${madeText()}',
        );
      }
    }
    // Re-parent what stays behind, then delete originals, children first.
    // On failure, list every copy whose original is still there.
    var deleted = 0;
    String pending() {
      final left = entries.reversed.skip(deleted);
      return 'copied but not cleaned up (old uid, new uid, new href): '
          '${left.map((x) => '${x.oldUid} -> ${x.newUid} ${back[x.newUid]?.href}').join('; ')}. '
          'To resolve: check the copies in the target, then delete the '
          'listed originals (or, to undo, the listed copies); the backup is '
          'at $dir. Nothing was auto-deleted beyond $deleted original(s)';
    }

    try {
      for (final k in [...kids, ...views]) {
        final edit = k.clone()..parentUid = root.parentUid;
        edit.stampWriter(writer);
        await edit.put(clientFor(k.kind), k);
      }
    } catch (e) {
      throw ItemServiceException(
        're-parenting failed ($e); no original was '
        'deleted; ${pending()}',
      );
    }
    try {
      for (final n in threadSet) {
        await client.deleteNote(n);
      }
      for (final r in set.reversed) {
        await r.delete(clientFor(r.kind));
        deleted++;
      }
    } catch (e) {
      throw ItemServiceException(
        'delete failed after $deleted of '
        '${set.length} originals ($e); ${pending()}',
      );
    }
    return MoveResult(false, plan, entries, dir, true, views.length);
  }
}

/// A comment target and its comments, oldest first. [item] is null for a
/// target that lives in another collection.
class CommentThread {
  const CommentThread(this.item, this.comments);
  final ItemData? item;
  final List<Comment> comments;
  Map<String, Object?> toJson() => {
        'target': item?.toJson(),
        'comments': [for (final c in comments) c.toJson()],
      };
}

/// Outcome of a comment write: the comment and the inbox items it created.
/// With [dryRun] nothing was written.
class CommentResult {
  const CommentResult(this.action, this.dryRun, this.comment, this.notified);
  final String action;
  final bool dryRun;
  final Comment comment;
  final List<InboxItem> notified;
  Map<String, Object?> toJson() => {
        'action': action,
        'dryRun': dryRun,
        'comment': comment.toJson(),
        'notified': [for (final i in notified) i.toJson()],
      };
}

/// Outcome of an inbox write.
class InboxChange {
  const InboxChange(this.action, this.dryRun, this.item);
  final String action;
  final bool dryRun;
  final InboxItem item;
  Map<String, Object?> toJson() => {
        'action': action,
        'dryRun': dryRun,
        'item': item.toJson(),
      };
}

/// One item of a cross-collection move: kind, old and new uid, title and the
/// new parent uid (null: top level).
class MoveEntry {
  const MoveEntry(
    this.kind,
    this.oldUid,
    this.newUid,
    this.title,
    this.newParent,
  );
  final ItemKind kind;
  final String oldUid, newUid, title;
  final String? newParent;
  Map<String, Object?> toJson() => {
        'kind': kind.name,
        'title': title,
        'old_uid': oldUid,
        'new_uid': newUid,
        'parent': newParent,
      };
}

/// Outcome of [ItemService.moveToCollection]. With [dryRun] nothing was
/// written; [deleted] says the originals are gone.
class MoveResult {
  const MoveResult(
    this.dryRun,
    this.plan,
    this.entries,
    this.backupPath,
    this.deleted, [
    this.viewNotesLeft = 0,
  ]);
  final bool dryRun;
  final List<String> plan;
  final List<MoveEntry> entries;
  final String? backupPath;
  final bool deleted;

  /// View notes under the moved set, left in the source and re-parented.
  final int viewNotesLeft;
  Map<String, Object?> toJson() => {
        'action': 'move-to-collection',
        'view_notes_left_behind': viewNotesLeft,
        'dryRun': dryRun,
        'deleted': deleted,
        'backup': backupPath,
        'plan': plan,
        'items': [for (final e in entries) e.toJson()],
      };
}
