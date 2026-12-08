import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/key_nav.dart';
import '../state/note_drag.dart';
import 'dot_badge.dart';
import 'drag_drop.dart';
import 'key_nav_ui.dart';
import 'motion.dart';
import 'note_menu.dart';
import 'overflow_tip.dart';
import 'surface.dart';
import 'theme.dart';

// The folder tree and the row furniture every notes surface shares: the
// workspace and project Notes pages (NotesListPage's Tree mode) and any
// page-scoped list of the same rows.

final _foldPrev = Expando<Map<String, Set<String>>>('notes-folds');

/// The rows of a folder's subtree: [eager] when it is open (built with the
/// tree), else [lazy] built only if a fold animation needs it.
class _FoldColumn extends StatelessWidget {
  const _FoldColumn({this.eager, required this.lazy});
  final List<Widget>? eager;
  final List<Widget> Function() lazy;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: eager ?? lazy(),
  );
}

/// One notes row's furniture, shared by every notes surface (the main-area
/// lists and the folder tree): the context menu, the drag, the selected tone. A
/// press on a folder is [onFolder] (default: make it the open scope).
Widget notesRowEntry(
  BuildContext context,
  AppState state,
  String uid, {
  required VoidCallback onPick,
  void Function(String uid)? onFolder,
  required NoteDragSource source,
  required Widget child,
  bool on = false,
}) {
  final t = tokensOf(context);
  return NoteContextMenu(
    state: state,
    uid: uid,
    onOpen: onPick,
    child: NoteDraggable(
      uid: uid,
      source: source,
      label: state.tree.find(uid)?.note.summary ?? '',
      child: FTappable(
        onPress: () {
          final n = state.tree.find(uid)?.note;
          if (n == null) return;
          if (AppState.isFolder(n)) {
            if (onFolder != null) {
              onFolder(uid);
            } else {
              state.guarded(() => state.openFolder(uid));
            }
          } else {
            state.clickNote(uid);
          }
          onPick();
        },
        child: Surface(
          selected: on,
          padding: EdgeInsets.symmetric(
            horizontal: t.space.md,
            vertical: t.space.rowInsetSm,
          ),
          child: child,
        ),
      ),
    ),
  );
}

/// The folder tree of a notes surface: [roots] as indented rows with
/// collapsible folders, drops and the notes' context menus. The keyboard rows
/// are added to [rows]. [mode] keeps the fold memory per surface; [scopeOn]
/// marks a folder; a press on a folder is [onFolder] (default: make it the
/// open scope). [navList] is the keyboard list the rows register with
/// ('notes' by default; a page publishes its own).
List<Widget> notesTreeRows(
  BuildContext context,
  AppState state, {
  required List<NoteNode> roots,
  required String mode,
  required List<NavEntry> rows,
  required VoidCallback onPick,
  String? scopeOn,
  void Function(String uid)? onFolder,
  String navList = 'notes',
}) {
  final t = tokensOf(context);
  final projects = state.projectIndex;
  Widget entry(
    String uid, {
    required NoteDragSource source,
    required Widget child,
    bool on = false,
  }) => notesRowEntry(
    context,
    state,
    uid,
    source: source,
    child: child,
    on: on,
    onPick: onPick,
    onFolder: onFolder,
  );
  // Folders that opened or shut since the last build: a bulk change (all
  // of them) folds without animation.
  final prevFolds = (_foldPrev[state] ??= {})[mode];
  final nowFolds = {...state.collapsed};
  final changed = prevFolds == null
      ? 0
      : prevFolds.difference(nowFolds).length +
            nowFolds.difference(prevFolds).length;
  _foldPrev[state]![mode] = nowFolds;
  final foldAnimate = changed <= Motion.maxFolds;

  /// Rows [nodes] show now (open folders count their children), stopping
  /// once past [limit].
  int visibleRows(List<NoteNode> nodes, int limit) {
    var c = 0;
    for (final n in nodes) {
      c++;
      if (n.children.isNotEmpty && !state.collapsed.contains(n.note.uid)) {
        c += visibleRows(n.children, limit - c);
      }
      if (c > limit) return c;
    }
    return c;
  }

  // Rows of [nodes] and (folded in a FadeSize, small subtrees only) of
  // their subtrees. [live] is false inside a collapsed folder: those rows
  // are built (lazily, only while a fold runs) but are not in the keyboard
  // list. A big subtree folds without animation and builds only when open.
  List<Widget> walk(List<NoteNode> nodes, int depth, bool live) {
    final out = <Widget>[];
    for (final n in nodes) {
      final kids = n.children.isNotEmpty;
      final open = !state.collapsed.contains(n.note.uid);
      final on = state.peekUid == n.note.uid || scopeOn == n.note.uid;
      Widget row = entry(
        n.note.uid,
        source: NoteDragSource.tree,
        on: on,
        child: Padding(
          padding: EdgeInsets.only(left: depth * t.sizes.treeIndent),
          child: Row(
            children: [
              SizedBox(
                width: touchWide(context, t.sizes.chevronBox),
                child: kids
                    ? FTappable(
                        semanticsLabel: open ? 'Collapse' : 'Expand',
                        behavior: HitTestBehavior.opaque,
                        onPress: () => state.toggle(n.note.uid),
                        child: Icon(
                          open
                              ? FLucideIcons.chevronDown
                              : FLucideIcons.chevronRight,
                          size: t.icons.md,
                          color: t.muted,
                        ),
                      )
                    : null,
              ),
              if (AppState.isFolder(n.note)) ...[
                Icon(
                  projects.isProject(n.note.uid)
                      ? FLucideIcons.folderKanban
                      : open && kids
                      ? FLucideIcons.folderOpen
                      : FLucideIcons.folder,
                  size: t.icons.tree,
                  color: t.muted,
                ),
                SizedBox(width: t.space.sm),
              ],
              Expanded(
                child: OverflowTip(n.note.summary, style: t.type.bodyStyle),
              ),
              UnseenDot(state: state, uid: n.note.uid),
            ],
          ),
        ),
      );
      if (AppState.isFolder(n.note)) {
        row = MoveDropTarget(
          key: Key('drop-${n.note.uid}'),
          state: state,
          folderUid: n.note.uid,
          child: row,
        );
      }
      final uid = n.note.uid;
      if (live) {
        rows.add(
          NavEntry(
            uid,
            uid: uid,
            tree: true,
            open: (mode) async {
              if (AppState.isFolder(n.note)) {
                await state.guarded(() => state.openFolder(uid));
              } else {
                await state.openNote(uid, mode: mode);
              }
            },
          ),
        );
      }
      out.add(
        NavRow(
          key: ValueKey('nav-notes-$uid'),
          nav: state.nav,
          list: navList,
          id: uid,
          child: row,
        ),
      );
      if (kids) {
        final small = visibleRows(n.children, Motion.maxRows) <= Motion.maxRows;
        if (!small) {
          if (open) out.addAll(walk(n.children, depth + 1, live));
        } else {
          out.add(
            FadeSize(
              key: ValueKey('fold-$uid'),
              visible: open,
              appear: false,
              animate: foldAnimate,
              child: _FoldColumn(
                eager: open ? walk(n.children, depth + 1, live) : null,
                lazy: () => walk(n.children, depth + 1, false),
              ),
            ),
          );
        }
      }
    }
    return out;
  }

  return walk(roots, 0, true);
}
