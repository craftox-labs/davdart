import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;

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
      padding: EdgeInsets.all(t.space.cardInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // One fixed header height, so titles of cards side by side share a
          // baseline whatever action sits at the end.
          SizedBox(
            height: t.sizes.cardHeader,
            child: Row(
              children: [
                Expanded(child: SectionLabel(title)),
                ?action == null
                    ? null
                    : OverflowBox(
                        maxHeight: double.infinity,
                        fit: OverflowBoxFit.deferToChild,
                        child: action,
                      ),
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
