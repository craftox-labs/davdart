import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import 'note_menu.dart' show SheetPopoverController;
import 'parts.dart';
import 'popover_track.dart';
import 'property/assignee_property_picker.dart';
import 'property/date_property_picker.dart';
import 'property/option_picker.dart';
import 'property/property_defs.dart';
import 'property/property_trigger.dart' show PropertyPopoverGroup;
import 'property/tag_property_picker.dart';
import 'section_label.dart';
import 'task_parts.dart' show dueDate, dueOfDay;
import 'theme.dart';

/// A board card's properties, from its ⋯ button: the same pickers the item
/// page uses (status, priority, due, labels), so a card can be triaged
/// without opening it. Nothing is added to the card itself but the button.
///
/// One card and one item of either kind: the note and task boards of a saved
/// view and the unified board all show this same popover.
class CardProperties extends StatefulWidget {
  const CardProperties({super.key, required this.state, required this.uid});
  final AppState state;

  /// The note or task the card shows.
  final String uid;

  @override
  State<CardProperties> createState() => _CardPropertiesState();
}

class _CardPropertiesState extends State<CardProperties>
    with TickerProviderStateMixin {
  /// The tap region of this popover; stable while the card is.
  final _group = Object();

  AppState get _state => widget.state;

  /// A note write (these return nothing): it failed when the state says so.
  Future<bool> _note(Future<void> Function() change) async {
    await change();
    return _state.error == null;
  }

  /// Runs [write] after closing the picker, and says why when it fails.
  Future<void> _apply(
    FPopoverController c,
    Future<bool> Function() write, {
    bool close = true,
  }) async {
    if (close) c.hide();
    final ok = await write();
    if (!ok && mounted) {
      _state.reportNotSaved(_state.error ?? 'could not save');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final uid = widget.uid;
    if (_state.taskById(uid) == null && _state.tree.find(uid)?.note == null) {
      return const SizedBox.shrink();
    }
    // Reads the item's current state on every call, so a sheet that stays
    // open after a pick (labels) rebuilds with fresh values.
    Widget panel(BuildContext context, FPopoverController c) {
      final task = _state.taskById(uid);
      final note = task == null ? _state.tree.find(uid)?.note : null;
      if (task == null && note == null) return const SizedBox.shrink();
      final tags = task != null
          ? _state.taskTagsOf(task)
          : _state.noteTagsOf(note!);
      final plan = note == null ? null : PlanItem.fromNote(note);
      final status = task != null ? task.boardStatus : plan?.status ?? 'todo';
      final priority = task != null
          ? priorityBucket(task.priority)
          : (plan?.priorityWord ?? 'none');
      return SingleChildScrollView(
        child: Padding(
          padding: EdgeInsets.symmetric(
            vertical: t.property.cardPopoverPadding,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _label(context, Props.status.label),
              OptionPicker<String>(
                id: 'card-status',
                value: status,
                onPick: (v) {
                  if (v == null) return;
                  _apply(
                    c,
                    () => task != null
                        ? _state.setTaskStatus(task.uid, v)
                        : _note(() => _state.setStatus(note!.uid, v)),
                  );
                },
                options: [
                  for (final o in noteStatusOptions())
                    PickerOption(
                      o.value,
                      o.label,
                      dot: o.dot,
                      enabled:
                          !(o.value == 'done' &&
                              task != null &&
                              _state.taskCompletionBlockerFor(task.uid) !=
                                  null),
                    ),
                ],
              ),
              _label(context, Props.priority.label),
              OptionPicker<String>(
                id: 'card-priority',
                value: priority,
                clearable: true,
                clearLabel: Props.noPriority,
                onPick: (v) {
                  if (v == null) {
                    _apply(
                      c,
                      () => task != null
                          ? _state.setTaskPriority(task.uid, null)
                          : _note(
                              () => _state.setNotePriority(note!.uid, null),
                            ),
                    );
                    return;
                  }
                  _apply(
                    c,
                    () => task != null
                        ? _state.setTaskPriority(task.uid, priorityOfBucket(v))
                        : _note(() => _state.setNotePriority(note!.uid, v)),
                  );
                },
                options: priorityOptions<String>((b) => b),
              ),
              if (task != null) ...[
                _label(context, Props.due.label),
                DatePropertyPicker(
                  id: 'card-due',
                  value: dueDate(task),
                  clearable: true,
                  onPick: (d) => _apply(
                    c,
                    () => _state.setTaskDue(
                      task.uid,
                      d == null ? null : dueOfDay(d, task.due),
                    ),
                  ),
                ),
              ],
              if (note != null) ...[
                _label(context, Props.due.label),
                DatePropertyPicker(
                  id: 'card-due',
                  value: plan?.due,
                  clearable: true,
                  onPick: (d) =>
                      _apply(c, () => _note(() => _state.setNoteDue(uid, d))),
                ),
              ],
              _label(context, Props.assignee.label),
              AssigneePropertyPicker(
                id: 'card-assignee',
                me: _state.meName,
                names: _state.assigneeNames,
                agents: _state.agentNames,
                value: _state.assigneeOfItem((task ?? note)!),
                onPick: (v) async {
                  c.hide();
                  final ok = await _state.setAssignee(uid, v);
                  if (!ok && mounted) {
                    _state.reportNotSaved(_state.error ?? 'could not save');
                  }
                  return ok;
                },
              ),
              _label(context, Props.labels.label),
              TagPropertyPicker(
                id: 'card-labels',
                value: tags,
                suggestions: task != null
                    ? _state.taskTags
                    : ({for (final n in _state.notes) ..._state.noteTagsOf(n)}
                          .toList()
                        ..sort()),
                onPick: (next) async {
                  final ok = await (task != null
                      ? _state.setTaskTags(task.uid, next)
                      : _state.updateNoteTags(note!.uid, next));
                  if (!ok && mounted) {
                    _state.reportNotSaved(_state.error ?? 'could not save');
                  }
                  return ok;
                },
              ),
            ],
          ),
        ),
      );
    }

    final more = IconAction(
      key: Key('card-more-$uid'),
      tooltip: 'Edit properties',
      icon: FLucideIcons.ellipsis,
      onPress: null,
    );
    // A phone gets the same panel as a bottom sheet at full width: a popover
    // anchored on the small button at the card's right edge is pushed off
    // the screen.
    if (narrowLayout(context)) {
      return FTappable(
        semanticsLabel: 'Edit properties',
        onPress: () => _openSheet(panel),
        child: more,
      );
    }
    return TrackPopover(
      builder: (context, pc) => FPopover(
        control: pc,
        groupId: _group,
        popoverBuilder: (context, c) => PropertyPopoverGroup(
          groupId: _group,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: t.property.popoverMinWidth,
              maxWidth: t.property.popoverMaxWidth,
            ),
            child: panel(context, c),
          ),
        ),
        builder: (context, c, child) =>
            FTappable(onPress: c.toggle, child: child!),
        child: more,
      ),
    );
  }

  var _sheetOpen = false;

  Future<void> _openSheet(
    Widget Function(BuildContext, FPopoverController) panel,
  ) async {
    if (_sheetOpen) return;
    _sheetOpen = true;
    final navigator = Navigator.of(context);
    var open = true;
    final c = SheetPopoverController(
      vsync: this,
      close: () {
        if (!open) return;
        open = false;
        navigator.pop();
      },
    );
    try {
      await showFSheet<void>(
        context: context,
        side: FLayout.btt,
        mainAxisMaxRatio: tokensOf(context).property.sheetMaxRatio,
        useSafeArea: true,
        builder: (ctx) => AppSheetSurface(
          child: SizedBox(
            key: const Key('card-properties-sheet'),
            width: double.infinity,
            child: ListenableBuilder(
              listenable: _state,
              builder: (_, _) => panel(ctx, c),
            ),
          ),
        ),
      );
    } finally {
      open = false;
      _sheetOpen = false;
      c.dispose();
    }
  }

  Widget _label(BuildContext context, String text) {
    final p = tokensOf(context).property;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        p.cardLabelSide,
        p.cardLabelTop,
        p.cardLabelSide,
        p.cardLabelBottom,
      ),
      child: SectionLabel(text),
    );
  }
}
