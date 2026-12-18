import 'package:flutter/widgets.dart';

import '../state/entity_look.dart';
import 'overflow_tip.dart';
import 'theme.dart';
import 'workspace_avatar.dart' show AvatarTitle;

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
    this.look,
    this.avatarKey,
    this.switcher,
    this.actions = const [],
    this.alignToPage = false,
    this.switcherFirst = false,
  });

  /// The page's title.
  final String? title;

  /// The avatar shown before the title (a project's look), with [avatarKey].
  final EntityLook? look;
  final Key? avatarKey;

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
          Widget titleRow() {
            if (title == null) return const SizedBox.shrink();
            final text = OverflowTip(
              title!,
              textKey: textKey,
              style: t.type.titleStyle.copyWith(color: t.paneTitleColor),
            );
            return look == null
                ? text
                : AvatarTitle(
                    title!,
                    look: look!,
                    avatarKey: avatarKey,
                    title: text,
                    compact: true,
                  );
          }

          final label = Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: titleRow(),
            ),
          );
          if (switcherFirst) {
            // The switcher sits at the centre of the row, the title (if any)
            // to its left and the actions at the right.
            if (!showSwitcher) return Row(children: [label, ...actions]);
            if (compact) {
              // The icon-only pill range: the actions take what they need
              // and the pill stays centred only while both fit, so a wide
              // action set is never clipped by a fixed half of the row.
              return CustomMultiChildLayout(
                delegate: _CentredSwitcherLayout(
                  gap: gap.width!,
                  rtl: Directionality.of(context) == TextDirection.rtl,
                ),
                children: [
                  LayoutId(id: _Slot.label, child: titleRow()),
                  LayoutId(id: _Slot.pill, child: switcher!(compact)),
                  LayoutId(
                    id: _Slot.actions,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: actions,
                    ),
                  ),
                ],
              );
            }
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

enum _Slot { label, pill, actions }

/// Lays out a centred pill with the title at its left and the actions at the
/// right edge: the actions get their natural width, and the pill is centred
/// unless they need the room (then it moves left, never under them).
class _CentredSwitcherLayout extends MultiChildLayoutDelegate {
  _CentredSwitcherLayout({required this.gap, required this.rtl});
  final double gap;
  final bool rtl;

  @override
  void performLayout(Size size) {
    final h = size.height;
    final loose = BoxConstraints(maxWidth: size.width, maxHeight: h);
    final actions = layoutChild(_Slot.actions, loose);
    final pill = layoutChild(_Slot.pill, loose);
    final room = size.width - actions.width - gap - pill.width;
    final pillX = ((size.width - pill.width) / 2).clamp(
      0.0,
      room < 0 ? 0.0 : room,
    );
    // Positions are worked out start-aligned and mirrored for RTL.
    double x(double left, double w) => rtl ? size.width - left - w : left;
    positionChild(
      _Slot.actions,
      Offset(
        x(size.width - actions.width, actions.width),
        (h - actions.height) / 2,
      ),
    );
    positionChild(
      _Slot.pill,
      Offset(x(pillX, pill.width), (h - pill.height) / 2),
    );
    final labelW = (pillX - gap).clamp(0.0, size.width);
    final label = layoutChild(
      _Slot.label,
      BoxConstraints.loose(Size(labelW, h)),
    );
    positionChild(
      _Slot.label,
      Offset(x(0, label.width), (h - label.height) / 2),
    );
  }

  @override
  bool shouldRelayout(_CentredSwitcherLayout old) =>
      old.gap != gap || old.rtl != rtl;
}

/// The phone's placement of a page's view switcher (Home, a workspace page, a
/// project page): in the page, under its title, full width. On wide layouts
/// the switcher is centred in [PageHeaderRow] instead.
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
