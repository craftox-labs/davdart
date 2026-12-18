import 'package:flutter/widgets.dart';

import 'card_box.dart';
import 'list_page_parts.dart' show ChevronToggle;
import 'section_label.dart';
import 'theme.dart';

/// The padding of a dashboard card: [SectionCard] and the stat tiles share it,
/// so their headers line up side by side. A [headless] card (no title row to
/// lend its slack) takes [SpaceTokens.cardInset] on top too: the same inset
/// on all four sides.
EdgeInsets cardPadding(BuildContext context, {bool headless = false}) {
  final t = tokensOf(context);
  return EdgeInsets.fromLTRB(
    t.space.cardInset,
    headless ? t.space.cardInset : t.space.cardInsetTop,
    t.space.cardInset,
    t.space.cardInset,
  );
}

/// The padding of a stat tile: the cards' [cardPadding], its top raised by
/// [cardTitleSlack] so the tile's title glyphs sit on the cards' title line
/// beside it (the tile keeps a tight row, so it pads the title instead of
/// laying it out in a least-height [CardHeader]).
EdgeInsets tilePadding(BuildContext context) {
  final p = cardPadding(context);
  return p.copyWith(top: p.top + cardTitleSlack(context));
}

/// The least height of a [CardHeader] row: the touch target on a phone, else
/// [SizeTokens.cardHeader]. Large text grows the row beyond it.
double cardHeaderHeight(BuildContext context) {
  final t = tokensOf(context);
  return narrowLayout(context) ? t.sizes.touchTarget : t.sizes.cardHeader;
}

/// The slack a [CardHeader] keeps above its label: the row centres the label
/// in [cardHeaderHeight], so half of what the least height has left over sits
/// above the label's line box (none once large text outgrows it).
double cardTitleSlack(BuildContext context) {
  final slack = cardHeaderHeight(context) - _labelLineHeight(context);
  return slack > 0 ? slack / 2 : 0;
}

/// The line box of a card title's [SectionLabel] at the current text scale,
/// measured with the text style it actually renders in (the ambient
/// [DefaultTextStyle] merged with [TypeTokens.sectionLabelStyle]).
double _labelLineHeight(BuildContext context) {
  final style = DefaultTextStyle.of(context).style
      .merge(tokensOf(context).type.sectionLabelStyle);
  final painter = TextPainter(
    text: TextSpan(text: 'X', style: style),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final height = painter.height;
  painter.dispose();
  return height;
}

/// A card header: the [SectionLabel] title (and optional [action] at the
/// end) in one least height ([cardHeaderHeight]), so titles of cards side by
/// side share a baseline whatever action sits at the end; large text may grow
/// it. [tall] false drops the least height (a title laid out tightly, where
/// the caller pads by [cardTitleSlack] itself).
class CardHeader extends StatelessWidget {
  const CardHeader(this.title, {super.key, this.action, this.tall = true});
  final String title;
  final Widget? action;
  final bool tall;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: tall ? cardHeaderHeight(context) : 0,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // The action sits flush at the end and may wrap (several links at
          // large text) within two fifths of the header; the title keeps the
          // rest.
          Expanded(flex: 3, child: SectionLabel(title)),
          if (action != null)
            Expanded(
              flex: 2,
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                heightFactor: 1,
                child: action!,
              ),
            ),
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
    this.collapsed,
    this.onToggle,
  });

  final String title;
  final List<Widget> children;
  final Widget? action;

  /// With [onToggle] the card collapses to its header: [collapsed] is the
  /// caller-owned state, a chevron at the header's end (and a tap on the
  /// header) reports a toggle.
  final bool? collapsed;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final toggle = onToggle;
    final shut = toggle != null && (collapsed ?? false);
    final header = CardHeader(
      title,
      action: toggle == null
          ? action
          : Row(
              mainAxisSize: MainAxisSize.min,
              spacing: t.space.inlineGap,
              children: [
                ?action,
                ChevronToggle(open: !shut, onPress: toggle),
              ],
            ),
    );
    return CardBox(
      padding: cardPadding(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          if (!shut) ...[
            SizedBox(height: t.space.cardHeadGap),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: t.space.xs,
              children: children,
            ),
          ],
        ],
      ),
    );
  }
}
