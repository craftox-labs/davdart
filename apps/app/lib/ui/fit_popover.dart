import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'theme.dart';

/// An [FPopover] that always fits the window: when it opens it measures the
/// room above and below its child (less [PropertyTokens.menuMargin] from the
/// window edge and the gap to the child) and opens on the roomier side, never
/// covering the child, with its height capped to that room (its content
/// scrolls inside it). [minWidth] and [maxWidth] bound its width; [align] is
/// the horizontal edge it hangs from (-1 left, 0 centre, 1 right).
class FitPopover extends StatefulWidget {
  const FitPopover({
    super.key,
    required this.control,
    required this.popoverBuilder,
    required this.builder,
    required this.child,
    this.groupId,
    this.minWidth = 0,
    this.maxWidth = double.infinity,
    this.align = 0,
    this.autofocus,
  });
  final FPopoverControl control;
  final Widget Function(BuildContext context, FPopoverController controller)
  popoverBuilder;
  final ValueWidgetBuilder<FPopoverController> builder;
  final Widget child;
  final Object? groupId;
  final double minWidth, maxWidth, align;
  final bool? autofocus;

  @override
  State<FitPopover> createState() => _FitPopoverState();
}

class _FitPopoverState extends State<FitPopover> {
  final _anchor = GlobalKey();
  FPopoverController? _watched;
  var _room = double.infinity;
  var _above = false;
  var _dx = 0.0;

  @override
  void initState() {
    super.initState();
    _watch();
  }

  @override
  void didUpdateWidget(FitPopover old) {
    super.didUpdateWidget(old);
    _watch();
  }

  void _watch() {
    final c = switch (widget.control) {
      FPopoverManagedControl(:final controller) => controller,
      _ => null,
    };
    if (identical(c, _watched)) return;
    _watched?.removeListener(_measure);
    _watched = c?..addListener(_measure);
  }

  @override
  void dispose() {
    _watched?.removeListener(_measure);
    super.dispose();
  }

  /// The popover's width when it is known (a capped width), within [limit].
  double? _width(double limit) {
    final w = widget.maxWidth;
    return w.isFinite ? (w < limit ? w : limit) : null;
  }

  /// On opening: the room on each side of the child, less the margin.
  void _measure() {
    if (!(_watched?.status.isForwardOrCompleted ?? false)) return;
    // The controller can notify while the tree is building.
    WidgetsBinding.instance.addPostFrameCallback((_) => _fit());
  }

  void _fit() {
    final box = _anchor.currentContext?.findRenderObject();
    if (!mounted || box is! RenderBox || !box.attached) return;
    final t = tokensOf(context);
    final m = t.property.menuMargin;
    // The popover stands its spacing off the button, inside the room.
    final gap = t.space.inlineGapTight;
    final view = MediaQuery.sizeOf(context);
    final pad = MediaQuery.viewPaddingOf(context);
    final top = box.localToGlobal(Offset.zero).dy;
    final below = view.height - pad.bottom - (top + box.size.height) - m - gap;
    final above = top - pad.top - m - gap;
    final up = above > below;
    final room = up ? above : below;
    // Sideways: the popover keeps [menuMargin] from both window edges. Where
    // its natural place overflows, the portal has already pushed it flush to
    // the edge, so the margin is all that is left to add.
    var dx = 0.0;
    final w = _width(view.width - 2 * m);
    if (w != null) {
      final a = (widget.align + 1) / 2;
      final anchor = box.localToGlobal(Offset.zero).dx;
      final natural = anchor + a * box.size.width - a * w;
      final placed = natural < 0
          ? 0.0
          : natural + w > view.width
          ? view.width - w
          : natural;
      dx = (placed.clamp(m, view.width - m - w) - placed).toDouble();
    }
    if (up == _above && room == _room && dx == _dx) return;
    setState(() {
      _above = up;
      _room = room;
      _dx = dx;
    });
  }

  @override
  Widget build(BuildContext context) => FPopover(
    control: widget.control,
    groupId: widget.groupId,
    autofocus: widget.autofocus,
    spacing: FPortalSpacing(tokensOf(context).space.inlineGapTight),
    popoverAnchor: Alignment(widget.align, _above ? 1 : -1),
    childAnchor: Alignment(widget.align, _above ? -1 : 1),
    constraints: FPortalConstraints(
      minWidth: widget.minWidth,
      maxWidth: widget.maxWidth,
      maxHeight: _room,
    ),
    offset: Offset(_dx, 0),
    popoverBuilder: widget.popoverBuilder,
    builder: widget.builder,
    child: KeyedSubtree(key: _anchor, child: widget.child),
  );
}
