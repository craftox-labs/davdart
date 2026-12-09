import 'dart:async';

import 'package:davdart/davdart.dart';

import 'action_match.dart';
import 'app_action.dart';
import 'app_state.dart';

/// One selectable row of the command palette: an action or an item hit.
class PaletteEntry {
  const PaletteEntry({
    required this.group,
    required this.title,
    required this.run,
    this.id,
    this.hint,
    this.uid,
    this.detail,
  });

  /// The heading the row sits under (Recent, an action group, Actions,
  /// Notes, Tasks, Calendar).
  final String group;
  final String title;

  /// The action id, null for an item hit.
  final String? id;

  /// Shortcut label shown at the end.
  final String? hint;

  /// The item's uid, for a hit.
  final String? uid;

  /// Muted text before the hint: the Space of a cross-Space hit.
  final String? detail;
  final FutureOr<void> Function(ActionContext c) run;
}

const maxItemHits = 5;

/// Hits per kind when searching every Space.
const maxAllHits = 8;

/// Actions offered first when nothing is typed and no recent covers them.
const suggestedActionIds = ['note.new', 'task.new', 'event.new', 'go.home'];

/// Ids of the actions offered up front for the open item, in this order
/// (the existing 'Selected item' entries; each also needs to be enabled).
const contextActionIds = [
  'item.mark-read',
  'item.edit',
  'task.toggle',
  'item.move-space',
  'note.move-folder',
  'item.delete',
];

/// The rows for [query]: with no query, the actions for the open item, the
/// recently opened items, then the enabled actions with the [recents] first
/// (grouped by their own group); with one, matching actions
/// then matching notes, tasks and events of the open Space. Opening an item
/// goes through [AppState.openMode].
List<PaletteEntry> paletteEntries(
  AppState state,
  List<AppAction> actions,
  String query, {
  List<String> recents = const [],
  bool apple = false,
  PaletteMode mode = PaletteMode.scope,
  List<SpaceHit> hits = const [],
}) {
  PaletteEntry of(AppAction a, String group) => PaletteEntry(
    group: group,
    title: a.title,
    id: a.id,
    hint: a.shortcutHint(apple: apple),
    run: a.run,
  );
  final on = [
    for (final a in actions)
      if (a.listed && a.enabled(state)) a,
  ];
  final q = query.trim();
  if (mode == PaletteMode.projects) return _projectEntries(state, {for (final a in on) a.id: a}, q);
  if (mode == PaletteMode.all) {
    return [
      for (final (group, test) in <(String, bool Function(SpaceHit))>[
        ('Notes', (h) => !h.isTask && !h.isEvent),
        ('Tasks', (h) => h.isTask),
        ('Events', (h) => h.isEvent),
      ])
        for (final h in hits.where(test).take(maxAllHits))
          PaletteEntry(
            group: group,
            title: h.note.summary,
            uid: h.note.uid,
            detail: h.space.name,
            run: (c) => c.state.openHit(h),
          ),
    ];
  }
  if (q.isEmpty) {
    final byId = {for (final a in on) a.id: a};
    final context = state.openItemUid == null
        ? const <AppAction>[]
        : [
            for (final id in contextActionIds)
              if (byId[id] != null) byId[id]!,
          ];
    final recent = [
      for (final id in recents)
        if (byId[id] != null && !context.contains(byId[id])) byId[id]!,
    ];
    final suggested = [
      for (final id in suggestedActionIds)
        if (byId[id] != null &&
            !recent.contains(byId[id]) &&
            !context.contains(byId[id]))
          byId[id]!,
    ];
    final commandsOnly = mode == PaletteMode.commands;
    return [
      for (final a in context) of(a, 'This item'),
      if (!commandsOnly)
        for (final uid in state.recentItemUids())
          _itemHit('Recent items', uid, state.findItem(uid)),
      for (final a in recent) of(a, 'Recent'),
      for (final a in suggested) of(a, 'Suggested'),
      for (final a in on)
        if (!recent.contains(a) &&
            !context.contains(a) &&
            !suggested.contains(a))
          of(a, a.group),
    ];
  }
  final out = <PaletteEntry>[
    for (final a in rankBy(
      q,
      on,
      (a) => a.title,
      (a) => [...a.keywords, a.group],
    ))
      of(a, 'Actions'),
  ];
  if (mode == PaletteMode.commands) return out;
  PaletteEntry hit(String group, String uid, String title) =>
      _hit(group, uid, title);
  out.addAll(
    rankBy(
      q,
      [
        for (final n in state.notes)
          if (!isViewNote(n) && !isThreadNote(n) && !AppState.isFolder(n)) n,
      ],
      (n) => n.summary,
      (n) => [n.description],
    ).take(maxItemHits).map((n) => hit('Notes', n.uid, n.summary)),
  );
  out.addAll(
    rankBy(
      q,
      state.tasks,
      (t) => t.summary,
      (t) => [t.description],
    ).take(maxItemHits).map((t) => hit('Tasks', t.uid, t.summary)),
  );
  out.addAll(
    rankBy(
      q,
      state.events,
      (e) => e.summary,
      (e) => [e.description, e.location],
    ).take(maxItemHits).map((e) => hit('Events', e.uid, e.summary)),
  );
  return out;
}

/// The project picker: the whole Space (while a project is open), then the
/// Space's projects, recent first, narrowed by [q]. Rows run the registry's
/// `project.go.*` actions, so the picker and the palette act the same way.
List<PaletteEntry> _projectEntries(
  AppState state,
  Map<String, AppAction> byId,
  String q,
) {
  PaletteEntry? row(String id, String title) {
    final a = byId[id];
    if (a == null) return null;
    return PaletteEntry(group: 'Projects', title: title, id: id, run: a.run);
  }

  final projects = [
    for (final p in state.projectsByRecent)
      if (byId['project.go.${p.uid}'] != null) p,
  ];
  final ranked = q.isEmpty
      ? projects
      : rankBy(q, projects, (p) => p.summary, (_) => const []);
  final all = row('project.go.all', 'The whole Space');
  return [
    if (all != null && (q.isEmpty || matchScore(q, 'whole space') != null)) all,
    for (final p in ranked)
      ?row(
        'project.go.${p.uid}',
        p.summary.isEmpty ? 'Untitled' : p.summary,
      ),
  ];
}

PaletteEntry _hit(String group, String uid, String title) => PaletteEntry(
  group: group,
  title: title,
  uid: uid,
  // Through openItemIn so a task is also the selected one; the open mode
  // (peek or main) still decides where it shows.
  run: (c) => c.state.catalog == null
      ? c.state.openNote(uid)
      : c.state.openItemIn(c.state.currentSpaceId!, uid),
);

/// A row that opens [item] (a note, task or event) like a search hit.
PaletteEntry _itemHit(String group, String uid, Object? item) =>
    _hit(group, uid, switch (item) {
      final Note n => n.summary,
      final Task t => t.summary,
      final Event e => e.summary,
      _ => '',
    });
