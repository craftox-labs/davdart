import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import 'card_box.dart';
import 'motion.dart';
import 'parts.dart';
import 'property/property_defs.dart';
import 'property/property_dialog.dart';
import 'theme.dart';

/// Puts the [BulkBar] over [child] while items are picked: at the bottom of
/// the pane on a wide layout, across the top on a phone (the bottom bar and
/// the add button stay usable under it). Mounted once by the shell inside the
/// pane, so its side inset is the page's and it lines up with the list under
/// it.
class BulkBarHost extends StatelessWidget {
  const BulkBarHost({super.key, required this.state, required this.child});
  final AppState state;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      final t = tokensOf(context);
      final narrow = narrowLayout(context);
      return Stack(
        children: [
          Positioned.fill(child: child),
          if (state.selecting)
            Positioned(
              left: t.space.pagePaddingH,
              right: t.space.pagePaddingH,
              top: narrow ? t.space.md : null,
              bottom: narrow ? null : t.space.lg,
              child: Align(
                alignment: narrow ? Alignment.topLeft : Alignment.bottomLeft,
                child: SlideFade(
                  from: narrow ? AxisDirection.up : AxisDirection.down,
                  child: BulkBar(state: state),
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// The action bar of a selection: "N selected" and the actions that change
/// all of it (status, priority, assignee, project, delete), then Clear. Each
/// action opens the shared picker or dialog for it; the change is one Undo.
class BulkBar extends StatelessWidget {
  const BulkBar({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final n = state.selectedCount;
    final edit = state.editable || state.tasksEditable;
    final narrow = narrowLayout(context);
    Widget action(String id, IconData icon, String tip, VoidCallback onPress) =>
        IconAction(
          key: Key('bulk-$id'),
          icon: icon,
          tooltip: tip,
          onPress: edit ? onPress : null,
        );
    final head = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconAction(
          key: const Key('bulk-clear'),
          icon: FLucideIcons.x,
          tooltip: 'Clear selection (Esc)',
          onPress: state.clearSelection,
        ),
        SizedBox(width: t.space.inlineGap),
        Flexible(
          child: Text(
            '$n selected',
            key: const Key('bulk-count'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.type.bodyStrong,
          ),
        ),
      ],
    );
    final actions = [
      action(
        'status',
        Props.status.icon,
        'Status',
        () => showBulkStatusDialog(context, state),
      ),
      action(
        'priority',
        Props.priority.icon,
        'Priority',
        () => showBulkPriorityDialog(context, state),
      ),
      action(
        'assign',
        Props.assignee.icon,
        'Assign',
        () => showBulkAssignDialog(context, state),
      ),
      action(
        'move',
        Props.moveIcon,
        Props.moveLabel,
        () => showBulkMoveDialog(context, state),
      ),
      action(
        'delete',
        FLucideIcons.trash2,
        'Delete',
        () => confirmBulkDelete(context, state),
      ),
    ];
    return CardBox(
      key: const Key('bulk-bar'),
      padding: EdgeInsets.symmetric(
        horizontal: t.space.cardPadding,
        vertical: t.space.rowGap,
      ),
      constraints: BoxConstraints(maxWidth: t.sizes.bulkBar),
      child: narrow
          // A phone: the count on its own line, the actions spread below.
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                head,
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: actions,
                ),
              ],
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                head,
                SizedBox(width: t.space.md),
                ...actions,
              ],
            ),
    );
  }
}
