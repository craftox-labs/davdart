import 'dart:convert';
import 'dart:math';

import 'event.dart';
import 'item_service.dart' show ItemData, activityItemData;
import 'note.dart';
import 'task.dart';

/// Activity trail: one entry per write, with who did it (actor name and
/// kind), the old and new value of every changed field and ONE sentence
/// built by [activitySentence]. Entries live on the item itself as
/// [activityProperty] extra lines (last [activityTrailCap]), written in the
/// same save as the change, so every client (app, CLI, MCP) sees them and
/// they sync through CalDAV like any field.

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

/// Longest old or new value kept in an entry. A longer one is clipped,
/// flagged, and that change cannot be reverted ("too long to revert").
const activityValueMax = 200;

/// Most changed fields one entry records (keeps a line under ~2 KB).
const activityChangesMax = 3;

/// Most unreadable activity lines (future or garbled format) kept verbatim.
const activityUnparsedMax = 20;

/// [s] cut to at most [max] UTF-16 units, never splitting a surrogate pair.
String activityClip(String s, int max) {
  if (s.length <= max) return s;
  var end = max;
  final c = s.codeUnitAt(end - 1);
  if (c >= 0xD800 && c <= 0xDBFF) end--;
  return s.substring(0, end);
}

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
    this.oldLength,
    this.newLength,
    this.newHash,
  });

  /// For a clipped value: the full length of the old and new value and a
  /// short hash of the new one (the values themselves are cut to
  /// [activityValueMax]).
  final int? oldLength, newLength;
  final String? newHash;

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
        if (oldLength != null) 'ol': oldLength,
        if (newLength != null) 'nl': newLength,
        if (newHash != null) 'nh': newHash,
      };

  static ActivityChange fromJson(Map<String, dynamic> j) => ActivityChange(
        j['field'] as String,
        j['old'] as String?,
        j['new'] as String?,
        newLabel: j['newLabel'] as String?,
        clipped: j['clipped'] == true,
        oldLength: j['ol'] as int?,
        newLength: j['nl'] as int?,
        newHash: j['nh'] as String?,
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
  bool get revertable => notRevertableReason == null && changes.isNotEmpty;

  /// Why Revert is not offered, or null when it is.
  String? get notRevertableReason {
    if (action != 'change' && action != 'revert') {
      return switch (action) {
        'create' => 'a new item cannot be reverted',
        _ => 'only field changes can be reverted',
      };
    }
    if (changes.any((c) => c.clipped)) return 'too long to revert here';
    return null;
  }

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

/// True when [e] is about [uid] or any of [uids].
bool activityMatches(ActivityEntry e, {String? uid, Set<String>? uids}) {
  if (uid != null && e.uid != uid && !e.uids.contains(uid)) return false;
  if (uids != null && !uids.contains(e.uid) && !e.uids.any(uids.contains)) {
    return false;
  }
  return true;
}

/// Extra property holding the item's activity trail, one line per entry
/// (oldest first, at most [activityTrailCap]):
/// `id|time|actor|kind|sentence|payload`, every part escaped (see
/// [_esc]; the value starts with `~`; old lines escape with backslashes); the payload is JSON with the action,
/// title, item kind, the changes (field, old, new) and detail. It travels
/// with the item through every save and sync, like any other field.
const activityProperty = 'X-DAVDART-ACTIVITY';

/// Entries kept per item; the oldest are dropped.
const activityTrailCap = 20;

/// New-format escape: no backslash, comma or semicolon ever reaches the
/// server (Radicale cuts a value at the first comma or semicolon and doubles
/// every backslash), so `^` is the escape character: `^^`, `^p` bar, `^c`
/// comma, `^s` semicolon, `^b` backslash, `^n` newline, `^r` carriage return.
String _esc(String s) => s
    .replaceAll('^', '^^')
    .replaceAll('|', '^p')
    .replaceAll(',', '^c')
    .replaceAll(';', '^s')
    .replaceAll(r'\', '^b')
    .replaceAll('\n', '^n')
    .replaceAll('\r', '^r');

String _unesc(String s) => s.replaceAllMapped(
      RegExp(r'\^(.)', dotAll: true),
      (m) => switch (m[1]) {
        'p' => '|',
        'c' => ',',
        's' => ';',
        'b' => r'\',
        'n' => '\n',
        'r' => '\r',
        final c => c!,
      },
    );

/// Old-format (backslash) escape, still read.
String _unescOld(String s) => s.replaceAllMapped(
      RegExp(r'\\(.)'),
      (m) => switch (m[1]) {
        'p' => '|',
        'n' => '\n',
        'r' => '\r',
        final c => c!,
      },
    );

/// Marks a new-format value (an old one starts with a base-36 id).
const _newMark = '~';

/// The raw line for [e].
String activityLine(ActivityEntry e) {
  var sentence = e.sentence;
  if (sentence.length > 300) sentence = '${activityClip(sentence, 300)}...';
  final payload = jsonEncode({
    'a': e.action,
    'k': e.itemKind,
    't': activityClip(e.title, 200),
    if (e.changes.isNotEmpty) 'c': [for (final c in e.changes) c.toJson()],
    if (e.detail != null) 'd': e.detail,
    if (e.revertOf != null) 'r': e.revertOf,
  });
  return '$activityProperty:$_newMark${[
    e.id,
    e.time.toUtc().toIso8601String(),
    e.actor,
    e.actorKind,
    sentence,
    payload,
  ].map(_esc).join('|')}';
}

/// Splits on unescaped bars.
List<String> _parts(String v) {
  final out = <String>[];
  var cur = StringBuffer();
  for (var i = 0; i < v.length; i++) {
    final c = v[i];
    if (c == r'\' && i + 1 < v.length) {
      cur.write(c);
      cur.write(v[++i]);
    } else if (c == '|') {
      out.add(cur.toString());
      cur = StringBuffer();
    } else {
      cur.write(c);
    }
  }
  out.add(cur.toString());
  return out;
}

/// FNV-1a, 8 hex digits.
String _shortHash(String v) {
  var h = 0x811c9dc5;
  for (final c in v.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16).padLeft(8, '0');
}

/// [lines] without the activity trail lines (for merging the rest).
List<String> linesWithoutActivity(List<String> lines) => [
      for (final l in lines)
        if (!_isActivity(l)) l,
    ];

bool _isActivity(String l) => l.toUpperCase().startsWith('$activityProperty:');

ActivityEntry? _parseLine(String line, String uid) {
  if (!_isActivity(line)) return null;
  try {
    final v = line.substring(line.indexOf(':') + 1);
    final p = v.startsWith(_newMark)
        ? v.substring(1).split('|').map(_unesc).toList()
        : _parts(v).map(_unescOld).toList();
    if (p.length < 6) return null;
    final j = jsonDecode(p[5]) as Map<String, dynamic>;
    return ActivityEntry(
      id: p[0],
      time: DateTime.parse(p[1]),
      actor: p[2],
      actorKind: p[3],
      uid: uid,
      itemKind: (j['k'] as String?) ?? 'note',
      title: (j['t'] as String?) ?? '',
      action: j['a'] as String,
      changes: [
        for (final c in (j['c'] as List?) ?? const [])
          ActivityChange.fromJson(c as Map<String, dynamic>),
      ],
      detail: j['d'] as String?,
      revertOf: j['r'] as String?,
    );
  } catch (_) {
    return null;
  }
}

/// The entries in [lines] (an item's extra lines), oldest first, as entries
/// of the item [uid]. Unreadable lines are skipped.
List<ActivityEntry> activityOf(List<String> lines, String uid) {
  final out = <ActivityEntry>[];
  for (final l in lines) {
    final e = _parseLine(l, uid);
    if (e != null) out.add(e);
  }
  return out;
}

/// Puts [entries] (any order, duplicates by id dropped) into [lines] as the
/// item's trail: the newest [activityTrailCap], oldest first.
///
/// Which entries a full trail drops: the oldest by (time, id), but never an
/// id in [keep] (the entries this device just wrote or already had). A
/// device whose clock is behind another's would otherwise lose its own new
/// entries to the other device's older-looking ones.
void setActivityTrail(
  List<String> lines,
  Iterable<ActivityEntry> entries, {
  Set<String> keep = const {},
}) {
  final byId = <String, ActivityEntry>{};
  for (final e in entries) {
    byId.putIfAbsent(e.id, () => e);
  }
  final all = byId.values.toList()
    ..sort((a, b) {
      final c = a.time.compareTo(b.time);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
  var over = all.length - activityTrailCap;
  all.removeWhere((e) {
    if (over > 0 && !keep.contains(e.id)) {
      over--;
      return true;
    }
    return false;
  });
  final unparsed = _unparsedLines(lines);
  lines.removeWhere(_isActivity);
  lines.addAll(unparsed);
  for (final e in all) {
    lines.add(activityLine(e));
  }
}

/// Activity lines in [lines] that do not parse, in order, without duplicates,
/// at most [activityUnparsedMax].
List<String> _unparsedLines(Iterable<String> lines) {
  final out = <String>[];
  for (final l in lines) {
    if (_isActivity(l) &&
        _parseLine(l, '') == null &&
        !out.contains(l) &&
        out.length < activityUnparsedMax) {
      out.add(l);
    }
  }
  return out;
}

/// Appends [e] to the trail in [lines].
void addActivityEntry(List<String> lines, ActivityEntry e) =>
    setActivityTrail(lines, [...activityOf(lines, e.uid), e], keep: {e.id});

/// Sets the trail of [merged] to the union by id of the trails of [local]
/// and [remote], capped (two devices that each added entries).
void mergeActivityLines(
  List<String> merged,
  List<String> local,
  List<String> remote,
) {
  final l = activityOf(local, ''), r = activityOf(remote, '');
  final unparsed = _unparsedLines([...local, ...remote]);
  if (l.isNotEmpty || r.isNotEmpty) {
    // This device's own entries win the cap over the other device's.
    setActivityTrail(merged, [...l, ...r], keep: {for (final e in l) e.id});
  }
  for (final u in unparsed) {
    if (!merged.contains(u)) merged.add(u);
  }
}

/// Turns one save of an item into a trail entry on the item itself, in the
/// same save. [actor] names who is writing; [revertOf] marks a revert.
class ActivityStamper {
  ActivityStamper({
    required this.actor,
    this.kind = 'human',
    this.revertOf,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final String Function() actor;
  final String kind;
  final String? Function()? revertOf;
  final DateTime Function() _now;

  static int _seq = 0;
  static final _rand = Random();

  static String newId(DateTime t) =>
      '${t.toUtc().microsecondsSinceEpoch.toRadixString(36)}'
      '${(_seq++).toRadixString(36)}'
      '${_rand.nextInt(1 << 20).toRadixString(36)}';

  /// Adds the entry for the change from [before] (null: a new item) to
  /// [after] (a Note, Task or Event) to [afterLines] (after's extra lines).
  /// Returns it, or null when nothing recordable changed.
  ActivityEntry? stamp(
    Object? before,
    Object after,
    List<String> afterLines, {
    String? Function(String uid)? labelOf,
  }) {
    final a = activityItemData(after);
    final t = _now().toUtc();
    final rev = revertOf?.call();
    ActivityEntry make(String action, [List<ActivityChange> ch = const []]) =>
        ActivityEntry(
          id: newId(t),
          time: t,
          actor: actor(),
          actorKind: kind,
          uid: a.uid,
          itemKind: activityKindName(a),
          title: a.title,
          action: action,
          changes: ch,
          revertOf: rev,
        );
    final ActivityEntry e;
    if (before == null) {
      e = make('create');
    } else {
      final ch = activityChanges(activityItemData(before), a, labelOf: labelOf);
      if (ch.isEmpty) return null;
      e = make(rev == null ? 'change' : 'revert', ch);
    }
    addActivityEntry(afterLines, e);
    return e;
  }
}

/// Every entry of [items] (Notes, Tasks, Events), newest first, optionally
/// only the items [uids], by [actor], at most [limit].
List<ActivityEntry> activityFeed(
  Iterable<Object> items, {
  Set<String>? uids,
  String? actor,
  int limit = 50,
}) {
  final out = <ActivityEntry>[];
  for (final o in items) {
    final (uid, lines) = switch (o) {
      Note n => (n.uid, n.extraLines),
      Task t => (t.uid, t.extraLines),
      Event e => (e.uid, e.extraLines),
      _ => ('', const <String>[]),
    };
    if (uids != null && !uids.contains(uid)) continue;
    for (final e in activityOf(lines, uid)) {
      if (actor == null || e.actor == actor) out.add(e);
    }
  }
  out.sort((a, b) {
    final c = b.time.compareTo(a.time);
    return c != 0 ? c : b.id.compareTo(a.id);
  });
  return out.take(limit).toList();
}

/// `20261203` -> `2026-12-03`; `20261203T093000Z` -> `2026-12-03 09:30Z`;
/// anything else as is.
String activityValue(String field, String v) {
  if (field == 'due' || field == 'start' || field == 'end') {
    final semi = v.indexOf(';');
    final tz = semi < 0
        ? ''
        : ' ${v.substring(semi).replaceFirst(RegExp(r'^;TZID=', caseSensitive: false), '')}';
    final m = RegExp(r'^(\d{4})(\d{2})(\d{2})(?:T(\d{2})(\d{2})\d{2}(Z?))?$')
        .firstMatch(semi < 0 ? v : v.substring(0, semi));
    if (m != null) {
      final d = '${m.group(1)}-${m.group(2)}-${m.group(3)}';
      return m.group(4) == null
          ? d
          : '$d ${m.group(4)}:${m.group(5)}${m.group(6)}$tz';
    }
  }
  if (field == 'tags') return v.split(',').join(', ');
  return v;
}

List<String> _tagList(String? v) =>
    v == null || v.isEmpty ? const [] : v.split(',');

/// The one shared sentence builder. [named] names the item ('"Title"')
/// where the item's own page says "this". [labelOf] names a parent uid (the
/// entry's own label wins; an unknown parent reads "a folder") and [valueOf]
/// writes a field value (default [activityValue], ISO dates), so a client can
/// show titles and its own date format.
String activitySentence(
  ActivityEntry e, {
  bool named = false,
  String? Function(String uid)? labelOf,
  String Function(String field, String raw)? valueOf,
}) {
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
          '${_phrases(e.changes, subject, on, labelOf, valueOf ?? activityValue)}';
    default:
      return '$a ${_phrases(e.changes, subject, on, labelOf, valueOf ?? activityValue)}';
  }
}

String _phrases(
  List<ActivityChange> cs,
  String subject,
  String on,
  String? Function(String uid)? labelOf,
  String Function(String field, String raw) valueOf,
) {
  if (cs.isEmpty) return 'changed $subject';
  final ps = [for (final c in cs) _phrase(c, subject, on, labelOf, valueOf)];
  if (ps.length == 1) return ps.first;
  return '${ps.take(ps.length - 1).join(', ')} and ${ps.last}';
}

String _phrase(
  ActivityChange c,
  String subject,
  String on,
  String? Function(String uid)? labelOf,
  String Function(String field, String raw) valueOf,
) {
  final o = c.oldValue == null ? null : valueOf(c.field, c.oldValue!);
  final n = c.newValue == null ? null : valueOf(c.field, c.newValue!);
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
          : 'moved $subject under ${_parentName(c, labelOf)}';
    default:
      final f = c.field;
      if (n == null) return 'cleared $f${o == null ? '' : ' (was $o)'}$on';
      if (o == null) return 'set $f to $n$on';
      return 'changed $f from $o to $n$on';
  }
}

/// A parent's quoted title. Without a title: the raw uid when no [labelOf]
/// is given (CLI and MCP output, where an agent needs the id), else "a
/// folder" (the app, whose lookup found none: a deleted folder).
String _parentName(ActivityChange c, String? Function(String uid)? labelOf) {
  final l = c.newLabel ?? labelOf?.call(c.newValue!);
  if (l != null && l.isNotEmpty) return '"$l"';
  return labelOf == null ? c.newValue! : 'a folder';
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
      return d.due == null ? null : '${d.due}${d.dueParams ?? ''}';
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
      return d.start == null ? null : '${d.start}${d.startParams ?? ''}';
    case 'end':
      return d.end == null ? null : '${d.end}${d.endParams ?? ''}';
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
    if (out.length >= activityChangesMax) break;
    final o = activityFieldValue(before, f);
    final n = activityFieldValue(after, f);
    if (o == n) continue;
    var clipped = false;
    var ov = o, nv = n;
    if ((o?.length ?? 0) > activityValueMax ||
        (n?.length ?? 0) > activityValueMax) {
      clipped = true;
      if (o != null && o.length > activityValueMax) {
        ov = activityClip(o, activityValueMax);
      }
      if (n != null && n.length > activityValueMax) {
        nv = activityClip(n, activityValueMax);
      }
    }
    out.add(
      ActivityChange(
        f,
        ov,
        nv,
        newLabel: f == 'parent' && n != null ? labelOf?.call(n) : null,
        clipped: clipped,
        oldLength: clipped ? o?.length : null,
        newLength: clipped ? n?.length : null,
        newHash: clipped && n != null ? _shortHash(n) : null,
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
