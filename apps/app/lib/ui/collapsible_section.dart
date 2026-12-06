import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../data/key_value_storage.dart';
import 'count_badge.dart';
import 'list_page_parts.dart' show ListLead;
import 'section_label.dart';
import 'motion.dart';
import 'theme.dart';

/// A section with a small heading row (chevron, muted label, optional count)
/// that toggles its body. The collapsed state is kept in [prefs] under
/// [prefKey] when given. The toggle is keyed `'$id-toggle'`.
///
/// With [fill] the expanded body takes the height the section is given: put
/// the section in a `Flexible`, so a collapsed one shrinks to its heading.
class CollapsibleSection extends StatefulWidget {
  const CollapsibleSection({
    super.key,
    required this.id,
    required this.title,
    required this.child,
    this.count,
    this.prefs,
    this.prefKey,
    this.fill = false,
    this.headerPadding = EdgeInsets.zero,
    this.listLead = false,
    this.reserveLeadCheck = false,
    this.upper = true,
    this.initiallyCollapsed = false,
    this.leading,
    this.onChanged,
    this.collapsed,
    this.trailing,
    this.highlight = false,
  });
  final String id;
  final String title;
  final int? count;
  final KeyValueStorage? prefs;
  final String? prefKey;
  final bool fill;
  final EdgeInsetsGeometry headerPadding;

  /// Draws the heading as a list group header: the chevron in the glyph slot
  /// and [leading] in the check slot of the shared [ListLead] column, so the
  /// label starts at the x of the row titles under it and the chevron lines
  /// up with their kind icons. False keeps the inline chevron-and-label
  /// layout of a plain section.
  final bool listLead;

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
  final Widget child;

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
                  child: FTappable(
                    key: Key('${widget.id}-toggle'),
                    semanticsLabel:
                        '${_isCollapsed ? 'Expand' : 'Collapse'} ${widget.title}',
                    onPress: _toggle,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: narrowLayout(context)
                            ? t.sizes.touchTarget
                            : 0,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.listLead)
                            ListLead(
                              glyph: Icon(
                                _isCollapsed
                                    ? FLucideIcons.chevronRight
                                    : FLucideIcons.chevronDown,
                                size: t.icons.lg,
                                color: t.muted,
                              ),
                              slot: widget.leading,
                              reserveCheck: widget.reserveLeadCheck,
                            )
                          else ...[
                            Icon(
                              _isCollapsed
                                  ? FLucideIcons.chevronRight
                                  : FLucideIcons.chevronDown,
                              size: t.icons.lg,
                              color: t.muted,
                            ),
                            SizedBox(width: t.space.sm),
                            if (widget.leading != null) ...[
                              widget.leading!,
                              SizedBox(width: t.space.sm),
                            ],
                          ],
                          Flexible(
                            child: SectionLabel(
                              widget.title,
                              upper: widget.upper,
                              highlight: widget.highlight,
                            ),
                          ),
                          if (widget.count != null) ...[
                            SizedBox(width: t.space.sm),
                            CountBadge(widget.count!),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.trailing != null) widget.trailing!,
            ],
          ),
        ),
        if (fill && !_isCollapsed)
          Expanded(child: widget.child)
        else if (!fill)
          FadeSize(visible: !_isCollapsed, appear: false, child: widget.child),
      ],
    );
  }
}
