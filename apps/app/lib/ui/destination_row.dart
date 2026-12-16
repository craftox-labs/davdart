import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import 'move_folder_dialog.dart';
import 'theme.dart';

/// Where a new note or folder is created: under [uid], or at Personal's top
/// ([personal]) or the Space's top level (both null/false).
class Destination {
  const Destination(this.uid, {this.personal = false});
  final String? uid;
  final bool personal;
}

/// "General" (nothing chosen) or the folder path (Project / Folder).
String destinationLabel(AppState state, Destination d) {
  final uid = d.uid;
  final node = uid == null ? null : state.tree.find(uid);
  if (node == null) {
    // Nothing chosen: the item goes into the workspace's General project.
    final g = state.generalProject;
    return g == null || g.summary.isEmpty ? AppState.generalTitle : g.summary;
  }
  final names = <String>[];
  for (var n = node; ;) {
    names.insert(0, n.note.summary.isEmpty ? 'Untitled' : n.note.summary);
    final up = n.parent;
    if (up == null) break;
    n = up;
  }
  return names.join(' / ');
}

/// The phone's one-line `In:` path row of the new note and new folder
/// dialogs; a tap opens the Move dialog's folder list. Narrow only.
class DestinationRow extends StatelessWidget {
  const DestinationRow({
    super.key,
    required this.state,
    required this.value,
    required this.onChanged,
  });
  final AppState state;
  final Destination value;
  final ValueChanged<Destination> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return FItem(
      key: const Key('dest-row'),
      prefix: Icon(FLucideIcons.folderInput, size: t.icons.lg),
      title: Text(
        'In: ${destinationLabel(state, value)}',
        overflow: TextOverflow.ellipsis,
      ),
      suffix: Icon(FLucideIcons.chevronRight, size: t.icons.md),
      onPress: () => showFolderDestinationPicker(
        context,
        state,
        current: value.uid,
        onPick: (uid, {required personal}) =>
            onChanged(Destination(uid, personal: personal)),
      ),
    );
  }
}
