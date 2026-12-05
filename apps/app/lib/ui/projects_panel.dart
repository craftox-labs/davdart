import 'activity_section.dart' show showHistoryDialog;
import 'dot_badge.dart';

import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/key_nav.dart';
import '../state/uid.dart';
import '../state/workspace_session.dart' show WorkspacePage;
import 'edit_note_dialog.dart';
import 'colour_picker.dart' show defaultColourKey;
import 'entity_edit_dialog.dart';
import 'new_folder_dialog.dart';
import 'key_nav_ui.dart';
import 'note_menu.dart';
import 'option_keys.dart';
import 'move_space_dialog.dart';
import 'scope_bar.dart';
import 'section_registry.dart' show workspaceOverviewIcon;
import 'section_label.dart';
import 'parts.dart';
import 'side_panel.dart';
import 'surface.dart';
import 'empty_state.dart';
import 'theme.dart';
import 'workspace_avatar.dart';
import 'workspace_menu.dart';

/// Creates a project (a folder under the Space's Projects container) in the
/// shared create/edit dialog: name, About text, icon and colour. The colour
/// starts on the default of a fresh uid and is stored with the project, so
/// what the preview shows is what it keeps.
Future<void> showNewProjectDialog(BuildContext context, AppState state) {
  final seed = newUid();
  return showEntityEditDialog(
    context,
    title: 'New project',
    id: seed,
    description: '',
    colour: defaultColourKey(context, seed),
    submitLabel: 'Create',
    closeFirst: true,
    nameKey: const Key('new-project-title'),
    submitKey: const Key('new-project-add'),
    onSubmit: (v) async {
      await state.addProject(
        v.name,
        text: v.description,
        colour: v.colour,
        icon: v.icon,
      );
      return null;
    },
  );
}

/// "3 open · 1 review · 2 done"; zero parts are left out, and nothing to
/// count gives an empty text.
String projectCounts(ProjectStats s) => [
  if (s.open > 0) '${s.open} open',
  if (s.review > 0) '${s.review} review',
  if (s.done > 0) '${s.done} done',
].join(' · ');

/// The first row's label in the Projects panel (one place to rename it).
const projectsOverviewLabel = 'Overview';

/// The workspace pages above the projects, in order. They open in the main
/// pane and are never tabs.
const _pageEntries = [
  (
    page: WorkspacePage.overview,
    label: projectsOverviewLabel,
    icon: workspaceOverviewIcon,
  ),
  (page: WorkspacePage.tasks, label: 'Tasks', icon: FLucideIcons.listChecks),
  (
    page: WorkspacePage.calendar,
    label: 'Calendar',
    icon: FLucideIcons.calendar,
  ),
  (page: WorkspacePage.notes, label: 'Notes', icon: FLucideIcons.fileText),
];

/// The Projects panel: the Space's projects, in title order, as cards.
/// A card opens (or focuses) that project's own tab; the Overview row leaves
/// any project and shows the workspace's Home. Row actions are behind the ⋯
/// and a long press. Folders are not drilled here: their notes are the
/// project's Notes view. [onPick] runs after a pick, to close the phone's side
/// menu.
class ProjectsPanel extends StatefulWidget {
  const ProjectsPanel({super.key, required this.state, this.onPick});
  final AppState state;
  final VoidCallback? onPick;

  @override
  State<ProjectsPanel> createState() => _ProjectsPanelState();
}

class _ProjectsPanelState extends State<ProjectsPanel> {
  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final state = widget.state;
    final onPick = widget.onPick;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final ix = state.projectIndex;
        // Title order (case-insensitive), so opening a project does not
        // jump its card to the top. Pickers keep the recent-first list.
        final projects = [...state.projectIndex.projects()]
          ..sort(
            (a, b) =>
                a.summary.toLowerCase().compareTo(b.summary.toLowerCase()),
          );
        final scope = state.scopeUid;
        // The card of the project whose page is open is highlighted.
        final current =
            state.mainProjectUid ??
            (scope == null ? null : ix.projectOf(scope)?.uid);

        /// Selecting a project opens (or focuses) its own tab; the panel stays
        /// the project list. Overview leaves any project: Home is shown first,
        /// then the scope is cleared, so a loose scope saved for Home does not
        /// come back with it.
        Future<void> open(String? uid, [WorkspacePage? page]) async {
          var picked = false;
          await state.guarded(() {
            if (uid == null) {
              state.showHome();
              state.openFolder(null);
              // The user space's Overview row is its Home.
              if (state.hasWorkspacePages) {
                state.showWorkspacePage(page ?? WorkspacePage.overview);
              }
            } else {
              state.openProjectTab(uid);
            }
            picked = true;
          });
          if (picked) onPick?.call();
        }

        // Outside the user space: Overview, Tasks, Calendar, Notes; in it,
        // just the Overview row, which is Home.
        final entries = state.hasWorkspacePages
            ? _pageEntries
            : _pageEntries.take(1).toList();
        final rows = <NavEntry>[
          NavEntry('all', open: (_) => open(null)),
          for (final p in entries)
            if (p.page != WorkspacePage.overview)
              NavEntry('ws-${p.page.name}', open: (_) => open(null, p.page)),
          for (final p in projects)
            NavEntry(p.uid, uid: p.uid, open: (_) => open(p.uid)),
        ];
        state.nav.publish('projects', rows);

        Widget row({
          required Key key,
          required String id,
          required Widget child,
          required VoidCallback onPress,
          bool on = false,
        }) => NavRow(
          nav: state.nav,
          list: 'projects',
          id: id,
          child: FTappable(
            key: key,
            onPress: onPress,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: t.sizes.touchTarget),
              child: Surface(
                selected: on,
                padding: EdgeInsets.symmetric(
                  horizontal: t.space.md,
                  vertical: t.space.sm,
                ),
                child: child,
              ),
            ),
          ),
        );

        /// [folder]'s actions, behind its ⋯ (a long press or a right click
        /// opens them on the card too).
        Widget more(Note folder) => KeyPopoverMenu(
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
            key: Key('scope-more-${folder.uid}'),
            compact: true,
            tooltip: 'Project actions',
            icon: FLucideIcons.ellipsis,
            onPress: controller.toggle,
          ),
        );

        /// A project's actions: rename, a folder inside, a move, delete.
        Widget withActions(Note folder, Widget child) => ActionContextMenu(
          groups: [
            if (ix.projectOf(folder.uid)?.uid == folder.uid && state.editable)
              [
                NoteMenuItem(
                  'Settings…',
                  FLucideIcons.settings,
                  () => showEditProjectDialog(context, state, folder),
                  key: Key('menu-project-settings-${folder.uid}'),
                ),
                NoteMenuItem(
                  'New folder inside…',
                  FLucideIcons.folderPlus,
                  () => showNewFolderDialog(context, state, under: folder),
                  key: Key('menu-project-new-folder-${folder.uid}'),
                ),
                if (state.spaces.length > 1)
                  NoteMenuItem(
                    'Move to Workspace…',
                    FLucideIcons.folderInput,
                    () => showMoveSpaceDialog(context, state, folder),
                    key: const Key('scope-move'),
                  ),
                NoteMenuItem(
                  'History…',
                  FLucideIcons.history,
                  () => showHistoryDialog(context, state, folder.uid),
                  key: Key('menu-project-history-${folder.uid}'),
                ),
                NoteMenuItem(
                  'Delete project…',
                  FLucideIcons.trash2,
                  () => confirmDeleteProject(context, state, folder),
                  key: Key('menu-project-delete-${folder.uid}'),
                ),
              ]
            else
              scopeActionItems(context, state, folder, includeClose: true),
          ],
          child: child,
        );

        String name(Note n) => n.summary.isEmpty ? 'Untitled' : n.summary;

        /// A project row: its avatar and name on one line. Progress and counts
        /// live on the Overview pages.
        Widget project(Note p) {
          final on = current == p.uid;
          return withActions(
            p,
            row(
              key: Key('project-${p.uid}'),
              id: p.uid,
              on: on,
              onPress: () => open(p.uid),
              child: AvatarTitle(
                name(p),
                look: state.projectLook(p),
                text: name(p),
                avatarKey: Key('project-avatar-${p.uid}'),
                trailing: [
                  UnseenDot(state: state, uid: p.uid),
                  // Always laid out, shown only on the open project: the row
                  // keeps its height when it is picked.
                  Visibility(
                    visible: on,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: more(p),
                  ),
                ],
              ),
            ),
          );
        }

        final rest = ix.everythingElse;
        final wsName = state.currentSpaceName?.trim() ?? '';
        return SidePanelFrame(
          title: wsName.isEmpty
              ? const SidePanelTitle('Workspace')
              : AvatarTitle(
                  wsName,
                  look: state.currentWorkspaceLook,
                  title: SidePanelTitle(wsName),
                  avatarKey: const Key('projects-header-avatar'),
                ),
          actions: state.catalog?.currentInfo == null
              ? null
              : WorkspaceMenuButton(
                  keyName: 'ws-menu-panel-${state.catalog!.currentInfo!.id}',
                  state: state,
                  space: state.catalog!.currentInfo!,
                ),
          body: ListView(
            key: const Key('projects-view'),
            scrollCacheExtent: navCacheExtent,
            padding: EdgeInsets.symmetric(horizontal: t.space.lg),
            children: [
              for (final p in entries)
                row(
                  key: Key(
                    p.page == WorkspacePage.overview
                        ? 'projects-all'
                        : 'ws-nav-${p.page.name}',
                  ),
                  id: p.page == WorkspacePage.overview
                      ? 'all'
                      : 'ws-${p.page.name}',
                  on:
                      state.workspacePage == p.page ||
                      (!state.hasWorkspacePages &&
                          state.atHome &&
                          scope == null),
                  onPress: () => open(null, p.page),
                  child: Row(
                    children: [
                      Icon(p.icon, size: t.icons.tree, color: t.muted),
                      SizedBox(width: t.space.sm),
                      Expanded(
                        child: Text(
                          p.label,
                          key: p.page == WorkspacePage.overview
                              ? const Key('projects-overview-label')
                              : Key('ws-nav-label-${p.page.name}'),
                          style: t.type.bodyStyle,
                        ),
                      ),
                    ],
                  ),
                ),
              SectionLabel(
                'Projects',
                key: const Key('projects-label'),
                padding: EdgeInsets.fromLTRB(
                  t.space.cardPadding,
                  t.space.groupInset,
                  t.space.cardPadding,
                  t.space.rowGap,
                ),
                action: state.editable
                    ? IconAction(
                        compact: true,
                        key: const Key('new-project'),
                        tooltip: 'New project',
                        icon: FLucideIcons.plus,
                        onPress: () {
                          onPick?.call();
                          showNewProjectDialog(context, state);
                        },
                      )
                    : null,
              ),
              if (projects.isEmpty)
                Padding(
                  key: const Key('projects-empty'),
                  padding: EdgeInsets.symmetric(
                    horizontal: t.space.md,
                    vertical: t.space.xs,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: t.space.sm,
                    children: [
                      EmptyState(
                        'No projects yet',
                        padding: EdgeInsets.symmetric(
                          horizontal: t.space.md,
                          vertical: t.space.xs,
                        ),
                      ),
                      if (state.editable)
                        ActionButton(
                          'New project',
                          key: const Key('projects-empty-new'),
                          onPress: (_) {
                            onPick?.call();
                            showNewProjectDialog(context, state);
                          },
                        ),
                    ],
                  ),
                ),
              for (final p in projects) project(p),
              Padding(
                key: const Key('projects-else'),
                padding: EdgeInsets.symmetric(
                  horizontal: t.space.md,
                  vertical: t.space.sm,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: t.space.xs,
                  children: [
                    Text(
                      'Not in a project',
                      style: t.type.bodyStyle.copyWith(color: t.muted),
                    ),
                    if (projectCounts(rest).isNotEmpty)
                      Text(
                        projectCounts(rest),
                        key: const Key('projects-else-counts'),
                        style: t.type.captionStyle.copyWith(color: t.muted),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
