import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../theme/tokens.dart';
import 'theme.dart';

/// The one colour picker: the eight palette colours as round swatches, in
/// rows of [SizeTokens.swatchColumns], with a check on the [selected] one.
/// [id] is the entity's stable id: while nothing is chosen the check shows on
/// its default colour, so the picker always agrees with the avatar.
/// Used by every dialog that sets a workspace or project colour.
class ColourPicker extends StatelessWidget {
  const ColourPicker({
    super.key,
    required this.selected,
    required this.onChanged,
    required this.id,
  });

  /// The chosen palette key, or null for none.
  final String? selected;
  final ValueChanged<String> onChanged;

  /// The entity's id (workspace id or project uid).
  final String id;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final shown = selected ?? t.palette.defaultFor(id).key;
    final cols = t.sizes.swatchColumns;
    final all = t.palette.colours;
    Widget swatch(PaletteColour c) {
      final on = shown == c.key;
      return FTappable(
        key: Key('colour-pick-${c.key}'),
        semanticsLabel: c.key,
        selected: on,
        onPress: () => onChanged(c.key),
        builder: (context, states, _) => Container(
          width: t.sizes.swatch,
          height: t.sizes.swatch,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: c.solid, shape: BoxShape.circle),
          child: on
              ? Icon(FLucideIcons.check, size: t.icons.md, color: c.on)
              : null,
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: t.space.inlineGap,
      children: [
        for (var i = 0; i < all.length; i += cols)
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: t.space.inlineGap,
            children: [for (final c in all.skip(i).take(cols)) swatch(c)],
          ),
      ],
    );
  }
}

/// The palette key of the default colour of [id], for a new entity that
/// should store the colour its preview showed.
String defaultColourKey(BuildContext context, String id) =>
    tokensOf(context).palette.defaultFor(id).key;
