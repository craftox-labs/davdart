import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../theme/tokens.dart';
import 'theme.dart';

/// One cell of a [Grid12]: [child] over [span] of the 12 columns.
///
/// [minWidth] is the least width the cell may get. When the width the span
/// would give it is smaller, its row stacks (every cell full width) instead of
/// squeezing it.
class GridCell {
  const GridCell({required this.span, required this.child, this.minWidth})
    : assert(span >= 1 && span <= 12, 'span is a whole number from 1 to 12');
  final int span;
  final double? minWidth;
  final Widget child;
}

/// The page layout grid: 12 equal columns, [SpaceTokens.cardGap] between
/// cells (and between stacked rows).
///
/// - The 12 columns are equal with [SpaceTokens.cardGap] between them; a cell
///   spans its columns and the gaps inside them, so 7 + 5 fills the width and
///   every row's cells line up with the rows above and below.
/// - Cells fill a row left to right; a cell that would take the row past 12
///   starts a new row (6 + 6 + 6 is two rows). A short row keeps its cells'
///   proportion and leaves the rest empty.
/// - Below [Tokens.gridBreakpoint] of the grid's own width every cell stacks
///   in one column (set [collapse] to false to keep the columns at any width,
///   for a strip that does its own narrow layout).
/// - A cell whose [GridCell.minWidth] the span cannot honour stacks its row.
/// - Cells of a row stretch to the row's height unless [crossAxis] says
///   otherwise.
///
/// Rows size to their content, so a grid works inside a scroll view. For a
/// right column that runs full height beside a stack on the left, make the
/// left cell hold a [CardStack] and give the right cell its own: the cells
/// are the columns.
class Grid12 extends StatelessWidget {
  const Grid12({
    super.key,
    required this.cells,
    this.crossAxis = CrossAxisAlignment.stretch,
    this.collapse = true,
    this.fill = false,
  });
  final List<GridCell> cells;
  final CrossAxisAlignment crossAxis;
  final bool collapse;

  /// Fills a bounded height with one row of columns: every cell gets the
  /// height it is given (tight), so a cell can scroll on its own. Meant for a
  /// grid of one row placed where the height is bounded (an `Expanded`); it
  /// needs [collapse] off or a width past [Tokens.gridBreakpoint].
  final bool fill;

  /// Width of [span] columns of a grid [width] wide with [gap] between
  /// columns: the columns' share plus the gaps inside the span.
  static double columnsWidth(double width, double gap, int span) =>
      math.max(0, (width - gap * 11) / 12 * span + gap * (span - 1));

  /// The cells split into rows of at most 12 columns.
  static List<List<GridCell>> rowsOf(List<GridCell> cells) {
    final rows = <List<GridCell>>[];
    var used = 0;
    for (final c in cells) {
      if (rows.isEmpty || used + c.span > 12) {
        rows.add([]);
        used = 0;
      }
      rows.last.add(c);
      used += c.span;
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final gap = tokensOf(context).space.cardGap;
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        // An unbounded width (a horizontal scroller) has no columns to share.
        if (!w.isFinite) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: gap,
            children: [for (final x in cells) x.child],
          );
        }
        Widget stacked(Iterable<GridCell> row) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: gap,
          children: [for (final x in row) x.child],
        );
        if (collapse && w < Tokens.gridBreakpoint) return stacked(cells);
        final rows = [
          for (final row in rowsOf(cells))
            () {
              final fits = row.every(
                (x) =>
                    x.minWidth == null ||
                    columnsWidth(w, gap, x.span) >= x.minWidth!,
              );
              if (!fits) return stacked(row);
              return _Band(
                spans: [for (final x in row) x.span],
                gap: gap,
                crossAxis: crossAxis,
                fill: fill,
                children: [for (final x in row) x.child],
              );
            }(),
        ];
        if (fill && rows.length == 1) return rows.single;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: gap,
          children: rows,
        );
      },
    );
  }
}

/// One row of the grid: children over [spans] of 12 columns with [gap]
/// between. A row cannot be a `Row` with stretch: that needs a bounded height,
/// and an `IntrinsicHeight` cannot hold a `LayoutBuilder`. So the cells are
/// laid out loose first and, when stretching, again at the tallest height.
class _Band extends MultiChildRenderObjectWidget {
  const _Band({
    required this.spans,
    required this.gap,
    required this.crossAxis,
    this.fill = false,
    required super.children,
  });
  final List<int> spans;
  final double gap;
  final CrossAxisAlignment crossAxis;
  final bool fill;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderBand(spans, gap, crossAxis, fill);

  @override
  void updateRenderObject(BuildContext context, _RenderBand r) => r
    ..spans = spans
    ..gap = gap
    ..crossAxis = crossAxis
    ..fill = fill;
}

class _BandData extends ContainerBoxParentData<RenderBox> {}

class _RenderBand extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _BandData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _BandData> {
  _RenderBand(this._spans, this._gap, this._crossAxis, this._fill);

  List<int> _spans;
  double _gap;
  CrossAxisAlignment _crossAxis;
  bool _fill;

  set fill(bool v) {
    if (v == _fill) return;
    _fill = v;
    markNeedsLayout();
  }

  set spans(List<int> v) {
    _spans = v;
    markNeedsLayout();
  }

  set gap(double v) {
    if (v == _gap) return;
    _gap = v;
    markNeedsLayout();
  }

  set crossAxis(CrossAxisAlignment v) {
    if (v == _crossAxis) return;
    _crossAxis = v;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BandData) child.parentData = _BandData();
  }

  double _cellWidth(double width, int span) =>
      Grid12.columnsWidth(width, _gap, span);

  @override
  void performLayout() {
    final width = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : constraints.minWidth;
    final cells = <RenderBox>[];
    for (var c = firstChild; c != null; c = childAfter(c)) {
      cells.add(c);
    }
    if (_fill && constraints.hasBoundedHeight) {
      final h = constraints.maxHeight;
      var x = 0.0;
      for (var i = 0; i < cells.length; i++) {
        final w = _cellWidth(width, _spans[i]);
        cells[i].layout(BoxConstraints.tightFor(width: w, height: h));
        (cells[i].parentData! as _BandData).offset = Offset(x, 0);
        x += w + _gap;
      }
      size = constraints.constrain(Size(width, h));
      return;
    }
    var tallest = 0.0;
    for (var i = 0; i < cells.length; i++) {
      cells[i].layout(
        BoxConstraints.tightFor(width: _cellWidth(width, _spans[i])),
        parentUsesSize: true,
      );
      tallest = math.max(tallest, cells[i].size.height);
    }
    var x = 0.0;
    for (var i = 0; i < cells.length; i++) {
      final w = _cellWidth(width, _spans[i]);
      // A cell already as tall as the row keeps its first layout.
      if (_crossAxis == CrossAxisAlignment.stretch &&
          cells[i].size.height != tallest) {
        cells[i].layout(
          // A least height, not a tight one: tight constraints would make the
          // cell a relayout boundary, and its own growth (an inline editor
          // opening) would then never reach this band.
          BoxConstraints(minWidth: w, maxWidth: w, minHeight: tallest),
          parentUsesSize: true,
        );
      }
      final spare = tallest - cells[i].size.height;
      (cells[i].parentData! as _BandData).offset = Offset(
        x,
        switch (_crossAxis) {
          CrossAxisAlignment.end => spare,
          CrossAxisAlignment.center => spare / 2,
          _ => 0,
        },
      );
      x += w + _gap;
    }
    size = constraints.constrain(Size(width, tallest));
  }

  @override
  double computeMinIntrinsicHeight(double width) => 0;

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}
