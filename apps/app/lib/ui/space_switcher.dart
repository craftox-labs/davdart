import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../data/space_catalog.dart';
import '../state/app_state.dart';
import 'menu_row.dart' show menuActionItem;
import 'new_space_dialog.dart';
import 'note_menu.dart';
import 'theme.dart';
import 'workspace_avatar.dart';

/// Hosts the narrow top bar's Space chip: [builder] gets the callback the chip
/// presses. With a catalog it opens the Space switcher sheet; without one (one
/// fixed source) it goes straight to the Projects panel. The host owns the
/// ticker the sheet needs.
class SpaceChipHost extends StatefulWidget {
  const SpaceChipHost({super.key, required this.state, required this.builder});
  final AppState state;
  final Widget Function(BuildContext context, VoidCallback onPress) builder;

  @override
  State<SpaceChipHost> createState() => _SpaceChipHostState();
}

class _SpaceChipHostState extends State<SpaceChipHost>
    with TickerProviderStateMixin {
  @override
  Widget build(BuildContext context) => widget.builder(context, () {
    final s = widget.state;
    if (s.catalog == null) {
      s.openPanel(s.resolveSection(Section.projects));
    } else {
      showSpaceSwitcher(context, this, s);
    }
  });
}

/// The workspaces the switcher lists, in catalog order (never the user space,
/// which is system storage); one hidden from the rail only while it is open.
List<SpaceInfo> switcherSpaces(AppState state) {
  bool shown(SpaceInfo s) => !s.hidden || s.id == state.currentSpaceId;
  return [
    for (final s in state.spaces)
      if (shown(s)) s,
  ];
}

/// The phone's Space switcher: a sheet of the Spaces (the open one checked, a
/// tap switches and closes), then Projects, New Workspace… and the open
/// Space's settings. Dialogs run in [context] once the sheet has closed.
void showSpaceSwitcher(
  BuildContext context,
  TickerProvider vsync,
  AppState state,
) {
  final t = tokensOf(context);
  showMenuSheet(context, vsync, title: state.currentSpaceName, (ctx, c) {
    FItem action(
      String key,
      IconData icon,
      String label,
      VoidCallback run, {
      bool destructive = false,
    }) => menuActionItem(
      t,
      c,
      label,
      icon,
      run,
      key: Key(key),
      destructive: destructive,
    );
    return [
      FItemGroup(
        children: [
          for (final sp in switcherSpaces(state))
            FItem(
              key: Key('switch-space-${sp.id}'),
              title: AvatarTitle(
                sp.name,
                look: state.workspaceLook(sp.id),
                text: sp.name,
              ),
              suffix: sp.id == state.currentSpaceId
                  ? Icon(
                      FLucideIcons.check,
                      key: Key('switch-space-on-${sp.id}'),
                      size: t.icons.md,
                      color: t.accent,
                    )
                  : null,
              onPress: () {
                c.hide();
                state.switchSpace(sp.id);
              },
            ),
        ],
      ),
      FItemGroup(
        children: [
          action(
            'switch-projects',
            FLucideIcons.folderKanban,
            'Projects',
            () => state.openPanel(state.resolveSection(Section.projects)),
          ),
          action(
            'switch-new',
            FLucideIcons.plus,
            'New Workspace…',
            () => showNewSpaceDialog(context, state),
          ),
          if (!state.noWorkspace) ...[
            action(
              'switch-settings',
              FLucideIcons.settings,
              'Workspace settings…',
              () => showEditWorkspaceDialog(context, state),
            ),
          ],
        ],
      ),
      if (!state.noWorkspace)
        FItemGroup(
          children: [
            action(
              'switch-delete',
              FLucideIcons.trash2,
              'Delete this workspace…',
              () => showDeleteSpaceDialog(context, state),
              destructive: true,
            ),
          ],
        ),
    ];
  });
}
