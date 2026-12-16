import 'package:davdart/davdart.dart';

import '../ui/section_registry.dart' show workspaceListPages;
import 'app_state.dart';

/// What a parent target is, so a picker can mark it.
enum ParentKind { top, folder, note, task }

/// One place the item being edited can move to: the top level (a null [uid]),
/// a note, a folder, or a task (a task under a task).
class ParentTarget {
  const ParentTarget(this.uid, this.label, this.kind, this.depth);

  final String? uid;
  final String label;
  final ParentKind kind;

  /// How deep in the tree it sits (the picker indents by it).
  final int depth;
}

/// Every place item [forUid] (a note or a task) can move to, in tree order:
/// the top level first, then the notes and folders (indented), then the tasks
/// that can take it. Personal containers are never offered. [exclude] names
/// items that move with it (a bulk): they and everything under them are left
/// out, since a bulk cannot put picked items inside each other.
List<ParentTarget> parentTargets(
  AppState state, {
  required String forUid,
  Set<String> exclude = const {},
}) {
  final targets = <ParentTarget>[
    // Moves go to a project while the workspace list pages are off.
    if (workspaceListPages)
      const ParentTarget(null, 'Top level', ParentKind.top, 0),
  ];
  final task = state.taskById(forUid) != null;
  // An item that does not exist yet (a new-item dialog) has no subtree to avoid.
  final fresh = state.findItem(forUid) == null;
  void collect(List<NoteNode> nodes, int depth) {
    for (final n in nodes) {
      // Nothing excluded, and nothing inside an excluded item: its subtree
      // comes with it.
      if (excludedParentTarget(state, n.note.uid, exclude)) continue;
      final folder = AppState.isFolder(n.note);
      // A note cannot move under itself or into its own subtree.
      if (task || fresh || state.tree.canMove(forUid, n.note.uid)) {
        targets.add(
          ParentTarget(
            n.note.uid,
            n.note.summary,
            folder ? ParentKind.folder : ParentKind.note,
            depth,
          ),
        );
      }
      collect(n.children, depth + 1);
    }
  }

  collect(state.tree.roots, 0);
  if (task) {
    for (final k in state.tasks) {
      if (excludedParentTarget(state, k.uid, exclude)) continue;
      if (state.canMoveTask(forUid, k.uid)) {
        targets.add(ParentTarget(k.uid, k.summary, ParentKind.task, 0));
      }
    }
  }
  return targets;
}

/// Whether [uid] is one of [exclude] or sits under one of them: a bulk move
/// leaves the picked items and their subtrees out of the targets.
bool excludedParentTarget(AppState state, String uid, Set<String> exclude) {
  if (exclude.isEmpty) return false;
  var cur = uid;
  for (var i = 0; i <= state.notes.length + state.tasks.length; i++) {
    if (exclude.contains(cur)) return true;
    final up = switch (state.findItem(cur)) {
      Note n => n.parentUid,
      Task t => t.parentUid,
      _ => null,
    };
    if (up == null) return false;
    cur = up;
  }
  return false;
}
