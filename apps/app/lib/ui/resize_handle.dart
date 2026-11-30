import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/widgets.dart';

import 'theme.dart';

/// A slim grip on the edge of a resizable thing: resize cursor, an accent line
/// on hover or drag, and a double-click reset. Dragging calls [onResize] with
/// the new size, clamped to [min]..[max] (no saving), then [onEnd] on release;
/// a double-click calls [onReset].
///
/// [axis] is [Axis.horizontal] for a pane edge (a vertical line whose drag
/// changes a width) and [Axis.vertical] for a field's bottom edge (a
/// horizontal line whose drag changes a height). [grow] is +1 when dragging
/// right/down grows the target (handle on its right/bottom edge) and -1 when
/// dragging left/up does; the line sits at that same edge.
class ResizeHandle extends StatefulWidget {
  const ResizeHandle({
    super.key,
    required this.axis,
    required this.size,
    required this.min,
    required this.max,
    required this.grow,
    required this.onResize,
    required this.onEnd,
    required this.onReset,
  });

  /// A pane edge: a vertical line, a horizontal drag.
  const ResizeHandle.horizontal({
    Key? key,
    required ValueGetter<double> width,
    required double min,
    required double max,
    required double grow,
    required ValueChanged<double> onResize,
    required VoidCallback onEnd,
    required VoidCallback onReset,
  }) : this(
         key: key,
         axis: Axis.horizontal,
         size: width,
         min: min,
         max: max,
         grow: grow,
         onResize: onResize,
         onEnd: onEnd,
         onReset: onReset,
       );

  /// A field's bottom edge: a horizontal line, a vertical drag.
  const ResizeHandle.vertical({
    Key? key,
    required ValueGetter<double> height,
    required double min,
    required double max,
    required double grow,
    required ValueChanged<double> onResize,
    required VoidCallback onEnd,
    required VoidCallback onReset,
  }) : this(
         key: key,
         axis: Axis.vertical,
         size: height,
         min: min,
         max: max,
         grow: grow,
         onResize: onResize,
         onEnd: onEnd,
         onReset: onReset,
       );

  final Axis axis;

  /// The target's size along [axis], read when a drag starts: a drag adds its
  /// delta to what is on screen now, not to a build-time snapshot (a field's
  /// height follows its text, which changes between builds).
  final ValueGetter<double> size;
  final double min, max, grow;
  final ValueChanged<double> onResize;
  final VoidCallback onEnd, onReset;

  @override
  State<ResizeHandle> createState() => _ResizeHandleState();
}

class _ResizeHandleState extends State<ResizeHandle> {
  bool _hover = false;
  bool _drag = false;
  double _start = 0;
  double _startSize = 0;

  void _begin(double at) {
    _start = at;
    _startSize = widget.size();
    setState(() => _drag = true);
  }

  void _update(double at) => widget.onResize(
    (_startSize + widget.grow * (at - _start)).clamp(widget.min, widget.max),
  );

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final w = widget;
    final across = w.axis == Axis.horizontal;
    final line = SizedBox(
      width: across ? t.sizes.resizeLine : null,
      height: across ? null : t.sizes.resizeLine,
      child: Container(color: _hover || _drag ? t.accent : null),
    );
    return MouseRegion(
      cursor: across
          ? SystemMouseCursors.resizeColumn
          : SystemMouseCursors.resizeRow,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onDoubleTap: w.onReset,
        onHorizontalDragStart: across
            ? (d) => _begin(d.globalPosition.dx)
            : null,
        onHorizontalDragUpdate: across
            ? (d) => _update(d.globalPosition.dx)
            : null,
        onHorizontalDragEnd: across
            ? (_) {
                setState(() => _drag = false);
                w.onEnd();
              }
            : null,
        onHorizontalDragCancel: across
            ? () => setState(() => _drag = false)
            : null,
        onVerticalDragStart: across ? null : (d) => _begin(d.globalPosition.dy),
        onVerticalDragUpdate: across
            ? null
            : (d) => _update(d.globalPosition.dy),
        onVerticalDragEnd: across
            ? null
            : (_) {
                setState(() => _drag = false);
                w.onEnd();
              },
        onVerticalDragCancel: across
            ? null
            : () => setState(() => _drag = false),
        child: SizedBox(
          width: across ? t.sizes.resizeHit : null,
          height: across ? null : t.sizes.resizeHit,
          child: Align(
            alignment: across
                ? (w.grow > 0 ? Alignment.centerRight : Alignment.centerLeft)
                : (w.grow > 0 ? Alignment.bottomCenter : Alignment.topCenter),
            child: line,
          ),
        ),
      ),
    );
  }
}

/// A [ResizeHandle] on a pane edge (see [ResizeHandle.horizontal]).
class PaneResizeHandle extends StatelessWidget {
  const PaneResizeHandle({
    super.key,
    required this.width,
    required this.min,
    required this.max,
    required this.grow,
    required this.onResize,
    required this.onEnd,
    required this.onReset,
  });
  final double width, min, max, grow;
  final ValueChanged<double> onResize;
  final VoidCallback onEnd, onReset;

  @override
  Widget build(BuildContext context) => ResizeHandle.horizontal(
    width: () => width,
    min: min,
    max: max,
    grow: grow,
    onResize: onResize,
    onEnd: onEnd,
    onReset: onReset,
  );
}
