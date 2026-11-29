import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'theme.dart';

/// The checkbox of a row or card in selection mode: the one shared control
/// every list and board view uses to show and toggle a pick. [label] names
/// the item for screen readers. On a phone it sits in a touch-sized box.
class SelectBox extends StatelessWidget {
  const SelectBox({
    super.key,
    required this.selected,
    required this.onToggle,
    required this.label,
  });

  final bool selected;
  final VoidCallback onToggle;
  final String label;

  @override
  Widget build(BuildContext context) => touchBox(
    context,
    square: true,
    Center(
      child: FCheckbox(
        semanticsLabel: 'Select $label',
        value: selected,
        onChange: (_) => onToggle(),
      ),
    ),
  );
}
