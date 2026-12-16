import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'parts.dart' show IconAction;
import 'property/option_picker.dart';
import 'property/property_trigger.dart';

/// What an add control can create. Each kind's label and icon live here, so
/// every add button, menu and picker names and draws it the same way.
enum AddKind {
  card('New card', FLucideIcons.squareKanban),
  note('New note', FLucideIcons.filePlus),
  task('New task', FLucideIcons.listPlus),
  event('New event', FLucideIcons.calendarPlus),
  inbox('Capture', FLucideIcons.inbox);

  const AddKind(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// The one add control: a "+" for [kinds]. With one kind it is a plain button
/// (key [buttonKey]) that picks it at once; with several it opens an
/// [OptionPicker] of them (rows keyed `property-option-<id>-<kind name>`, the
/// narrow sheet [sheetKey]). [onPick] gets the chosen kind.
class AddTypeButton extends StatelessWidget {
  const AddTypeButton({
    super.key,
    required this.id,
    required this.kinds,
    required this.onPick,
    this.buttonKey,
    this.sheetKey,
    this.suffix = '',
    this.onOpenChanged,
    this.popoverWidth,
  }) : assert(kinds.length > 0);

  final String id;
  final List<AddKind> kinds;
  final ValueChanged<AddKind> onPick;
  final Key? buttonKey;
  final Key? sheetKey;

  /// Appended to the tooltip and label, e.g. ` in Backlog`.
  final String suffix;
  final ValueChanged<bool>? onOpenChanged;
  final double? popoverWidth;

  @override
  Widget build(BuildContext context) {
    Widget button(VoidCallback onPress, String tip) => IconAction(
      compact: true,
      key: buttonKey,
      tooltip: tip,
      icon: FLucideIcons.plus,
      onPress: onPress,
    );
    if (kinds.length == 1) {
      final kind = kinds.single;
      return button(() => onPick(kind), '${kind.label}$suffix');
    }
    final label = 'New ${kinds.map((k) => k.name).join(' or ')}$suffix';
    return PropertyTrigger(
      sheetKey: sheetKey,
      label: label,
      onOpenChanged: onOpenChanged,
      popoverWidth: popoverWidth,
      picker: (context, control) => OptionPicker<String>(
        id: id,
        onPick: (kind) {
          control.hide();
          for (final k in kinds) {
            if (k.name == kind) onPick(k);
          }
        },
        options: [
          for (final k in kinds) PickerOption(k.name, k.label, icon: k.icon),
        ],
      ),
      // The trigger's own tap target takes the press; the button is what it
      // looks like (a disabled button would swallow the press instead).
      child: IgnorePointer(child: button(() {}, label)),
    );
  }
}
