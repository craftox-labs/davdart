import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'surface.dart';
import 'theme.dart';

/// The one shell of a list row (note, task, event, inbox, agenda): a tappable
/// square [Surface] at the list's row height ([SizeTokens.listRow], the touch
/// target on the narrow layout) and the row padding, with the selected and
/// hover tones. The row's own content is [child]; put its leading glyph in a
/// [ListLead] so every title starts at one x, and its trailing time or actions
/// at the end of the row. [onPress] null leaves the row inert.
class AppRow extends StatelessWidget {
  const AppRow({
    super.key,
    required this.child,
    this.onPress,
    this.selected = false,
    this.tapKey,
  });
  final Widget child;
  final VoidCallback? onPress;
  final bool selected;

  /// The key of the tappable (what a test taps).
  final Key? tapKey;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return FTappable(
      key: tapKey,
      onPress: onPress,
      builder: (context, states, _) => Surface(
        selected: selected,
        hovered: states.contains(FTappableVariant.hovered),
        square: true,
        constraints: BoxConstraints(
          minHeight: narrowLayout(context)
              ? t.sizes.touchTarget
              : t.sizes.listRow,
        ),
        padding: EdgeInsets.symmetric(
          horizontal: t.space.inlineGapTight,
          vertical: t.space.rowGap,
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          child: child,
        ),
      ),
    );
  }
}
