import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'surface.dart';
import 'theme.dart';

/// The one shell of a list row (note, task, event, inbox, agenda): a tappable
/// square [Surface] at the list's row height ([SizeTokens.listRow], the touch
/// target on the narrow layout) and the row padding, with the selected and
/// hover tones. The row's own content is [child]. A row with a kind glyph
/// (work items, notes, inbox) puts it in a [ListLead] so those titles share one
/// x; the other rows lay out their own lead. [onPress] null leaves the row
/// inert. [compact] rows (cards, detail panes) are [SizeTokens.listRowCompact]
/// tall on a wide layout.
class AppRow extends StatelessWidget {
  const AppRow({
    super.key,
    required this.child,
    this.onPress,
    this.selected = false,
    this.tapKey,
    this.compact = false,
    this.horizontal,
  });
  final Widget child;
  final VoidCallback? onPress;
  final bool selected;

  /// The key of the tappable (what a test taps).
  final Key? tapKey;

  /// A denser row on a wide layout (the touch height stays on a narrow one).
  final bool compact;

  /// Side padding; [SpaceTokens.inlineGapTight] when null.
  final double? horizontal;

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
              : (compact ? t.sizes.listRowCompact : t.sizes.listRow),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: horizontal ?? t.space.inlineGapTight,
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
