import 'package:flutter/widgets.dart';

import 'content_grid.dart';
import 'section_label.dart';
import 'theme.dart';

/// Page padding from the role tokens: [SpaceTokens.pagePaddingH] on the
/// sides, [SpaceTokens.pagePaddingTop] above and [SpaceTokens.pagePaddingBottom]
/// below. [fab] adds the floating + button's room under it (0 on wide).
/// For scrollables that are not a [PageScroll] (a ListView page).
EdgeInsets pagePadding(BuildContext context, {bool fab = false}) {
  final s = tokensOf(context).space;
  return EdgeInsets.fromLTRB(
    s.pagePaddingH,
    s.pagePaddingTop,
    s.pagePaddingH,
    s.pagePaddingBottom + (fab ? fabInset(context) : 0),
  );
}

/// The one page scroll view: a [SingleChildScrollView] padded by the page
/// roles ([pagePadding]), with room for the fab when [fab] is set and the
/// width cap ([ContentCap]) when [cap] is set.
class PageScroll extends StatelessWidget {
  const PageScroll({
    super.key,
    required this.child,
    this.fab = false,
    this.cap = false,
    this.controller,
  });

  final Widget child;
  final bool fab;
  final bool cap;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    controller: controller,
    padding: pagePadding(context, fab: fab),
    child: cap ? ContentCap(child: child) : child,
  );
}

/// A column of stacked cards, [SpaceTokens.cardGap] apart and full width.
/// [spacing] overrides the gap for a dense stack that has its own role.
class CardStack extends StatelessWidget {
  const CardStack({super.key, required this.children, this.spacing});

  final List<Widget> children;
  final double? spacing;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: spacing ?? tokensOf(context).space.cardGap,
    children: children,
  );
}

/// The vertical gap between two sections of a page ([SpaceTokens.sectionGap]),
/// for a hand-laid Column of sections.
class SectionGap extends StatelessWidget {
  const SectionGap({super.key});

  @override
  Widget build(BuildContext context) =>
      SizedBox(height: tokensOf(context).space.sectionGap);
}

/// A [SectionLabel] above its [child], [SpaceTokens.rowGap] apart: one block
/// of a page. Blocks are separated by [SectionGap].
class PageSection extends StatelessWidget {
  const PageSection({
    super.key,
    required this.title,
    required this.child,
    this.action,
  });

  final String title;
  final Widget child;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: tokensOf(context).space.rowGap,
    children: [
      SectionLabel(title, action: action),
      child,
    ],
  );
}
