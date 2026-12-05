import 'package:flutter/widgets.dart';

import 'card_box.dart';
import 'section_label.dart';
import 'theme.dart';

/// A card with a [SectionLabel] heading (and optional [action] beside it)
/// above its [children]: the Home and project Overview blocks.
class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.title,
    required this.children,
    this.action,
  });

  final String title;
  final List<Widget> children;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return CardBox(
      padding: EdgeInsets.fromLTRB(
        t.space.cardInset,
        t.space.cardInsetTop,
        t.space.cardInset,
        t.space.cardInset,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // One least header height, so titles of cards side by side share a
          // baseline whatever action sits at the end; large text may grow it.
          ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: narrowLayout(context)
                  ? t.sizes.touchTarget
                  : t.sizes.cardHeader,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: SectionLabel(title)),
                ?action,
              ],
            ),
          ),
          SizedBox(height: t.space.cardHeadGap),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: t.space.xs,
            children: children,
          ),
        ],
      ),
    );
  }
}
