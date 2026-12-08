import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../data/space_catalog.dart';
import '../state/app_state.dart';
import 'new_space_dialog.dart';
import 'note_menu.dart';
import 'option_keys.dart';
import 'parts.dart';

/// The one workspace menu, built once for [sp]: Settings…, Refresh and Hide
/// from (or Show on) the rail, then, apart, Remove from this device… and
/// Delete from server…. The rail avatar's right-click, the ⋯ of the panel
/// header, the ⋯ of the workspace page header and the rows of Account >
/// Workspaces all show these groups. The user space only offers what is
/// valid for it (Settings and Refresh); the open workspace is not offered
/// removal, and a hidden-from-rail toggle never applies to it.
List<List<NoteMenuItem>> workspaceMenuGroups(
  BuildContext context,
  AppState state,
  SpaceInfo sp,
) {
  final on = sp.id == state.currentSpaceId;
  final isUserSpace = sp.id == state.catalog?.userSpaceId;
  final isHidden = sp.hidden && !isUserSpace;
  return [
    [
      // The way into a hidden Space, which has no avatar on the rail (and on a
      // phone the palette is hard to reach).
      if (!isUserSpace && !on)
        NoteMenuItem(
          'Open',
          FLucideIcons.folderOpen,
          () async {
            if (!await state.switchSpace(sp.id)) return;
            state.openPanel(state.resolveSection(Section.projects));
          },
          key: Key('ws-menu-open-${sp.id}'),
        ),
      NoteMenuItem(
        'Settings…',
        FLucideIcons.settings,
        () => showEditWorkspaceDialog(
          context,
          state,
          id: sp.id,
          currentName: sp.name,
        ),
        key: Key('ws-menu-settings-${sp.id}'),
      ),
      NoteMenuItem(
        'Refresh',
        FLucideIcons.refreshCw,
        state.refreshSpaces,
        key: Key('ws-menu-refresh-${sp.id}'),
        enabled: state.catalog?.account != null,
      ),
      if (!isUserSpace && !on)
        NoteMenuItem(
          isHidden ? 'Show on rail' : 'Hide from rail',
          isHidden ? FLucideIcons.eye : FLucideIcons.eyeOff,
          () => state.setSpaceHidden(sp.id, hidden: !isHidden),
          key: Key('ws-menu-hide-${sp.id}'),
        ),
    ],
    [
      if (!isUserSpace && !on)
        NoteMenuItem(
          'Remove from this device…',
          FLucideIcons.trash2,
          () => showRemoveSpaceDialog(context, state, sp),
          key: Key('ws-menu-remove-${sp.id}'),
        ),
      if (!isUserSpace && !on && sp.onServer)
        NoteMenuItem(
          'Delete from server…',
          FLucideIcons.cloudOff,
          () => showDeleteFromServerDialog(context, state, sp: sp),
          key: Key('ws-menu-delete-server-${sp.id}'),
        ),
    ],
  ];
}

/// Right-click (or long-press) on [child] opens workspace [sp]'s menu.
class WorkspaceContextMenu extends StatelessWidget {
  const WorkspaceContextMenu({
    super.key,
    required this.state,
    required this.space,
    required this.child,
  });
  final AppState state;
  final SpaceInfo space;
  final Widget child;

  @override
  Widget build(BuildContext context) => ActionContextMenu(
    groups: workspaceMenuGroups(context, state, space),
    child: child,
  );
}

/// The ⋯ button of workspace [space]'s menu, `ws-menu-<id>`.
class WorkspaceMenuButton extends StatelessWidget {
  const WorkspaceMenuButton({
    super.key,
    required this.state,
    required this.space,
    this.compact = true,
    this.keyName,
  });
  final AppState state;
  final SpaceInfo space;
  final bool compact;

  /// The button's key when it is not `ws-menu-<id>` (the panel header's, so
  /// two of them on one screen stay apart).
  final String? keyName;

  @override
  Widget build(BuildContext context) => KeyPopoverMenu(
    menuAnchor: Alignment.topRight,
    childAnchor: Alignment.bottomRight,
    menuBuilder: (ctx, controller, _) => [
      for (final g in workspaceMenuGroups(context, state, space))
        if (g.isNotEmpty) FItemGroup(children: menuRows(ctx, controller, g)),
    ],
    builder: (ctx, controller, _) => IconAction(
      key: Key(keyName ?? 'ws-menu-${space.id}'),
      compact: compact,
      tooltip: 'Workspace actions',
      icon: FLucideIcons.ellipsis,
      onPress: controller.toggle,
    ),
  );
}
