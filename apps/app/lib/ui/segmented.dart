import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'option_keys.dart';
import 'surface.dart';
import 'count_badge.dart';
import '../theme/tokens.dart' show Tokens;
import 'theme.dart';

/// One choice of a [Segmented] control: [value], its [label] and widget key.
/// [icon] is optional: with it the segment shows the icon and label on a wide
/// layout; on a narrow one only the chosen segment shows its label, the others
/// show the icon alone (their label stays in the tooltip and the semantics).
class Segment<T> {
  const Segment(this.value, this.label, this.key, {this.icon, this.count});
  final T value;
  final String label;
  final String key;
  final IconData? icon;

  /// A count shown beside the label (or beside the icon when the segment is
  /// icon-only); the label alone stays the tooltip and the semantics.
  final int? count;

  /// The label with its count, as a text segment shows it.
  String get text => count == null ? label : '$label $count';
}

/// A small segmented selector (outlined box, the chosen segment filled).
/// With [fullWidth] it spans its parent with equal-width segments: the rule
/// on phones for selectors of this kind.
class Segmented<T> extends StatelessWidget {
  const Segmented({
    super.key,
    required this.segments,
    required this.value,
    required this.onChanged,
    this.fullWidth = false,
    this.iconsOnly = false,
    this.compact = false,
  });
  final List<Segment<T>> segments;
  final T value;
  final ValueChanged<T> onChanged;
  final bool fullWidth;

  /// Icons alone with the label in the tooltip, whatever the layout: a pill
  /// in a tight header row says the same in less width.
  final bool iconsOnly;

  /// Segments take the width of their own label with tighter side padding,
  /// not one shared width: for a row of many labels in a narrow column.
  final bool compact;

  /// Width of the control with every segment showing icon and label: the
  /// widest segment sets the width of all, never under segmentMin.
  double _naturalWidth(BuildContext context, Tokens t) {
    final base = t.type.captionStyle.copyWith(fontWeight: t.type.semibold);
    final dir = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    var widest = t.sizes.segmentMin;
    for (final s in segments) {
      final painter = TextPainter(
        text: TextSpan(text: s.text, style: base),
        maxLines: 1,
        textDirection: dir,
        textScaler: scaler,
      )..layout();
      final w = t.segmentWidth(painter.width, withIcon: s.icon != null);
      painter.dispose();
      if (w > widest) widest = w;
    }
    return widest * segments.length + t.segmentBoxBorder;
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final fit = FitSegments.of(context) && !fullWidth && !compact;
    if (!iconsOnly && fit && segments.every((s) => s.icon != null)) {
      // Labels while they fit the width given, icons alone when they do not.
      return LayoutBuilder(
        builder: (context, c) => _box(
          context,
          t,
          c.maxWidth.isFinite && _naturalWidth(context, t) > c.maxWidth,
          shrink: true,
        ),
      );
    }
    return _box(context, t, iconsOnly, shrink: fit);
  }

  Widget _box(
    BuildContext context,
    Tokens t,
    bool iconsOnly, {
    bool shrink = false,
  }) {
    Widget seg(Segment<T> s) {
      final on = value == s.value;
      final icon = s.icon;
      final narrow = narrowLayout(context) || iconsOnly;
      // On a phone the chosen segment also shows its label (the others stay
      // icon-only to fit); [iconsOnly] never does.
      final iconOnly = narrow && !(on && !iconsOnly);
      // The label is sized by an invisible semibold copy (after the label, so a finder
      // meets the shown text first), so an item keeps
      // its width whether or not it is the selected one and the items beside
      // it never shift.
      Widget text() {
        final base = t.type.captionStyle;
        Widget label(TextStyle style) => Text(
          s.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
        return Stack(
          alignment: Alignment.center,
          children: [
            label(
              base.copyWith(
                color: on ? t.fg : t.muted,
                fontWeight: on ? t.type.semibold : t.type.regular,
              ),
            ),
            Visibility(
              visible: false,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              // A RichText, not a Text: it only sizes the item, and a text
              // finder must meet the shown label alone.
              child: ExcludeSemantics(
                child: Builder(
                  builder: (context) => RichText(
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    text: TextSpan(
                      text: s.text,
                      style: DefaultTextStyle.of(context).style
                          .merge(base.copyWith(fontWeight: t.type.semibold)),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      }

      Widget content() {
        if (icon == null) return text();
        final mark = Icon(icon, size: t.icons.sm, color: on ? t.fg : t.muted);
        if (iconOnly) {
          return FTooltip(
            tipBuilder: (_, _) => Text(s.label),
            child: s.count == null
                ? mark
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      mark,
                      SizedBox(width: t.space.inlineGapTight),
                      CountBadge(s.count!, color: on ? t.fg : t.muted),
                    ],
                  ),
          );
        }
        return Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            mark,
            SizedBox(width: t.space.xs),
            Flexible(child: text()),
          ],
        );
      }

      final tap = FTappable(
        key: Key(s.key),
        behavior: HitTestBehavior.opaque,
        semanticsLabel: s.label,
        onPress: () => onChanged(s.value),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: narrowLayout(context)
                ? t.sizes.touchTarget
                : compact
                ? t.property.rowHeight
                : t.sizes.segmentHeight,
            minWidth: compact ? 0 : t.sizes.segmentMin,
          ),
          child: Surface(
            selected: on,
            radius: t.radii.card,
            child: Padding(
              // Every segment, icon or label only, gets the same room at its
              // sides; segmentMin keeps short labels their current width.
              padding: EdgeInsets.symmetric(
                horizontal: compact ? t.space.chipPaddingH : t.space.lg,
                vertical: compact ? t.space.chipPaddingV : 0,
              ),
              child: Center(
                heightFactor: 1,
                // Loose width so a constrained segment keeps its natural
                // width instead of filling the cap.
                widthFactor: 1,
                // Icon-only content has no text line: give it the label's
                // line height so it can never render shorter.
                child: icon != null && iconOnly
                    ? SizedBox(
                        height:
                            t.type.captionStyle.fontSize! *
                            (t.type.captionStyle.height ?? 1.2),
                        child: Center(widthFactor: 1, child: content()),
                      )
                    : content(),
              ),
            ),
          ),
        ),
      );
      // Equal-width segments in every switcher (the widest label sets the
      // width, never less than segmentMin).
      // On a phone's full-width row the others shrink to their icons and the
      // chosen one takes the rest, so its label never truncates.
      final shrink = fullWidth && narrow && icon != null && !on;
      return compact || shrink ? tap : Expanded(child: tap);
    }

    final box = FocusKeys(
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: t.cardBorder),
          borderRadius: BorderRadius.circular(t.radii.card),
        ),
        child: fullWidth
            ? Row(children: [for (final s in segments) seg(s)])
            : compact
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [for (final s in segments) seg(s)],
              )
            : IntrinsicWidth(
                child: Row(children: [for (final s in segments) seg(s)]),
              ),
      ),
    );
    // Full width spans its parent; otherwise it sits at the start, never
    // centred by whatever Column or Row it happens to be in.
    // Under [FitSegments] it is the box alone, as wide as its segments, so
    // the header can place it (centred) by its real size.
    return fullWidth || shrink
        ? box
        : Align(
            alignment: AlignmentDirectional.centerStart,
            heightFactor: 1,
            child: box,
          );
  }
}

/// Marks a subtree whose [Segmented] controls fall back to icons only when
/// their labels do not fit the width they are given (measured, not guessed
/// from a breakpoint): the page header's switcher.
class FitSegments extends InheritedWidget {
  const FitSegments({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<FitSegments>() != null;

  @override
  bool updateShouldNotify(FitSegments old) => false;
}
