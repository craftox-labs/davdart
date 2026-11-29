import 'dart:convert';

import 'package:davdart/davdart.dart';

import '../data/key_value_storage.dart';

/// The app's activity log of one Space: what this app changed, who (the app
/// user's name), old and new values and one sentence (core
/// [activitySentence]). Kept in the device prefs, newest last, capped, and
/// never synced: it only shows changes made in this app on this device (the
/// CLI and MCP keep their own log on the machine they run on). Without prefs
/// (tests) it lives in memory.
class PrefsActivityStore implements ActivityStore {
  PrefsActivityStore(this.prefs, this.space);

  final KeyValueStorage? prefs;
  final String space;

  /// Entries kept per Space (oldest dropped first).
  static const cap = 400;

  /// Longest old or new value kept in the app's log; longer ones are
  /// clipped and cannot be reverted.
  static const valueMax = 4000;

  static String keyFor(String space) => 'davdart.activity.v1.$space';

  List<ActivityEntry>? _entries;

  List<ActivityEntry> get _all => _entries ??= _load();

  List<ActivityEntry> _load() {
    final raw = prefs?.read(keyFor(space));
    if (raw == null || raw.isEmpty) return [];
    try {
      return [
        for (final j in jsonDecode(raw) as List<dynamic>)
          ActivityEntry.fromJson(j as Map<String, dynamic>),
      ];
    } catch (_) {
      return [];
    }
  }

  void _save() {
    final p = prefs;
    if (p == null) return;
    final all = _all;
    if (all.isEmpty) {
      p.remove(keyFor(space));
    } else {
      p.write(keyFor(space), jsonEncode([for (final e in all) e.toJson()]));
    }
  }

  static ActivityChange _clip(ActivityChange c) {
    final o = c.oldValue, n = c.newValue;
    if ((o?.length ?? 0) <= valueMax && (n?.length ?? 0) <= valueMax) return c;
    return ActivityChange(
      c.field,
      o != null && o.length > valueMax ? o.substring(0, valueMax) : o,
      n != null && n.length > valueMax ? n.substring(0, valueMax) : n,
      newLabel: c.newLabel,
      clipped: true,
    );
  }

  /// Stores [e] now (the sync part of [add]).
  void addNow(ActivityEntry e) {
    final all = _all;
    all.add(
      ActivityEntry(
        id: e.id,
        time: e.time,
        actor: e.actor,
        actorKind: e.actorKind,
        uid: e.uid,
        itemKind: e.itemKind,
        title: e.title,
        action: e.action,
        changes: [for (final c in e.changes) _clip(c)],
        detail: e.detail,
        uids: e.uids,
        revertOf: e.revertOf,
      ),
    );
    if (all.length > cap) all.removeRange(0, all.length - cap);
    _save();
  }

  @override
  Future<void> add(ActivityEntry e) async => addNow(e);

  /// Newest first, like [read].
  List<ActivityEntry> recent({
    String? uid,
    Set<String>? uids,
    String? actor,
    int limit = 50,
  }) => [
    for (final e in _all.reversed)
      if ((actor == null || e.actor == actor) &&
          activityMatches(e, uid: uid, uids: uids))
        e,
  ].take(limit).toList();

  @override
  Future<List<ActivityEntry>> read({
    String? uid,
    Set<String>? uids,
    String? actor,
    int limit = 50,
  }) async => recent(uid: uid, uids: uids, actor: actor, limit: limit);

  @override
  Future<ActivityEntry?> byId(String id) async {
    for (final e in _all) {
      if (e.id == id) return e;
    }
    return null;
  }
}

/// The entries one write makes: [before] and [after] are the Space's
/// notes, tasks and events (Note, Task, Event objects) around a save.
/// One item changed, created or deleted is one entry; several are one
/// `bulk` line. A delete that only re-parented children stays one line.
List<ActivityEntry> activityDiff(
  Iterable<Object> before,
  Iterable<Object> after, {
  required String actor,
  required String Function() newId,
  required DateTime now,
  String actorKind = 'human',
  String? revertOf,
}) {
  final old = {
    for (final o in before) activityItemData(o).uid: activityItemData(o),
  };
  final cur = {
    for (final o in after) activityItemData(o).uid: activityItemData(o),
  };
  String? label(String uid) => (cur[uid] ?? old[uid])?.title;
  final changed = <ItemData, List<ActivityChange>>{};
  for (final e in cur.entries) {
    final o = old[e.key];
    if (o == null) continue;
    final ch = activityChanges(o, e.value, labelOf: label);
    if (ch.isNotEmpty) changed[e.value] = ch;
  }
  final created = [
    for (final e in cur.entries)
      if (!old.containsKey(e.key)) e.value,
  ];
  final deleted = [
    for (final e in old.entries)
      if (!cur.containsKey(e.key)) e.value,
  ];
  final total = changed.length + created.length + deleted.length;
  if (total == 0) return const [];
  ActivityEntry make(
    ItemData d,
    String action, {
    List<ActivityChange> changes = const [],
    String? detail,
    List<String> uids = const [],
  }) => ActivityEntry(
    id: newId(),
    time: now.toUtc(),
    actor: actor,
    actorKind: actorKind,
    uid: d.uid,
    itemKind: activityKindName(d),
    title: d.title,
    action: action,
    changes: changes,
    detail: detail,
    uids: uids,
    revertOf: revertOf,
  );

  if (deleted.length == 1 &&
      created.isEmpty &&
      changed.values.every((c) => c.every((x) => x.field == 'parent'))) {
    final kids = changed.length;
    return [
      make(
        deleted.single,
        'delete',
        detail: kids == 0 ? null : 'and moved $kids child(ren) up',
        uids: [for (final d in changed.keys) d.uid],
      ),
    ];
  }
  if (total == 1) {
    if (created.isNotEmpty) return [make(created.single, 'create')];
    if (deleted.isNotEmpty) return [make(deleted.single, 'delete')];
    final e = changed.entries.single;
    return [
      make(e.key, revertOf == null ? 'change' : 'revert', changes: e.value),
    ];
  }
  final fields = {
    for (final c in changed.values)
      for (final x in c) x.field,
  };
  final first =
      changed.keys.firstOrNull ?? created.firstOrNull ?? deleted.first;
  final parts = [
    if (changed.isNotEmpty)
      'changed ${fields.join(', ')} on ${changed.length} items',
    if (created.isNotEmpty) 'created ${created.length} items',
    if (deleted.isNotEmpty) 'deleted ${deleted.length} items',
  ];
  return [
    make(
      first,
      'bulk',
      detail: parts.join(' and '),
      uids: [
        for (final d in [...changed.keys, ...created, ...deleted]) d.uid,
      ],
    ),
  ];
}
