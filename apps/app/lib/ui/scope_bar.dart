import 'activity_section.dart' show showHistoryDialog;

import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../theme/tokens.dart';
import 'edit_note_dialog.dart';
import 'move_space_dialog.dart';
import 'note_menu.dart';
import 'overflow_tip.dart';
import 'option_keys.dart';
import 'parts.dart';
import 'task_menu.dart' show showNewTaskDialog;
import 'theme.dart';

/// The breadcrumb in the Home top bar: "[house] Space" or, inside a folder,
/// "[house] Space › folder". The Space is the root crumb, with the house icon,
/// and a link back to the whole Space. It sits plain on the header row, at a
/// fixed left position: the folder actions live in [ScopeActions] on the
/// right, so scoping never moves it. [label] replaces the Space name (a saved
/// view's name) while no folder is open.
class ScopeCrumbs extends StatefulWidget {
  const ScopeCrumbs({
    super.key,
    required this.state,
    this.label,
    this.compact = false,
  });
  final AppState state;
  final String? label;

  /// Phone: inside a folder the row is "[house] › … › Current", the current
  /// folder taking all the remaining width (up to two lines) and the
  /// ancestors folded into the "…" sheet.
  final bool compact;

  @override
  State<ScopeCrumbs> createState() => _ScopeCrumbsState();
}

class _ScopeCrumbsState extends State<ScopeCrumbs>
    with TickerProviderStateMixin {
  AppState get state => widget.state;

  @override
  Widget build(BuildContext context) {
    final folder = state.scope;
    final t = tokensOf(context);
    final path = <Note>[];
    for (
      var n = folder == null ? null : state.tree.find(folder.uid);
      n != null;
      n = n.parent
    ) {
      path.insert(0, n.note);
    }
    // The Projects container level is skipped: Space > Project > folders.
    if (path.length > 1) {
      final last = path.last;
      path.removeWhere((n) => n != last && isProjectsContainer(n));
    }
    return widget.compact && folder != null
        ? _compact(context, t, path)
        : _crumbs(context, t, path, folder != null);
  }

  String get _space =>
      state.currentSpaceName ?? (state.noWorkspace ? 'No workspace' : 'Notes');

  /// Phone breadcrumb inside a folder: house › … › current.
  Widget _compact(BuildContext context, Tokens t, List<Note> path) {
    final style = paneTitleStyle(t);
    final names = [
      for (final n in path) n.summary.isEmpty ? 'Untitled' : n.summary,
    ];
    final ancestors = path.length > 1
        ? path.sublist(0, path.length - 1)
        : <Note>[];
    Widget sep() => Padding(
      padding: EdgeInsets.symmetric(horizontal: t.space.inlineGapTight),
      child: Text('›', style: style.copyWith(color: t.muted)),
    );
    return Row(
      children: [
        FTappable(
          key: const Key('crumb-space'),
          semanticsLabel: 'Back to all projects',
          onPress: () => state.openFolder(null),
          builder: (_, _, _) => Padding(
            padding: EdgeInsets.all(t.space.inlineGapTight),
            child: Icon(FLucideIcons.house, size: t.icons.lg, color: t.accent),
          ),
        ),
        sep(),
        if (ancestors.isNotEmpty) ...[
          FTappable(
            key: const Key('crumb-more'),
            semanticsLabel: 'Parent folders',
            onPress: () => _showAncestors(context, t, path),
            builder: (_, _, _) => Padding(
              padding: EdgeInsets.symmetric(horizontal: t.space.inlineGapTight),
              child: Text('…', style: style.copyWith(color: t.muted)),
            ),
          ),
          sep(),
        ],
        Expanded(
          child: Semantics(
            label: [_space, ...names].join(' › '),
            excludeSemantics: true,
            child: OverflowTip(
              names.last,
              textKey: const Key('crumb-folder'),
              maxLines: 2,
              style: style,
            ),
          ),
        ),
      ],
    );
  }

  /// Sheet listing the Space root and every ancestor, top-down, indented.
  void _showAncestors(BuildContext context, Tokens t, List<Note> path) {
    final ancestors = path.sublist(0, path.length - 1);
    showMenuSheet(context, this, (ctx, c) {
      FItem row(Key key, IconData icon, String label, int level, String? uid) =>
          FItem(
            key: key,
            prefix: Padding(
              padding: EdgeInsets.only(left: t.space.lg * level),
              child: Icon(icon, size: t.icons.md, color: t.muted),
            ),
            title: Text(label),
            onPress: () {
              c.hide();
              state.openFolder(uid);
            },
          );
      return [
        FItemGroup(
          children: [
            row(
              const Key('crumb-anc-root'),
              FLucideIcons.house,
              _space,
              0,
              null,
            ),
            for (var i = 0; i < ancestors.length; i++)
              row(
                Key('crumb-anc-${i + 1}'),
                FLucideIcons.folder,
                ancestors[i].summary.isEmpty
                    ? 'Untitled'
                    : ancestors[i].summary,
                i + 1,
                ancestors[i].uid,
              ),
          ],
        ),
      ];
    });
  }

  Widget _crumbs(BuildContext context, Tokens t, List<Note> path, bool scoped) {
    final space = (!scoped ? widget.label : null) ?? _space;
    final style = paneTitleStyle(t);
    final sep = Padding(
      padding: EdgeInsets.symmetric(horizontal: t.space.inlineGap),
      child: Text('›', style: style.copyWith(color: t.muted)),
    );
    final folders = path.map((n) => n.summary).where((e) => e.isNotEmpty);
    return Row(
      children: [
        Icon(FLucideIcons.house, size: t.icons.lg, color: t.accent),
        SizedBox(width: t.space.cardPadding),
        Flexible(
          child: scoped
              ? FTappable(
                  key: const Key('crumb-space'),
                  semanticsLabel: 'Back to all projects',
                  onPress: () => leaveProject(state),
                  builder: (_, _, _) =>
                      OverflowTip(space, style: style.copyWith(color: t.muted)),
                )
              : OverflowTip(
                  space,
                  textKey: const Key('crumb-space'),
                  style: style,
                ),
        ),
        if (folders.isNotEmpty) ...[
          sep,
          Flexible(
            flex: 2,
            child: OverflowTip(
              folders.join('  ›  '),
              textKey: const Key('crumb-folder'),
              style: style,
            ),
          ),
        ],
      ],
    );
  }
}

/// The thin row above the narrow layout's content: the folder path once the
/// scope is below a project (or a folder outside one), and the name of a
/// saved view. Nothing at the Space root or on a project itself: the top
/// bar's pill shows those.
class NarrowCrumbs extends StatelessWidget {
  const NarrowCrumbs({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final scope = state.scopeUid;
    final project = scope == null ? null : state.projectIndex.projectOf(scope);
    final belowProject = scope != null && project?.uid != scope;
    final view = state.activeViewName;
    if (!belowProject && view == null) return const SizedBox.shrink();
    return SizedBox(
      key: const Key('content-crumbs'),
      width: double.infinity,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          t.space.cardPadding,
          t.space.inlineGapTight,
          t.space.cardPadding,
          0,
        ),
        child: ScopeCrumbs(state: state, label: view, compact: true),
      ),
    );
  }
}

/// Back to all projects: clears the scope and, when a project page fills the
/// main area, leaves it for Home (the page needs its project).
void leaveProject(AppState state) {
  final onPage = state.mainProjectUid != null;
  state.openFolder(null);
  if (onPage) state.showHome();
}

/// Pin or Unpin of project [folder] on Today's dock (null for a plain
/// folder).
NoteMenuItem? pinItem(AppState state, Note folder) {
  if (!state.projectIndex.isProject(folder.uid)) return null;
  final pinned = state.isProjectPinned(folder.uid);
  return NoteMenuItem(
    pinned ? 'Unpin from Home' : 'Pin to Home',
    pinned ? FLucideIcons.pinOff : FLucideIcons.pin,
    () => state.toggleProjectPin(folder.uid),
    key: Key('scope-pin-${folder.uid}'),
  );
}

/// The label of the action that adds a task under a project or folder: its
/// menus and the command palette share it.
const newTaskInsideLabel = 'New task inside…';

/// "New task inside…" for [folder]: the new-task dialog with the folder as the
/// task's parent. Null when tasks cannot be edited.
NoteMenuItem? newTaskInsideItem(
  BuildContext context,
  AppState state,
  Note folder,
) => state.tasksEditable
    ? NoteMenuItem(
        newTaskInsideLabel,
        FLucideIcons.listPlus,
        () => showNewTaskDialog(context, state, parentUid: folder.uid),
        key: Key('menu-new-task-${folder.uid}'),
      )
    : null;

/// The actions a folder offers, in row order. [includeClose] adds "Back to all
/// projects": the wide bar's menu and the Projects panel's row menu offer
/// it.
List<NoteMenuItem> scopeActionItems(
  BuildContext context,
  AppState state,
  Note folder, {
  bool includeClose = false,
}) => [
  ?pinItem(state, folder),
  ?newTaskInsideItem(context, state, folder),
  if (state.editable) ...[
    if (state.spaces.length > 1)
      NoteMenuItem(
        'Move to Workspace…',
        FLucideIcons.folderInput,
        () => showMoveSpaceDialog(context, state, folder),
        key: const Key('scope-move'),
      ),
    if (state.projectIndex.isProject(folder.uid))
      NoteMenuItem(
        'Settings…',
        FLucideIcons.settings,
        () => showEditProjectDialog(context, state, folder),
        key: const Key('scope-settings'),
      )
    else
      NoteMenuItem(
        'Edit ${editKindOf(folder)}',
        FLucideIcons.pencil,
        () => showEditNoteDialog(context, state, folder),
        key: const Key('scope-edit'),
      ),
    if (state.projectIndex.isProject(folder.uid))
      NoteMenuItem(
        'History…',
        FLucideIcons.history,
        () => showHistoryDialog(context, state, folder.uid),
        key: const Key('scope-history'),
      ),
    NoteMenuItem(
      'Delete project…',
      FLucideIcons.trash2,
      () => state.projectIndex.isProject(folder.uid)
          ? confirmDeleteProject(context, state, folder)
          : confirmDeleteNote(context, state, folder),
      key: const Key('scope-delete'),
      destructive: true,
    ),
  ],
  if (includeClose)
    NoteMenuItem(
      'Back to all projects',
      FLucideIcons.arrowLeft,
      () => leaveProject(state),
      key: const Key('scope-close'),
    ),
];

/// Folder [folder]'s actions as a menu group.
List<FItemGroupMixin> scopeActionsGroup(
  BuildContext context,
  AppState state,
  FPopoverController controller,
  Note folder, {
  bool includeClose = false,
}) => [
  ...menuGroups(context, controller, [
    scopeActionItems(context, state, folder, includeClose: includeClose),
  ]),
];

/// Folder actions (move, edit, delete, close) for the right end of the top
/// bar, folded into one "more" menu on every width; empty when no folder is
/// open. The narrow layout puts the same rows in the scope picker, behind the
/// selected project's (or loose folder's) ⋯ and a long press, see
/// [scopeActionItems].
class ScopeActions extends StatelessWidget {
  const ScopeActions({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final folder = state.scope;
    if (folder == null) return const SizedBox.shrink();
    return _menu(context, folder);
  }
}

extension on ScopeActions {
  Widget _menu(BuildContext context, Note folder) => KeyPopoverMenu(
    menuAnchor: Alignment.topRight,
    childAnchor: Alignment.bottomRight,
    menuBuilder: (ctx, controller, _) => scopeActionsGroup(
      context,
      state,
      controller,
      folder,
      includeClose: true,
    ),
    builder: (ctx, controller, _) => IconAction(
      key: const Key('scope-more'),
      compact: true,
      tooltip: 'Project actions',
      icon: FLucideIcons.ellipsis,
      onPress: controller.toggle,
    ),
  );
}

/// The open folder's description, plain and full width under the header row.
/// Nothing when there is no folder or no text.
class ScopeText extends StatelessWidget {
  const ScopeText({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final folder = state.scope;
    final text = folder?.description.trim() ?? '';
    if (text.isEmpty) return const SizedBox.shrink();
    final t = tokensOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        t.space.cardPadding,
        t.space.inlineGap,
        t.space.cardPadding,
        t.space.inlineGap,
      ),
      child: SizedBox(
        width: double.infinity,
        child: OverflowTip(
          text,
          textKey: const Key('scope-text'),
          maxLines: 3,
          style: t.type.captionStyle.copyWith(color: t.muted),
        ),
      ),
    );
  }
}
