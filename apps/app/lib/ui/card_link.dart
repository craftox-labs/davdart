import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'theme.dart';

/// A text link at the end of a card header ("See all", "History"): the one
/// header action of the dashboard cards.
class CardLink extends StatelessWidget {
  const CardLink({super.key, required this.label, required this.onPress});
  final String label;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return FTappable(
      behavior: HitTestBehavior.opaque,
      onPress: onPress,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: narrowLayout(context) ? t.sizes.touchTarget : 0,
        ),
        child: Center(
          widthFactor: 1,
          child: Text(
            label,
            style: t.type.captionStyle.copyWith(color: t.accent),
          ),
        ),
      ),
    );
  }
}

/// The links of a card header ('Comment', 'History'): side by side, wrapping
/// onto a second line at large text, right-aligned.
class CardLinks extends StatelessWidget {
  const CardLinks({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: t.space.cardGap,
      children: children,
    );
  }
}

/// A small outlined button for an action in a card row or an empty state
/// ("Move to today", "New note"): clearly a control, not a date or a link.
/// A full touch target tall on the narrow layout.
class SmallAction extends StatelessWidget {
  const SmallAction({super.key, required this.label, required this.onPress});
  final String label;
  final VoidCallback? onPress;

  @override
  Widget build(BuildContext context) => touchBox(
    context,
    FButton(
      variant: FButtonVariant.outline,
      size: FButtonSizeVariant.md,
      mainAxisSize: MainAxisSize.min,
      onPress: onPress,
      child: Text(label),
    ),
  );
}
