import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';

import '../../state/app_state.dart';
import '../move_folder_dialog.dart';
import '../parts.dart';
import '../theme.dart';
import 'assignee_property_picker.dart';
import 'date_property_picker.dart';
import 'option_picker.dart';
import 'parent_property_picker.dart';
import 'property_defs.dart';

/// Moves item [uid] (a note, a task or an event) under another item: the one
/// entry every menu and command uses. A note keeps its own dialog (its Personal
/// container and project rules); a task or event gets the same
/// [ParentPropertyPicker] the "belongs to" row opens, with the row's write
/// (and Undo). The dialog closes on a pick.
Future<void> showMoveToParentDialog(
  BuildContext context,
  AppState state,
  String uid,
) {
  final note = state.tree.find(uid)?.note;
  if (note != null) return showMoveFolderDialog(context, state, note);
  return _showParentPickerDialog(context, state, uid);
}

Future<void> _showParentPickerDialog(
  BuildContext context,
  AppState state,
  String uid,
) => showAppDialog(
  context,
  title: Props.moveLabel,
  width: tokensOf(context).property.dialogWidth,
  content: Builder(
    builder: (ctx) => ParentPropertyPicker(
      id: 'move',
      state: state,
      uid: uid,
      onPick: (v) async {
        Navigator.of(ctx).pop();
        final ok = switch (state.findItem(uid)) {
          Note _ => await state.setNoteParent(uid, v),
          Task _ => await state.setTaskParent(uid, v),
          Event _ => await state.setEventParent(uid, v),
          _ => false,
        };
        if (!ok) state.reportNotSaved(state.error ?? 'could not move');
        return ok;
      },
    ),
  ),
  actions: const [],
);

/// A date property in a dialog, through the shared [DatePropertyPicker]:
/// [onPick] gets the picked day (a UTC date) or null for Clear; the dialog
/// closes on a pick.
Future<void> showDateDialog(
  BuildContext context, {
  required PropertyDef def,
  required DateTime? value,
  required ValueChanged<DateTime?> onPick,
  bool clearable = false,
  String? held,
}) => showAppDialog(
  context,
  title: def.setLabel,
  width: tokensOf(context).property.dialogWidth,
  content: Builder(
    builder: (ctx) => DatePropertyPicker(
      id: def.id,
      value: value,
      clearable: clearable,
      held: held,
      onPick: (d) {
        Navigator.of(ctx).pop();
        onPick(d);
      },
    ),
  ),
  actions: const [],
);

String _bulkTitle(PropertyDef def, AppState state) =>
    '${def.setLabel} · ${state.selectedCount} selected';

/// Status for every picked item, in the shared option picker; the dialog
/// closes on a pick.
Future<void> showBulkStatusDialog(BuildContext context, AppState state) =>
    showAppDialog(
      context,
      title: _bulkTitle(Props.status, state),
      width: tokensOf(context).property.dialogWidth,
      content: Builder(
        builder: (ctx) => OptionPicker<String>(
          id: 'bulk-status',
          options: taskStatusOptions(),
          onPick: (v) {
            Navigator.of(ctx).pop();
            if (v != null) state.bulkSetStatus(v);
          },
        ),
      ),
      actions: const [],
    );

/// Priority for every picked item (the first row clears it).
Future<void> showBulkPriorityDialog(BuildContext context, AppState state) =>
    showAppDialog(
      context,
      title: _bulkTitle(Props.priority, state),
      width: tokensOf(context).property.dialogWidth,
      content: Builder(
        builder: (ctx) => OptionPicker<String>(
          id: 'bulk-priority',
          clearable: true,
          clearLabel: Props.noPriority,
          options: priorityOptions<String>((b) => b),
          onPick: (v) {
            Navigator.of(ctx).pop();
            state.bulkSetPriority(v);
          },
        ),
      ),
      actions: const [],
    );

/// An assignee for every picked item, in the shared assignee picker (`me` is
/// the user's own name; anyone else gets an inbox item, as a single
/// assignment does).
Future<void> showBulkAssignDialog(BuildContext context, AppState state) =>
    showAppDialog(
      context,
      title: _bulkTitle(Props.assignee, state),
      width: tokensOf(context).property.dialogWidth,
      content: Builder(
        builder: (ctx) => AssigneePropertyPicker(
          id: 'bulk-assignee',
          me: state.meName,
          names: state.assigneeNames,
          agents: state.agentNames,
          onPick: (v) async {
            Navigator.of(ctx).pop();
            await state.bulkAssign(v);
            return true;
          },
        ),
      ),
      actions: const [],
    );

/// A project (or other parent) for every picked item, in the shared parent
/// picker.
Future<void> showBulkMoveDialog(BuildContext context, AppState state) =>
    showAppDialog(
      context,
      title: '${Props.moveLabel} · ${state.selectedCount} selected',
      width: tokensOf(context).property.dialogWidth,
      content: Builder(
        builder: (ctx) => ParentPropertyPicker(
          id: 'bulk-move',
          state: state,
          uid: '',
          // The picked items move together: none of them, and nothing under
          // them, can be the destination.
          exclude: state.selectedUids.toSet(),
          onPick: (v) async {
            Navigator.of(ctx).pop();
            await state.bulkMove(v);
            return true;
          },
        ),
      ),
      actions: const [],
    );

/// Asks before deleting every picked item; one Undo brings them back.
Future<void> confirmBulkDelete(BuildContext context, AppState state) {
  final n = state.selectedCount;
  return showAppDialog(
    context,
    destructive: true,
    title: 'Delete $n item${n == 1 ? '' : 's'}?',
    content: const Text(
      'Tasks and notes under them move up. Undo restores them.',
    ),
    actions: [
      const CancelButton(),
      ActionButton(
        'Delete',
        key: const Key('bulk-delete-confirm'),
        onPress: (ctx) {
          Navigator.of(ctx).pop();
          state.bulkDelete();
        },
      ),
    ],
  );
}
