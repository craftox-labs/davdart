import 'item_service.dart' show ItemData;

/// Activity log: one entry per write, with who did it (actor name and kind),
/// the old and new value of every changed field and ONE sentence built by
/// [activitySentence]. Storage is behind [ActivityStore]: the CLI and MCP
/// server keep it in their JSONL history file (local to that machine), the
/// app keeps its own in local storage. Nothing here is written to the
/// calendar items, so sync formats are untouched.

/// Fields an activity entry can record and Revert can restore.
const activityFields = [
  'title',
  'body',
  'status',
  'due',
  'priority',
  'tags',
  'parent',
  'assignee',
  'location',
  'start',
  'end',
];

/// Longest body kept in an entry. A longer body is clipped, flagged, and
/// that change cannot be reverted.
const activityBodyMax = 20000;

/// Entry actions. `change` carries [ActivityEntry.changes]; the rest carry a
/// [ActivityEntry.detail] or nothing.
const activityActions = [
  'change',
  'create',
  'delete',
  'comment',
  'comment-edit',
  'comment-delete',
  'bulk',
  'revert',
];

/// One changed field with its old and new value (null: not set). Tags are a
/// comma-joined list of the plain tags (no `status-` or `kind-` tags);
/// priority is its number; dates are raw iCalendar text.
class ActivityChange {
  const ActivityChange(
    this.field,
    this.oldValue,
    this.newValue, {
    this.newLabel,
    this.clipped = false,
  });

  final String field;
  final String? oldValue;
  final String? newValue;

  /// Display text for [newValue] when it is a uid (a parent's title).
  final String? newLabel;

  /// True when a body was too long to keep: not revertable.
  final bool clipped;

  Map<String, Object?> toJson() => {
        'field': field,
        if (oldValue != null) 'old': oldValue,
        if (newValue != null) 'new': newValue,
        if (newLabel != null) 'newLabel': newLabel,
        if (clipped) 'clipped': true,
      };

  static ActivityChange fromJson(Map<String, dynamic> j) => ActivityChange(
        j['field'] as String,
        j['old'] as String?,
        j['new'] as String?,
        newLabel: j['newLabel'] as String?,
        clipped: j['clipped'] == true,
      );
}

/// One recorded write.
class ActivityEntry {
  const ActivityEntry({
    required this.id,
    required this.time,
    required this.actor,
    required this.actorKind,
    required this.uid,
    required this.itemKind,
    required this.title,
    required this.action,
    this.changes = const [],
    this.detail,
    this.uids = const [],
    this.revertOf,
  });

  final String id;
  final DateTime time;

  /// Who made the change, and `human` or `agent`.
  final String actor;
  final String actorKind;

  /// The item (uid, kind name, title at the time).
  final String uid;
  final String itemKind;
  final String title;
  final String action;
  final List<ActivityChange> changes;

  /// Free text for bulk, delete and comment entries (`moved 12 items to X`).
  final String? detail;

  /// Every item a bulk entry touched (the log of each shows the entry).
  final List<String> uids;

  /// The entry this one reverted.
  final String? revertOf;

  /// The sentence about "this" item, as the item's own page shows it.
  String get sentence => activitySentence(this);

  /// The sentence naming the item, for a project feed.
  String get namedSentence => activitySentence(this, named: true);

  /// Revert can restore this entry: a field change that is not clipped.
  bool get revertable =>
      (action == 'change' || action == 'revert') &&
      changes.isNotEmpty &&
      !changes.any((c) => c.clipped);

  Map<String, Object?> toJson() => {
        'id': id,
        'time': time.toUtc().toIso8601String(),
        'actor': actor,
        'actorKind': actorKind,
        'uid': uid,
        'kind': itemKind,
        'title': title,
        'action': action,
        if (changes.isNotEmpty)
          'changes': [for (final c in changes) c.toJson()],
        if (detail != null) 'detail': detail,
        if (uids.isNotEmpty) 'uids': uids,
        if (revertOf != null) 'revertOf': revertOf,
        'sentence': sentence,
        'revertable': revertable,
      };

  static ActivityEntry fromJson(Map<String, dynamic> j) => ActivityEntry(
        id: j['id'] as String,
        time: DateTime.parse(j['time'] as String),
        actor: j['actor'] as String,
        actorKind: (j['actorKind'] as String?) ?? 'human',
        uid: j['uid'] as String,
        itemKind: (j['kind'] as String?) ?? 'note',
        title: (j['title'] as String?) ?? '',
        action: j['action'] as String,
        changes: [
          for (final c in (j['changes'] as List?) ?? const [])
            ActivityChange.fromJson(c as Map<String, dynamic>),
        ],
        detail: j['detail'] as String?,
        uids: [for (final u in (j['uids'] as List?) ?? const []) '$u'],
        revertOf: j['revertOf'] as String?,
      );
}

/// Where entries live. Implementations: [MemoryActivityStore], the JSONL
/// history file (`HistoryActivityStore`), the app's local storage.
abstract class ActivityStore {
  /// Stores [e] (newest last).
  Future<void> add(ActivityEntry e);

  /// Newest first. [uid] matches the entry's item or any of its bulk uids;
  /// [uids] matches any of those (a project's feed); [actor] is exact.
  Future<List<ActivityEntry>> read({
    String? uid,
    Set<String>? uids,
    String? actor,
    int limit = 50,
  });

  Future<ActivityEntry?> byId(String id);
}

/// True when [e] is about [uid] or any of [uids].
bool activityMatches(ActivityEntry e, {String? uid, Set<String>? uids}) {
  if (uid != null && e.uid != uid && !e.uids.contains(uid)) return false;
  if (uids != null && !uids.contains(e.uid) && !e.uids.any(uids.contains)) {
    return false;
  }
  return true;
}

/// Keeps entries in memory (tests, short-lived tools).
class MemoryActivityStore implements ActivityStore {
  final List<ActivityEntry> entries = [];

  @override
  Future<void> add(ActivityEntry e) async => entries.add(e);

  @override
  Future<List<ActivityEntry>> read({
    String? uid,
    Set<String>? uids,
    String? actor,
    int limit = 50,
  }) async =>
      [
        for (final e in entries.reversed)
          if ((actor == null || e.actor == actor) &&
              activityMatches(e, uid: uid, uids: uids))
            e,
      ].take(limit).toList();

  @override
  Future<ActivityEntry?> byId(String id) async {
    for (final e in entries) {
      if (e.id == id) return e;
    }
    return null;
  }
}

/// `20261203` -> `2026-12-03`; `20261203T093000Z` -> `2026-12-03 09:30Z`;
/// anything else as is.
String activityValue(String field, String v) {
  if (field == 'due' || field == 'start' || field == 'end') {
    final m = RegExp(r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})\d{2}(Z?))?$')
        .firstMatch(v);
    if (m != null) {
      final d = '${m.group(1)}-${m.group(2)}-${m.group(3)}';
      return m.group(4) == null
          ? d
          : '$d ${m.group(4)}:${m.group(5)}${m.group(6)}';
    }
  }
  if (field == 'tags') return v.split(',').join(', ');
  return v;
}

List<String> _tagList(String? v) =>
    v == null || v.isEmpty ? const [] : v.split(',');

/// The one shared sentence builder. [named] names the item ('"Title"')
/// where the item's own page says "this".
String activitySentence(ActivityEntry e, {bool named = false}) {
  final subject = named ? '"${e.title}"' : 'this';
  final on = named ? ' on "${e.title}"' : '';
  final kind = e.itemKind;
  final a = e.actor;
  switch (e.action) {
    case 'create':
      return named ? '$a created $kind "${e.title}"' : '$a created this $kind';
    case 'delete':
      final d = e.detail == null ? '' : ' ${e.detail}';
      return named
          ? '$a deleted $kind "${e.title}"$d'
          : '$a deleted this $kind$d';
    case 'comment':
      return '$a commented on $subject';
    case 'comment-edit':
      return '$a edited a comment on $subject';
    case 'comment-delete':
      return '$a deleted a comment on $subject';
    case 'bulk':
      return '$a ${e.detail ?? 'changed several items'}';
    case 'revert':
      return '$a reverted a change: '
          '${_phrases(e.changes, subject, on, a)}';
    default:
      return '$a ${_phrases(e.changes, subject, on, a)}';
  }
}

String _phrases(List<ActivityChange> cs, String subject, String on, String a) {
  if (cs.isEmpty) return 'changed $subject';
  final ps = [for (final c in cs) _phrase(c, subject, on)];
  if (ps.length == 1) return ps.first;
  return '${ps.take(ps.length - 1).join(', ')} and ${ps.last}';
}

String _phrase(ActivityChange c, String subject, String on) {
  final o = c.oldValue == null ? null : activityValue(c.field, c.oldValue!);
  final n = c.newValue == null ? null : activityValue(c.field, c.newValue!);
  switch (c.field) {
    case 'assignee':
      return n == null
          ? 'unassigned $subject${o == null ? '' : ' (was $o)'}'
          : 'assigned $subject to $n';
    case 'title':
      return 'renamed $subject from "${o ?? ''}" to "${n ?? ''}"';
    case 'body':
      return 'edited the description of $subject';
    case 'tags':
      final before = _tagList(c.oldValue), after = _tagList(c.newValue);
      final added = after.where((t) => !before.contains(t)).toList();
      final removed = before.where((t) => !after.contains(t)).toList();
      final parts = [
        if (added.isNotEmpty) 'added tags ${added.join(', ')}',
        if (removed.isNotEmpty) 'removed tags ${removed.join(', ')}',
      ];
      return '${parts.isEmpty ? 'changed tags' : parts.join(' and ')}$on';
    case 'parent':
      return c.newValue == null
          ? 'moved $subject to the top level'
          : 'moved $subject under ${c.newLabel != null ? '"${c.newLabel}"' : c.newValue}';
    default:
      final f = c.field;
      if (n == null) return 'cleared $f${o == null ? '' : ' (was $o)'}$on';
      if (o == null) return 'set $f to $n$on';
      return 'changed $f from $o to $n$on';
  }
}

String? _plainTags(List<String> tags) {
  final t = [
    for (final x in tags)
      if (!x.startsWith('status-') && !x.startsWith('kind-')) x,
  ]..sort();
  return t.isEmpty ? null : t.join(',');
}

/// The comparable text of one [field] of [d] (null: not set).
String? activityFieldValue(ItemData d, String field) {
  switch (field) {
    case 'title':
      return d.title;
    case 'body':
      return d.body.isEmpty ? null : d.body;
    case 'status':
      return d.status;
    case 'due':
      return d.due;
    case 'priority':
      return d.priority?.toString();
    case 'tags':
      return _plainTags(d.tags);
    case 'parent':
      return d.parentUid;
    case 'assignee':
      return d.assignee;
    case 'location':
      final l = d.location;
      return l == null || l.isEmpty ? null : l;
    case 'start':
      return d.start;
    case 'end':
      return d.end;
  }
  return null;
}

/// The fields that differ between [before] and [after]. [labelOf] names a
/// parent uid.
List<ActivityChange> activityChanges(
  ItemData before,
  ItemData after, {
  String? Function(String uid)? labelOf,
}) {
  final out = <ActivityChange>[];
  for (final f in activityFields) {
    final o = activityFieldValue(before, f);
    final n = activityFieldValue(after, f);
    if (o == n) continue;
    var clipped = false;
    var ov = o, nv = n;
    if (f == 'body') {
      if ((o?.length ?? 0) > activityBodyMax) {
        clipped = true;
        ov = o!.substring(0, activityBodyMax);
      }
      if ((n?.length ?? 0) > activityBodyMax) {
        clipped = true;
        nv = n!.substring(0, activityBodyMax);
      }
    }
    out.add(
      ActivityChange(
        f,
        ov,
        nv,
        newLabel: f == 'parent' && n != null ? labelOf?.call(n) : null,
        clipped: clipped,
      ),
    );
  }
  return out;
}

/// Outcome of [ItemService.revert]. [reverted] false with [conflict] set:
/// the item has changed since; call again with `force: true` to override.
class RevertResult {
  const RevertResult({
    required this.entry,
    required this.reverted,
    this.conflict = const [],
    this.dryRun = false,
    this.newEntry,
  });

  final ActivityEntry entry;
  final bool reverted;
  final bool dryRun;

  /// The fields whose current value is not the entry's new value (old
  /// field = what the item has now, new field = what the entry set).
  final List<ActivityChange> conflict;
  final ActivityEntry? newEntry;

  bool get hasConflict => conflict.isNotEmpty;

  /// `changed since` text for a confirm.
  String get conflictText => hasConflict
      ? 'changed since: ${[
          for (final c in conflict)
            '${c.field} is now ${c.oldValue == null ? 'empty' : activityValue(c.field, c.oldValue!)}'
        ].join(', ')}'
      : '';

  Map<String, Object?> toJson() => {
        'reverted': reverted,
        'dryRun': dryRun,
        if (hasConflict) 'conflict': 'changed since',
        if (hasConflict) 'conflictText': conflictText,
        if (hasConflict)
          'current': {for (final c in conflict) c.field: c.oldValue},
        'entry': entry.toJson(),
        if (newEntry != null) 'newEntry': newEntry!.toJson(),
      };
}

/// Item kind name of [d].
String activityKindName(ItemData d) => d.isFolder ? 'folder' : d.kind.name;
