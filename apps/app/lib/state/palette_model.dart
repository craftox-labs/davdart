import 'dart:async';

import 'package:davdart/davdart.dart';

import 'action_match.dart';
import 'app_action.dart';
import 'app_state.dart';
import 'portfolio_rules.dart' show projectName;
import 'task_rules.dart' show taskDueDay;

/// The kind of item a palette hit opens (its icon).
enum PaletteKind { note, task, event }

/// The heading of the recently opened items, and of the recently run actions.
const paletteRecentItems = 'Recently opened';
const paletteRecentCommands = 'Recent commands';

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
    this.kind,
    this.project,
    this.due,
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

  /// What an item hit is (its icon); null for an action.
  final PaletteKind? kind;

  /// The name of the project the hit sits in, and its due day: the row's
  /// secondary text.
  final String? project;
  final DateTime? due;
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

/// [actions] with the destructive ones moved to the end of their group, the
/// groups kept in the order they first appear.
List<AppAction> _destructiveLast(Iterable<AppAction> actions) {
  final byGroup = <String, List<AppAction>>{};
  for (final a in actions) {
    (byGroup[a.group] ??= []).add(a);
  }
  return [
    for (final g in byGroup.values) ...[
      ...g.where((a) => !a.destructive),
      ...g.where((a) => a.destructive),
    ],
  ];
}

/// The rows for [query]: with no query, the recently opened items, then the
/// enabled actions with the [recents] first (grouped by their own group), and
/// the actions for the open item last; with one, matching notes, tasks and
/// events of the open Space, then matching actions. Destructive actions close
/// their section. Opening an item goes through [AppState.openMode].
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
    hint: a.shortcutHint(apple: apple, vim: state.vimKeys),
    run: a.run,
  );
  final on = [
    for (final a in actions)
      if (a.listed && a.enabled(state)) a,
  ];
  final q = query.trim();
  if (mode == PaletteMode.projects)
    return _projectEntries(state, {for (final a in on) a.id: a}, q);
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
            kind: h.isTask
                ? PaletteKind.task
                : h.isEvent
                ? PaletteKind.event
                : PaletteKind.note,
            due: switch (h) {
              SpaceHit(task: final Task t) => taskDueDay(t),
              SpaceHit(task: null, event: null) => PlanItem.fromNote(
                h.note,
              ).due,
              _ => null,
            },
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
      if (!commandsOnly)
        for (final uid in state.recentItemUids())
          _itemHit(state, paletteRecentItems, state.findItem(uid)),
      for (final a in _destructiveLast(recent)) of(a, paletteRecentCommands),
      for (final a in suggested) of(a, 'Suggested'),
      for (final a in _destructiveLast([
        for (final a in on)
          if (!recent.contains(a) &&
              !context.contains(a) &&
              !suggested.contains(a))
            a,
      ]))
        of(a, a.group),
      for (final a in context) of(a, 'This item'),
    ];
  }
  final ranked = rankBy(q, on, (a) => a.title, (a) => [...a.keywords, a.group]);
  final commands = [
    for (final a in ranked)
      if (!a.destructive) a,
    for (final a in ranked)
      if (a.destructive) a,
  ];
  final out = <PaletteEntry>[];
  if (mode != PaletteMode.commands) {
    out.addAll(
      rankBy(
        q,
        [
          for (final n in state.notes)
            if (!isViewNote(n) && !isThreadNote(n) && !AppState.isFolder(n)) n,
        ],
        (n) => n.summary,
        (n) => [n.description],
      ).take(maxItemHits).map((n) => _itemHit(state, 'Notes', n)),
    );
    out.addAll(
      rankBy(
        q,
        state.tasks,
        (t) => t.summary,
        (t) => [t.description],
      ).take(maxItemHits).map((t) => _itemHit(state, 'Tasks', t)),
    );
    out.addAll(
      rankBy(
        q,
        state.events,
        (e) => e.summary,
        (e) => [e.description, e.location],
      ).take(maxItemHits).map((e) => _itemHit(state, 'Events', e)),
    );
  }
  out.addAll([for (final a in commands) of(a, 'Actions')]);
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
      ?row('project.go.${p.uid}', p.summary.isEmpty ? 'Untitled' : p.summary),
  ];
}

/// A row that opens [item] (a note, task or event) like a search hit: its
/// kind, the project it sits in and its due day for the row.
PaletteEntry _itemHit(AppState state, String group, Object? item) {
  final (uid, title, kind, due) = switch (item) {
    final Note n => (
      n.uid,
      n.summary,
      PaletteKind.note,
      PlanItem.fromNote(n).due,
    ),
    final Task t => (t.uid, t.summary, PaletteKind.task, taskDueDay(t)),
    final Event e => (e.uid, e.summary, PaletteKind.event, null),
    _ => ('', '', null, null),
  };
  final from = switch (item) {
    Task(:final parentUid) || Event(:final parentUid) => parentUid,
    _ => uid.isEmpty ? null : uid,
  };
  final project = from == null ? null : state.projectIndex.projectOf(from);
  return PaletteEntry(
    group: group,
    title: title,
    uid: uid,
    kind: kind,
    project: project == null ? null : projectName(project),
    due: due,
    // Through openItemIn so a task is also the selected one; the open mode
    // (peek or main) still decides where it shows.
    run: (c) => c.state.catalog == null
        ? c.state.openNote(uid)
        : c.state.openItemIn(c.state.currentSpaceId!, uid),
  );
}
