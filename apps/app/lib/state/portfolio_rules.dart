import 'package:davdart/davdart.dart';

import 'workspace_stats.dart';

/// Shared words: a project with no name, the title of a status update note
/// and the Portfolio's flag for a project whose update is overdue.
const untitledName = 'Untitled';
const updateTitle = 'Status update';
const staleLabel = 'stale';

/// [p]'s name, or [untitledName] when it has none.
String projectName(Note p) => p.summary.isEmpty ? untitledName : p.summary;

/// The label of a project health word (`on-track`, `at-risk`, `off-track`);
/// null (no update) reads "No update".
String healthLabel(String? health) => switch (health) {
  'on-track' => 'On track',
  'at-risk' => 'At risk',
  'off-track' => 'Off track',
  _ => 'No update',
};

/// One Portfolio row: a project's counts plus what its status updates and its
/// own header say. Pure data; the page only lays it out.
class PortfolioEntry {
  const PortfolioEntry({
    required this.uid,
    required this.name,
    required this.row,
    required this.cardsDone,
    required this.cardsTotal,
    required this.health,
    required this.stale,
    required this.due,
  });
  final String uid, name;

  /// The project's work counts (tasks and cards).
  final ProjectRow row;

  /// Cards (status notes) finished and all, the progress the Portfolio shows.
  final int cardsDone, cardsTotal;

  /// The health of the latest status update (`on-track`, `at-risk`,
  /// `off-track`), or null with no update (or one with no known health).
  final String? health;

  /// Open work and no update within the stale window ([updateMissing]).
  final bool stale;

  /// The project's own due day (its Details), not the next task's; or null.
  final DateTime? due;

  double get cardProgress => cardsTotal == 0 ? 0 : cardsDone / cardsTotal;
}

/// The Portfolio rows of [projects] (each with its note, for the due day),
/// from the workspace's [items] and its status-update [updates]. [projectOf]
/// gives the project uid an item sits under (null: none).
List<PortfolioEntry> buildPortfolio({
  required Iterable<Note> projects,
  required Iterable<WorkItem> items,
  required Iterable<Note> updates,
  required String? Function(String uid) projectOf,
  required DateTime now,
}) {
  final byProject = <String?, List<WorkItem>>{};
  for (final i in items) {
    (byProject[projectOf(i.uid)] ??= []).add(i);
  }
  return [
    for (final p in projects)
      () {
        final own = byProject[p.uid] ?? const <WorkItem>[];
        final name = projectName(p);
        final row = ProjectRow.of(p.uid, name, own, now);
        final cards = [
          for (final i in own)
            if (i.task == null) i,
        ];
        final latest = latestUpdate(p.uid, updates);
        return PortfolioEntry(
          uid: p.uid,
          name: name,
          row: row,
          cardsDone: cards.where((i) => i.done).length,
          cardsTotal: cards.length,
          health: latest == null ? null : healthOf(latest),
          stale: updateMissing(latest, now, hasOpenWork: row.open > 0),
          due: PlanItem.fromNote(p).due,
        );
      }(),
  ];
}

/// Items that need a look, across projects: [overdue] (oldest due first) and
/// [unassigned] open ones (soonest due first, undated last).
class Attention {
  const Attention({required this.overdue, required this.unassigned});
  final List<WorkItem> overdue, unassigned;
  bool get isEmpty => overdue.isEmpty && unassigned.isEmpty;
}

/// Overdue and unassigned open [items] that sit in a project. An item is
/// unassigned when [assigneeOf] gives null or an empty name for it.
Attention attentionOf({
  required Iterable<WorkItem> items,
  required String? Function(String uid) projectOf,
  required String? Function(String uid) assigneeOf,
  required DateTime now,
}) {
  final inProject = [
    for (final i in items)
      if (!i.done && projectOf(i.uid) != null) i,
  ];
  int byDue(WorkItem a, WorkItem b) {
    final x = a.due, y = b.due;
    if (x != null && y != null) {
      final c = x.compareTo(y);
      if (c != 0) return c;
    } else if (x != null || y != null) {
      return x == null ? 1 : -1;
    }
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

  return Attention(
    overdue: [
      for (final i in inProject)
        if (i.overdueAt(now)) i,
    ]..sort(byDue),
    unassigned: [
      for (final i in inProject)
        if ((assigneeOf(i.uid) ?? '').isEmpty) i,
    ]..sort(byDue),
  );
}

/// Cards (status notes, not tasks) per status word, for the Board progress
/// bar.
Map<String, int> cardsByStatus(Iterable<WorkItem> items) {
  final out = <String, int>{};
  for (final i in items) {
    if (i.task == null) out[i.status] = (out[i.status] ?? 0) + 1;
  }
  return out;
}

/// Overdue count per project uid (open items only), for the Projects panel.
Map<String, int> overdueByProject(
  Iterable<WorkItem> items,
  String? Function(String uid) projectOf,
  DateTime now,
) {
  final out = <String, int>{};
  for (final i in items) {
    final p = projectOf(i.uid);
    if (p != null && i.overdueAt(now)) out[p] = (out[p] ?? 0) + 1;
  }
  return out;
}
