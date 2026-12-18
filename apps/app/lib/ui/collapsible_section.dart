import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../data/key_value_storage.dart';
import 'count_badge.dart';
import 'list_page_parts.dart' show ChevronToggle, ListLead;
import 'section_label.dart';
import 'motion.dart';
import '../theme/tokens.dart' show Tokens;
import 'theme.dart';

/// A section with a small heading row (chevron, muted label, optional count)
/// that toggles its body. The heading is the list-group layout everywhere:
/// the chevron in the glyph slot of the shared [ListLead] column and
/// [leading] in its check slot, so the label starts at the x of the row
/// titles under it and the chevron lines up with their icons. The gap between
/// heading and body (and above [pinned]) is [SpaceTokens.sectionHeadGap] on a
/// desktop; on a phone the heading's taller touch target uses that room first,
/// so a group heading's gap drops to zero and its rows follow at once.
///
/// The collapsed state is kept in [prefs] under [prefKey] when given. The toggle is keyed `'$id-toggle'`.
///
/// With [fill] the expanded body takes the height the section is given: put
/// the section in a `Flexible`, so a collapsed one shrinks to its heading.
class CollapsibleSection extends StatefulWidget {
  const CollapsibleSection({
    super.key,
    required this.id,
    required this.title,
    this.child,
    this.pinned,
    this.count,
    this.prefs,
    this.prefKey,
    this.fill = false,
    this.headerPadding = EdgeInsets.zero,
    this.reserveLeadCheck = false,
    this.upper = true,
    this.initiallyCollapsed = false,
    this.leading,
    this.onChanged,
    this.collapsed,
    this.trailing,
    this.highlight = false,
    this.groupHeading = false,
  });
  final String id;
  final String title;
  final int? count;
  final KeyValueStorage? prefs;
  final String? prefKey;
  final bool fill;
  final EdgeInsetsGeometry headerPadding;

  /// Reserves the check slot of the [ListLead] column when [leading] is null
  /// and the rows under it show one (a list mixing tasks and notes).
  final bool reserveLeadCheck;

  /// Upper-case the label.
  final bool upper;

  /// Starts collapsed when [prefKey] holds no saved state.
  final bool initiallyCollapsed;

  /// Shown between the chevron and the label.
  final Widget? leading;

  /// Called with the new collapsed state after a toggle.
  final ValueChanged<bool>? onChanged;

  /// When set, the caller owns the collapsed state (and its persistence):
  /// the section shows it and only reports a toggle through [onChanged].
  final bool? collapsed;

  /// Shown at the right end of the header row (links, add buttons).
  final Widget? trailing;

  /// Draws the heading in the accent tone: the section a press just picked.
  final bool highlight;
  final Widget? child;

  /// A heading between groups of list rows: on a phone the label sits at the
  /// bottom of its touch target, so the spare room goes above it and the
  /// heading reads as belonging to the rows under it (the gap below is about
  /// half the gap above).
  final bool groupHeading;

  /// Shown under the heading whatever the collapsed state, with a [sectionHeadGap]
  /// above it (a composer); only [child] collapses, under the heading.
  final Widget? pinned;

  @override
  State<CollapsibleSection> createState() => _CollapsibleSectionState();
}

class _CollapsibleSectionState extends State<CollapsibleSection> {
  late bool _collapsed = _initial();

  /// The saved state when there is one, else [CollapsibleSection.initiallyCollapsed].
  bool _initial() {
    final saved = widget.prefKey == null
        ? null
        : widget.prefs?.read(widget.prefKey!);
    return saved == null || saved.isEmpty
        ? widget.initiallyCollapsed
        : saved == 'true';
  }

  /// One line of the heading label.
  double _labelLine(BuildContext context, Tokens t) {
    final painter = TextPainter(
      text: TextSpan(text: 'M', style: t.type.sectionLabelStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final h = painter.height;
    painter.dispose();
    return h;
  }

  bool get _hasContent => widget.child != null || widget.pinned != null;

  bool get _isCollapsed => widget.collapsed ?? _collapsed;

  void _toggle() {
    if (widget.collapsed != null) {
      widget.onChanged?.call(!widget.collapsed!);
      return;
    }
    setState(() => _collapsed = !_collapsed);
    widget.onChanged?.call(_collapsed);
    final k = widget.prefKey;
    if (k == null) return;
    if (_collapsed) {
      widget.prefs?.write(k, 'true');
    } else {
      widget.prefs?.remove(k);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final fill = widget.fill && !_isCollapsed;
    // Desktop keeps the full [SpaceTokens.sectionHeadGap] below its heading.
    // A phone's heading is a touch target taller than its label; that spare
    // room already separates it from the body, so the body's gap is what is
    // left of the token after it (zero for a group heading, whose label sits
    // at the bottom). Either way the label-to-content distance reads alike.
    final slack = narrowLayout(context)
        ? (t.sizes.touchTarget - _labelLine(context, t)) /
              (widget.groupHeading ? 1 : 2)
        : 0.0;
    final headGap = (t.space.sectionHeadGap - slack).clamp(
      0.0,
      double.infinity,
    );
    return Column(
      mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: widget.headerPadding,
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _Toggle(
                    enabled: widget.child != null,
                    toggleKey: Key('${widget.id}-toggle'),
                    label:
                        '${_isCollapsed ? 'Expand' : 'Collapse'} ${widget.title}',
                    onPress: _toggle,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: narrowLayout(context)
                            ? t.sizes.touchTarget
                            : 0,
                      ),
                      child: Align(
                        alignment: widget.groupHeading
                            ? Alignment.bottomLeft
                            : Alignment.centerLeft,
                        child: SectionHeadRow(
                          lead: ListLead(
                            // A section with nothing shown keeps the chevron slot
                            // (dimmed): a visual cue that there is nothing to
                            // open. A pinned composer is shown content: the
                            // chevron reads open beside it.
                            glyph: ChevronToggle(
                              open: !_isCollapsed && _hasContent,
                              dim: !_hasContent,
                            ),
                            slot: widget.leading,
                            touchSlot: false,
                            reserveCheck: widget.reserveLeadCheck,
                          ),
                          title: widget.title,
                          upper: widget.upper,
                          highlight: widget.highlight,
                          count: widget.count,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.trailing != null) widget.trailing!,
            ],
          ),
        ),
        if (widget.pinned != null)
          Padding(
            padding: EdgeInsets.only(top: headGap),
            child: widget.pinned,
          ),
        if (widget.child == null)
          const SizedBox.shrink()
        else if (fill && !_isCollapsed)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: headGap),
              child: widget.child,
            ),
          )
        else if (!fill)
          FadeSize(
            visible: !_isCollapsed,
            appear: false,
            child: Padding(
              padding: EdgeInsets.only(top: headGap),
              child: widget.child,
            ),
          ),
      ],
    );
  }
}

/// The heading's tap target; a plain pass-through when there is no body to
/// collapse.
class _Toggle extends StatelessWidget {
  const _Toggle({
    required this.enabled,
    required this.toggleKey,
    required this.label,
    required this.onPress,
    required this.child,
  });
  final bool enabled;
  final Key toggleKey;
  final String label;
  final VoidCallback onPress;
  final Widget child;

  @override
  Widget build(BuildContext context) => enabled
      ? FTappable(
          key: toggleKey,
          semanticsLabel: label,
          onPress: onPress,
          child: child,
        )
      : KeyedSubtree(key: toggleKey, child: child);
}

/// The one section header row: an optional [lead] column (a [ListLead] with
/// the chevron, or a bare status dot), the [SectionLabel] title and a
/// [CountBadge]. Collapsible sections and board columns both draw it, so the
/// title and count sit the same way in every header.
class SectionHeadRow extends StatelessWidget {
  const SectionHeadRow({
    super.key,
    required this.title,
    this.lead,
    this.count,
    this.upper = true,
    this.highlight = false,
  });
  final String title;
  final Widget? lead;
  final int? count;
  final bool upper;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ?lead,
        Flexible(
          child: SectionLabel(title, upper: upper, highlight: highlight),
        ),
        if (count != null) ...[SizedBox(width: t.space.sm), CountBadge(count!)],
      ],
    );
  }
}
