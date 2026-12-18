import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/key_nav.dart';
import 'menu_button.dart';
import 'parts.dart' show IconAction;
import 'theme.dart';

/// The collapsed groups of a workspace list page (Tasks, Notes): those the
/// user set, over a default every other group follows ([_all], flipped by the
/// collapse/expand-all toggle), so a group that appears later joins the "all"
/// state.
class GroupFolds {
  final _collapsed = <String>{};
  final _expanded = <String>{};
  var _all = false;

  bool isCollapsed(String key) =>
      _collapsed.contains(key) || (_all && !_expanded.contains(key));

  void set(String key, bool collapsed) {
    if (collapsed) {
      _collapsed.add(key);
      _expanded.remove(key);
    } else {
      _collapsed.remove(key);
      _expanded.add(key);
    }
  }

  /// Collapses every group ([collapse] true) or expands them all.
  void setAll({required bool collapse}) {
    _collapsed.clear();
    _expanded.clear();
    _all = collapse;
  }
}

/// The fixed leading column of a list page's rows and group headers: the
/// glyph slot (a row's kind icon, a group's chevron, the fold-all button's
/// place over the table head) beside the check slot, after which the title
/// column starts. One width for the header and the rows, so a group label
/// lines up with the titles under it.
class ListLead extends StatelessWidget {
  const ListLead({
    super.key,
    this.glyph,
    this.slot,
    this.reserveCheck = false,
    this.touchSlot = true,
  });

  /// The glyph slot: centred in [SizeTokens.listGlyph], the width of the row
  /// icons, the group chevrons and the fold-all button.
  final Widget? glyph;

  /// The check slot beside it (a task's checkbox).
  final Widget? slot;

  /// The slot holds a control (a checkbox) that gets a touch-sized hit box on
  /// the narrow layout; false for a plain mark (a status dot), which stays in
  /// its slot there as on desktop.
  final bool touchSlot;

  /// Keeps the check slot's room when this row has no checkbox, so a list that
  /// mixes tasks and notes still starts every title at one x.
  final bool reserveCheck;

  /// The lead's width for a row with ([check]) or without a check slot, so a
  /// table head can inset its first label to the titles' x.
  static double widthOf(BuildContext context, {bool check = false}) {
    final t = tokensOf(context);
    return check ? t.listLeadCheck : t.sizes.listLead;
  }

  /// This lead's own width (with or without its check slot).
  double widthIn(BuildContext context) =>
      widthOf(context, check: slot != null || reserveCheck);

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final check = slot != null || reserveCheck;
    // Narrow: the checkbox's touch-sized hit box is laid over the lead's right
    // end (it only covers the glyph column's edge), so the row's geometry and
    // the checkbox's look stay as on desktop.
    final overlay = touchSlot && slot != null && narrowLayout(context);
    final row = Row(
      children: [
        SizedBox(width: t.sizes.listGlyph, child: glyph),
        SizedBox(width: t.space.inlineGap),
        if (check)
          SizedBox(width: t.sizes.listCheckSlot, child: overlay ? null : slot),
      ],
    );
    return SizedBox(
      width: widthOf(context, check: check),
      child: overlay
          ? Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.centerRight,
              children: [row, slot!],
            )
          : row,
    );
  }
}

/// The one chevron of a collapsible row: down when [open], right when
/// closed, [SizeTokens.listGlyph] wide (a touch target on the narrow layout),
/// same icon size and tone everywhere. With [onPress] it is its own tap
/// target (tree and list rows); without, it is the glyph of a section header
/// whose whole row toggles. [dim] fades it for a section with no body.
class ChevronToggle extends StatelessWidget {
  const ChevronToggle({
    super.key,
    required this.open,
    this.onPress,
    this.dim = false,
  });
  final bool open;
  final VoidCallback? onPress;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final icon = Icon(
      open ? FLucideIcons.chevronDown : FLucideIcons.chevronRight,
      size: t.icons.lg,
      color: dim ? t.faint : t.muted,
    );
    if (onPress == null) return icon;
    return SizedBox(
      width: touchWide(context, t.sizes.listGlyph),
      child: FTappable(
        semanticsLabel: open ? 'Collapse' : 'Expand',
        behavior: HitTestBehavior.opaque,
        onPress: onPress,
        child: icon,
      ),
    );
  }
}

/// The collapse/expand-all button of a list page: one open group collapses
/// all, none open expands all.
class FoldAllButton extends StatelessWidget {
  const FoldAllButton({
    super.key,
    required this.anyOpen,
    required this.onPress,
  });
  final bool anyOpen;
  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) => IconAction(
    compact: true,
    tooltip: anyOpen ? 'Collapse all' : 'Expand all',
    icon: anyOpen ? FLucideIcons.chevronsDownUp : FLucideIcons.chevronsUpDown,
    onPress: onPress,
  );
}

/// The fold-all button centred in the glyph column (the button is wider than
/// it), for the table head's leading slot: over the group chevrons and the
/// kind icons.
class FoldAllHeadSlot extends StatelessWidget {
  const FoldAllHeadSlot({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: tokensOf(context).sizes.listGlyph,
    child: OverflowBox(maxWidth: double.infinity, child: child),
  );
}

/// A list page's toolbar: the search with the menu [buttons] beside it when
/// [wide], stacked (search, then the buttons) when not. [action] sits at the
/// right end of the controls' row, the last thing in the toolbar. Stacked, it
/// takes that end of the search's row: in the buttons' wrapping row it would
/// take the width they need, and the widest of them (a Group button sized to
/// its widest label) no longer fits.
class ListToolbar extends StatelessWidget {
  const ListToolbar({
    super.key,
    required this.search,
    required this.buttons,
    required this.wide,
    this.action,
  });
  final Widget search;
  final List<Widget> buttons;
  final bool wide;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final row = Wrap(
      spacing: t.space.cardGap,
      runSpacing: t.space.cardGap,
      children: buttons,
    );
    return wide
        ? Row(
            spacing: t.space.cardGap,
            children: [
              Expanded(child: search),
              row,
              ?action,
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: t.space.cardGap,
            children: [
              // The row shell and the group headers pad their ends by
              // [SpaceTokens.inlineGapTight]: the + takes that inset too, so
              // it ends at the same x as every row's ⋯ and the group's +.
              // The left edge stays the page's (search, chips and the rows'
              // own surface start together).
              Padding(
                padding: EdgeInsets.only(
                  right: action == null ? 0 : t.space.inlineGapTight,
                ),
                child: Row(
                  spacing: t.space.cardGap,
                  children: [
                    Expanded(child: search),
                    ?action,
                  ],
                ),
              ),
              Align(alignment: Alignment.centerLeft, child: row),
            ],
          );
  }
}

/// [s] with [v] toggled.
Set<T> flipped<T>(Set<T> s, T v) => {
  for (final x in s)
    if (x != v) x,
  if (!s.contains(v)) v,
};

/// A list page's Filter menu Tags section: one choice per [tags] (
/// [tagChoices]' order), each checked when [selected] holds it, handing the
/// flipped set to [onChanged]. Null when the scope has no tags, so a page
/// leaves the section out: a section with no choices has nothing to say.
MenuSection? tagsSection({
  required List<String> tags,
  required Set<String> selected,
  required ValueChanged<Set<String>> onChanged,
}) => tags.isEmpty
    ? null
    : MenuSection('Tags', [
        for (final tag in tags)
          MenuChoice(
            'tag-$tag',
            tag,
            checked: selected.contains(tag),
            onPress: () => onChanged(flipped(selected, tag)),
          ),
      ]);

/// A main-area view's toolbar search (the Notes page, the Tasks page, the
/// Board, the Calendar): it owns the field's focus node and hands it to
/// [field], and while it is mounted the `/` binding focuses this field rather
/// than opening the side panel's search (see [KeyNav.requestViewSearch]). One
/// per visible view; a view that has no search (Home's overview) registers
/// none.
class ViewSearch extends StatefulWidget {
  const ViewSearch({super.key, required this.nav, required this.field});
  final KeyNav nav;

  /// Builds the field around the node it must use.
  final Widget Function(FocusNode focus) field;

  @override
  State<ViewSearch> createState() => _ViewSearchState();
}

class _ViewSearchState extends State<ViewSearch> {
  final _focus = FocusNode(debugLabel: 'view-search');

  @override
  void initState() {
    super.initState();
    widget.nav.viewSearchNode = _focus;
  }

  @override
  void didUpdateWidget(ViewSearch old) {
    super.didUpdateWidget(old);
    if (old.nav != widget.nav) {
      if (old.nav.viewSearchNode == _focus) old.nav.viewSearchNode = null;
      widget.nav.viewSearchNode = _focus;
    }
  }

  @override
  void dispose() {
    if (widget.nav.viewSearchNode == _focus) widget.nav.viewSearchNode = null;
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.field(_focus);
}
