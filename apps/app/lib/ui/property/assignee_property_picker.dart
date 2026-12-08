import 'package:davdart/davdart.dart' show validAssignee;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../state/app_state.dart';
import '../parts.dart';
import '../theme.dart';
import 'option_picker.dart';
import 'property_defs.dart';
import 'property_picker.dart';
import 'property_row.dart';

/// The row text of an assignee: "Me" for the user's own name, `@name` for
/// anyone else, null when nobody (the row shows its placeholder).
String? assigneeLabel(String? assignee, String me) => assignee == null
    ? null
    : assignee == me
    ? 'Me'
    : '@$assignee';

/// Who an item is assigned to, in a picker: the user ("Me") first, then the
/// other [names] seen (creators, comment authors, earlier assignees), a
/// "Unassigned" row that clears it, and a field to type any other name. Each
/// pick commits at once through [onPick], which says whether it went
/// through.
class AssigneePropertyPicker extends StatefulWidget {
  const AssigneePropertyPicker({
    super.key,
    required this.id,
    required this.me,
    required this.names,
    required this.onPick,
    this.value,
    this.agents = const {},
  });

  /// Names the rows' and field's keys (`property-option-<id>-<name>`,
  /// `property-assignee-<id>-field`).
  final String id;

  /// The user's own name, shown as "Me".
  final String me;
  final List<String> names;

  /// The roster's agent names: offered even before they have touched an item,
  /// and marked with the agent icon.
  final Set<String> agents;
  final String? value;
  final Future<bool> Function(String?) onPick;

  @override
  State<AssigneePropertyPicker> createState() => _AssigneePropertyPickerState();
}

class _AssigneePropertyPickerState extends State<AssigneePropertyPicker> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit(String text) {
    String? name;
    try {
      name = validAssignee(text);
    } on FormatException catch (e) {
      // The message names what a name may contain, or why this one is
      // refused (`none`, `all`).
      setState(() => _error = e.message);
      return;
    }
    if (name == null) return;
    setState(() => _error = null);
    widget.onPick(name);
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final names = {widget.me, ...widget.names, ...widget.agents}.toList()
      ..sort(
        (a, b) => a == widget.me
            ? -1
            : b == widget.me
            ? 1
            : a.compareTo(b),
      );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        OptionPicker<String>(
          id: widget.id,
          value: widget.value,
          clearable: true,
          clearLabel: Props.noAssignee,
          onPick: (v) => widget.onPick(v),
          options: [
            for (final n in names)
              PickerOption(
                n,
                n == widget.me ? 'Me' : '@$n',
                icon: widget.agents.contains(n)
                    ? FLucideIcons.bot
                    : Props.assignee.icon,
                hint: n == widget.me
                    ? '@$n'
                    : widget.agents.contains(n)
                    ? 'Agent'
                    : null,
              ),
          ],
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            t.property.formPadding,
            0,
            t.property.formPadding,
            t.property.formPadding,
          ),
          child: field(
            key: Key('property-assignee-${widget.id}-field'),
            controller: _controller,
            hint: 'Someone else…',
            error: _error,
            prefixIcon: FLucideIcons.plus,
            onSubmit: _submit,
          ),
        ),
      ],
    );
  }
}

/// The Assignee row of the item [uid] (a note, task or event): a picker when
/// [edit], else a read-only row. The one definition the three item pages
/// share.
Widget assigneeRow(AppState state, String uid, {required bool edit}) {
  final item = state.findItem(uid);
  final current = item == null ? null : state.assigneeOfItem(item);
  final text = assigneeLabel(current, state.meName);
  if (!edit) {
    return PropertyRow(
      key: const Key('property-assignee'),
      icon: Props.assignee.icon,
      label: Props.assignee.label,
      text: text,
      readOnly: true,
    );
  }
  return PropertyPicker<String>(
    id: Props.assignee.id,
    uid: uid,
    state: state,
    icon: Props.assignee.icon,
    label: Props.assignee.label,
    text: text,
    picker: (context, control, apply) => AssigneePropertyPicker(
      id: Props.assignee.id,
      me: state.meName,
      names: state.assigneeNames,
      agents: state.agentNames,
      value: current,
      onPick: (v) {
        control.hide();
        return apply(v);
      },
    ),
    onPick: (v) => state.setAssignee(uid, v),
  );
}
