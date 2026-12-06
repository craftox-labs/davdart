import 'package:flutter/widgets.dart';

import 'card_box.dart';
import 'section_label.dart';
import 'theme.dart';

/// The padding of a dashboard card: [SectionCard] and the stat tiles share it,
/// so their headers line up side by side.
EdgeInsets cardPadding(BuildContext context) {
  final t = tokensOf(context);
  return EdgeInsets.fromLTRB(
    t.space.cardInset,
    t.space.cardInsetTop,
    t.space.cardInset,
    t.space.cardInset,
  );
}

/// A card header: the [SectionLabel] title (and optional [action] at the
/// end) in one least height, so titles of cards side by side share a baseline
/// whatever action sits at the end; large text may grow it. [tall] false drops
/// the least height (a header with no action, as on a stat tile).
class CardHeader extends StatelessWidget {
  const CardHeader(this.title, {super.key, this.action, this.tall = true});
  final String title;
  final Widget? action;
  final bool tall;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: !tall
            ? 0
            : narrowLayout(context)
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
    );
  }
}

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
      padding: cardPadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CardHeader(title, action: action),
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
