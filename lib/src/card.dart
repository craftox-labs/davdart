import 'note.dart';
import 'plan_item.dart';
import 'saved_view.dart' show isStructuralNote;
import 'task.dart';

/// Tag that marks a note as a Card: a unit of project work on the Board (like
/// a GitHub issue) with a status, body, comments and an assignee. Cards are
/// notes; tasks stay VTODOs and notes without the tag are plain reference.
/// Like every `kind-*` tag it is hidden from user tag lists.
const cardTag = 'kind-card';

/// True for a note tagged [cardTag].
bool isCard(Note n) => n.categories.contains(cardTag);

/// The notes that should be cards: they carry a status, are not cards yet,
/// and are not structure (folders, projects, saved views, Personal
/// containers) or comment and inbox items. Pure; nothing is changed.
List<Note> cardMigrationCandidates(Iterable<Note> notes) => [
      for (final n in notes)
        if (!isCard(n) &&
            !isStructuralNote(n) &&
            PlanItem.fromNote(n).status != null)
          n,
    ];

/// Adds [cardTag] to every note [cardMigrationCandidates] finds and returns
/// them. Only the tag changes. The caller saves the notes.
List<Note> applyCardMigration(Iterable<Note> notes) {
  final hit = cardMigrationCandidates(notes);
  for (final n in hit) {
    n.categories.add(cardTag);
  }
  return hit;
}

/// Progress of the tasks linked to a card through their parent link.
class CardTaskProgress {
  const CardTaskProgress(this.done, this.total);
  final int done;
  final int total;

  /// "2/5", or null when no task is linked.
  String? get label => total == 0 ? null : '$done/$total';
}

/// The tasks whose parent is [cardUid] (canceled ones are left out).
List<Task> tasksOfCard(String cardUid, Iterable<Task> tasks) => [
      for (final t in tasks)
        if (t.parentUid == cardUid && t.boardStatus != 'canceled') t,
    ];

/// Done and total of the tasks linked to [cardUid].
CardTaskProgress cardTaskProgress(String cardUid, Iterable<Task> tasks) {
  final linked = tasksOfCard(cardUid, tasks);
  return CardTaskProgress(
    linked.where((t) => t.boardStatus == 'done').length,
    linked.length,
  );
}
