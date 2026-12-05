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
    this.roomy = false,
  });

  final String title;
  final List<Widget> children;
  final Widget? action;

  /// The dashboard padding ([SpaceTokens.cardPaddingRoomy]) instead of the
  /// compact one.
  final bool roomy;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return CardBox(
      padding: EdgeInsets.all(roomy ? t.space.cardPaddingRoomy : t.space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: roomy ? t.space.cardHeadGap : t.space.xs,
        children: [
          SectionLabel(title, action: action),
          ...children,
        ],
      ),
    );
  }
}
