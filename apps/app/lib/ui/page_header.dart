import 'package:flutter/widgets.dart';

import 'overflow_tip.dart';
import 'theme.dart';

/// The desktop page header row under the tab strip: the page's title on the
/// left, then the page's own [switcher] pill right-aligned beside the page's
/// actions, so every page gives the pill the same place and the content below
/// starts straight away. The title gives up width first when the row is
/// tight (it truncates; the pill and the actions do not shrink). With
/// [switcherFirst] (a project's tabs, which have no title) the pill is
/// centred in the row and the actions sit at the right, each side getting
/// half of what the pill leaves.
class PageHeaderRow extends StatelessWidget {
  const PageHeaderRow({
    super.key,
    this.title,
    this.textKey,
    this.switcher,
    this.actions = const [],
    this.alignToPage = false,
    this.switcherFirst = false,
  });

  /// The page's title; none when the page's tab already names it.
  final String? title;

  /// The switcher is centred in the row (a project's tabs); the title, if
  /// any, sits at its left.
  final bool switcherFirst;

  /// Key for the title text (tests).
  final Key? textKey;

  /// A page-level switcher (a project's tabs), right-aligned
  /// beside the actions when a page has one. It is built with [compact] set
  /// when the row is too narrow for a full pill (the labels go into the
  /// tooltips), so the title never has to give up its place to fit it. In a
  /// very narrow content column the icon-only pill is dropped: the same
  /// views stay reachable from the rail, and the actions keep their room.
  final Widget Function(bool compact)? switcher;

  /// Page actions, right-aligned: reload, menus, view toggles.
  final List<Widget> actions;

  /// Pads the row by the page's own side inset, so the title lines up with
  /// the content under it (workspace pages).
  final bool alignToPage;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Container(
      key: const Key('page-header'),
      height: t.sizes.paneHeader,
      padding: EdgeInsets.symmetric(
        horizontal: alignToPage ? t.space.pagePaddingH : t.space.md,
      ),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: t.divider, width: t.borders.hairline),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          // A full pill needs roughly this much beside the actions; below it
          // the pill goes icon-only. Four icon segments plus the page actions
          // still need room: with less than this, drop the pill entirely.
          final compact = c.maxWidth < t.sizes.headerPill;
          final showSwitcher =
              switcher != null && c.maxWidth >= t.sizes.headerPillMin;
          final gap = SizedBox(width: t.space.md);
          final label = Expanded(
            child: title == null
                ? const SizedBox.shrink()
                : OverflowTip(
                    title!,
                    textKey: textKey,
                    style: t.type.titleStyle.copyWith(color: t.paneTitleColor),
                  ),
          );
          if (switcherFirst) {
            // The switcher sits at the centre of the row, the title (if any)
            // to its left and the actions at the right.
            if (!showSwitcher) return Row(children: [label, ...actions]);
            return Row(
              children: [
                label,
                gap,
                switcher!(compact),
                gap,
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: actions,
                  ),
                ),
              ],
            );
          }
          return Row(
            children: [
              label,
              if (showSwitcher) ...[gap, switcher!(compact), gap],
              ...actions,
            ],
          );
        },
      ),
    );
  }
}
