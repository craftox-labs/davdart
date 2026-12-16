import 'package:flutter/widgets.dart';

import 'overflow_tip.dart';
import 'theme.dart';

/// The desktop page header row under the tab strip: the page's title on the
/// left, the page's actions right-aligned. The title gives up width first
/// when the row is tight (it truncates; the actions do not shrink). The
/// page's view switcher is not in this row: see [PageSwitcherRow].
class PageHeaderRow extends StatelessWidget {
  const PageHeaderRow({
    super.key,
    this.title,
    this.textKey,
    this.actions = const [],
    this.alignToPage = false,
  });

  /// The page's title; none when the page's tab already names it.
  final String? title;

  /// Key for the title text (tests).
  final Key? textKey;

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
      child: Row(
        children: [
          Expanded(
            child: title == null
                ? const SizedBox.shrink()
                : OverflowTip(
                    title!,
                    textKey: textKey,
                    style: t.type.titleStyle.copyWith(color: t.paneTitleColor),
                  ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

/// The one placement of a page's view switcher (Home, a workspace page, a
/// project page): in the page, under its title and left-aligned with the
/// content. Full width on the phone, the pill's own width elsewhere. Callers
/// pass the switcher built with `fullWidth` set from [narrowLayout].
class PageSwitcherRow extends StatelessWidget {
  const PageSwitcherRow({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        t.space.pagePaddingH,
        t.space.pagePaddingTop,
        t.space.pagePaddingH,
        t.space.rowGap,
      ),
      child: Align(alignment: AlignmentDirectional.centerStart, child: child),
    );
  }
}
