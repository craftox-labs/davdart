import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'entity_icons.dart';
import 'theme.dart';

/// The one icon picker: a grid of the shared icon set ([entityIcons]) with a
/// ring on the [selected] one. Pressing the selected icon again clears it
/// (the icon is optional: none shows the initial). Used by every dialog that
/// sets a workspace or project icon.
class IconPicker extends StatelessWidget {
  const IconPicker({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  /// The chosen icon name, or null for none.
  final String? selected;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    // A wrapping grid with a greatest height: past it the grid scrolls inside
    // the dialog, and a focused cell scrolls into view.
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: t.sizes.pickerMaxHeight),
      child: SingleChildScrollView(
        key: const Key('icon-picker-scroll'),
        child: Wrap(
          spacing: t.space.inlineGap,
          runSpacing: t.space.inlineGap,
          children: [
            for (final e in entityIcons.entries)
              FTappable(
                key: Key('icon-pick-${e.key}'),
                semanticsLabel: e.key,
                selected: selected == e.key,
                onPress: () => onChanged(selected == e.key ? null : e.key),
                builder: (context, states, _) {
                  final on = selected == e.key;
                  return Container(
                    width: t.sizes.pickerCell,
                    height: t.sizes.pickerCell,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: on ? t.accentTint : t.field,
                      borderRadius: BorderRadius.circular(t.radii.control),
                      border: Border.all(
                        color: on ? t.accent : t.field,
                        width: t.borders.focus,
                      ),
                    ),
                    child: Icon(
                      e.value,
                      size: t.icons.md,
                      color: on ? t.accent : t.fg,
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
