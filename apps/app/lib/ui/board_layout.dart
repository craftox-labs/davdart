import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../theme/tokens.dart';
import 'chips.dart';
import 'collapsible_section.dart';
import 'content_grid.dart';
import 'key_nav_ui.dart';
import 'motion.dart';
import 'page_layout.dart';
import 'property/property_defs.dart' show statusWordOf;
import 'theme.dart';

/// A column's heading: the status's shared display name (sentence case), or
/// the column word capitalised ('Notes', 'Other').
String _columnLabel(String name) {
  final w = statusWordOf(name);
  return w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}';
}

/// The status whose accordion section starts open: doing, else the first
/// status with items.
String boardDefaultOpen<T>(List<(String, List<T>)> cols) =>
    cols.any((c) => c.$1 == 'doing' && c.$2.isNotEmpty)
    ? 'doing'
    : cols.firstWhere((c) => c.$2.isNotEmpty, orElse: () => cols.first).$1;

/// The shared layout of the note board and the task board, so the two stay
/// identical: equal columns across a wide screen (fixed-width columns that
/// scroll sideways when they would be narrower than [Tokens.sizes]
/// `boardColumn`), and on a phone one column with a collapsible section per
/// status and title-only cards.
///
/// [itemBuilder] builds one card; [compact] is true in the phone sections.
/// [wrap] lets a board make a column or section a drop target or give it a
/// menu. [openMap] remembers which phone sections the user opened or closed.
/// [onAccordion] is told whether the phone layout is showing (the keyboard
/// grid needs to know). [embedded] sizes the phone layout to its content so a
/// parent scroll view carries it. [header] sits above the columns (the
/// board's search and Filter toolbar), in the same page padding.
/// How many cards the done column or section shows before "Show all".
const boardDoneCap = 10;

/// The [openMap] key that remembers the done column was expanded.
const boardDoneAllKey = 'done#all';

/// The column shown for [name]: done is ordered newest first by [modified]
/// and cut to [boardDoneCap] unless [showAll]. Other columns pass through.
List<T> boardCapped<T>(
  String name,
  List<T> items,
  DateTime? Function(T item) modified, {
  bool showAll = false,
}) {
  if (name != 'done') return items;
  final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  final sorted = [...items]
    ..sort((a, b) => (modified(b) ?? epoch).compareTo(modified(a) ?? epoch));
  return showAll || sorted.length <= boardDoneCap
      ? sorted
      : sorted.sublist(0, boardDoneCap);
}

class BoardLayout<T> extends StatefulWidget {
  const BoardLayout({
    super.key,
    required this.cols,
    required this.itemBuilder,
    required this.idOf,
    required this.openMap,
    required this.modified,
    this.wrap,
    this.dot,
    this.onAccordion,
    this.onShowAll,
    this.embedded = false,
    this.headerAction,
    this.header,
    this.empty,
  });

  final List<(String, List<T>)> cols;
  final Widget Function(String column, T item, bool compact) itemBuilder;

  /// A stable id of an item, so an item new to a column animates in.
  final String Function(T item) idOf;
  final Map<String, bool> openMap;

  /// Last-modified time of an item; orders the done column.
  final DateTime? Function(T item) modified;
  final Widget Function(String column, Widget child)? wrap;

  /// The status shown by a column's dot (null for none); the column name by
  /// default.
  final String? Function(String column)? dot;
  final void Function(bool accordion)? onAccordion;
  final bool embedded;

  /// A button at the right end of a column's header (add an item in that
  /// status), or null for none; also the phone section's trailing widget.
  final Widget? Function(String column)? headerAction;

  /// Shown above the columns, inside the page's padding: the board's own
  /// toolbar (search, Filter). Scrolls with the phone sections.
  final Widget? header;

  /// Stands in for the columns when there are none (a search or Filter that
  /// keeps nothing, a Space still loading): it sits under [header] in the
  /// same shape a board with columns has, so the toolbar's field keeps its
  /// focus while a query is typed.
  final Widget? empty;

  /// Called after "Show all" or "Show fewer" changed what the done column
  /// lists (the keyboard grid republishes its rows).
  final VoidCallback? onShowAll;

  @override
  State<BoardLayout<T>> createState() => _BoardLayoutState<T>();
}

class _BoardLayoutState<T> extends State<BoardLayout<T>> {
  Widget _wrap(String name, Widget child) =>
      widget.wrap == null ? child : widget.wrap!(name, child);

  bool get _all => widget.openMap[boardDoneAllKey] ?? false;

  void _setAll(bool v) {
    setState(() {
      if (v) {
        widget.openMap[boardDoneAllKey] = true;
      } else {
        widget.openMap.remove(boardDoneAllKey);
      }
    });
    widget.onShowAll?.call();
  }

  /// The "Show all (X)" / "Show fewer" control under a capped done column.
  Widget _more(String name, int total) {
    final t = tokensOf(context);
    if (name != 'done' || total <= boardDoneCap) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(bottom: t.space.cardGap),
      child: FButton(
        key: Key(_all ? 'board-done-show-fewer' : 'board-done-show-all'),
        variant: FButtonVariant.outline,
        size: FButtonSizeVariant.sm,
        onPress: () => _setAll(!_all),
        child: Text(_all ? 'Show fewer' : 'Show all ($total)'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => InsertScope(
    ids: [
      for (final (n, items) in widget.cols)
        for (final i in items) '$n/${widget.idOf(i)}',
    ],
    child: Builder(builder: _layout),
  );

  Widget _layout(BuildContext context) {
    final t = tokensOf(context);
    final onAccordion = widget.onAccordion;
    final embedded = widget.embedded;
    final openMap = widget.openMap;
    final idOf = widget.idOf;
    List<Widget> rowsOf(String column, List<T> items, bool compact) =>
        motionRowList([
          for (final i in items)
            MotionRow(
              '$column/${idOf(i)}',
              ValueKey('ins-$column-${idOf(i)}'),
              widget.itemBuilder(column, i, compact),
            ),
        ]);
    final dot = widget.dot;
    // Empty Backlog stays hidden by the callers; done is capped here. A done
    // column back at the cap or under it forgets "Show all".
    if (_all &&
        widget.cols.every(
          (c) => c.$1 != 'done' || c.$2.length <= boardDoneCap,
        )) {
      widget.openMap.remove(boardDoneAllKey);
    }
    final full = widget.cols;
    // No columns: the caller's [empty] stands in for them, under the same
    // header and in the same shape, so a search that keeps nothing never
    // rebuilds the toolbar (and loses the field's focus).
    final isEmpty = full.isEmpty;
    final empty = widget.empty ?? const SizedBox.shrink();
    final cols = isEmpty
        ? <(String, List<T>)>[]
        : [
            for (final (n, items) in full)
              (n, boardCapped(n, items, widget.modified, showAll: _all)),
          ];
    final totals = {for (final (n, items) in full) n: items.length};
    final page = EdgeInsets.fromLTRB(
      t.space.pagePaddingH,
      t.space.pagePaddingTop,
      t.space.pagePaddingH,
      t.space.pagePaddingBottom,
    );
    String? dotOf(String n) => dot == null ? n : dot(n);
    Widget column(String name, List<T> items) => _wrap(
      name,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(bottom: t.space.sectionHeadGap),
            child: Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: SectionHeadRow(
                      lead: Padding(
                        padding: EdgeInsets.only(right: t.space.md),
                        child: StatusDot(dotOf(name)),
                      ),
                      title: _columnLabel(name),
                      upper: false,
                      count: totals[name],
                    ),
                  ),
                ),
                ?widget.headerAction?.call(name),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.only(bottom: fabInset(context)),
              scrollCacheExtent: navCacheExtent,
              children: [
                ...rowsOf(name, items, false),
                _more(name, totals[name] ?? 0),
              ],
            ),
          ),
        ],
      ),
    );
    onAccordion?.call(false);
    // Phone (below [Tokens.wideBreakpoint]): one collapsible section per
    // status, Doing (else the first with cards) open.
    if (narrowLayout(context)) {
      final open = isEmpty ? '' : boardDefaultOpen(cols);
      onAccordion?.call(true);
      return ListView(
        key: const Key('board-accordion'),
        shrinkWrap: embedded,
        physics: embedded ? const NeverScrollableScrollPhysics() : null,
        padding: pagePadding(context, fab: !embedded),
        children: [
          if (widget.header case final header?) ...[
            header,
            SizedBox(height: t.space.cardGap),
          ],
          if (isEmpty)
            empty
          else
            for (final (name, items) in cols)
              _wrap(
                name,
                CollapsibleSection(
                  key: ValueKey('board-acc-$name'),
                  id: 'board-acc-$name',
                  title: _columnLabel(name),
                  upper: false,
                  count: totals[name],
                  initiallyCollapsed: !(openMap[name] ?? name == open),
                  onChanged: (collapsed) => openMap[name] = !collapsed,
                  leading: StatusDot(dotOf(name)),
                  trailing: widget.headerAction?.call(name),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ...rowsOf(name, items, true),
                      _more(name, totals[name] ?? 0),
                    ],
                  ),
                ),
              ),
        ],
      );
    }
    return ContentCap(
      child: LayoutBuilder(
        builder: (context, c) {
          if (isEmpty) {
            // The columns' own shape (header, then the body): the header keeps
            // its place, the caller's empty state takes the room under it.
            return Padding(
              padding: page,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.header case final header?) ...[
                    header,
                    SizedBox(height: t.space.cardGap),
                  ],
                  Expanded(child: empty),
                ],
              ),
            );
          }
          final avail = c.maxWidth - page.horizontal;
          final colGap = t.space.cardGap;
          final each = (avail - (cols.length - 1) * colGap) / cols.length;
          final fits = each >= t.sizes.boardColumn;
          if (fits) {
            // Equal columns share the full width; gutters sit between them.
            return Padding(
              padding: page,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.header case final header?) ...[
                    header,
                    SizedBox(height: t.space.cardGap),
                  ],
                  Expanded(
                    child: Row(
                      children: [
                        for (var i = 0; i < cols.length; i++) ...[
                          if (i > 0) SizedBox(width: t.space.cardGap),
                          Expanded(child: column(cols[i].$1, cols[i].$2)),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            );
          }
          // Too narrow for the minimum: fixed-width columns that scroll.
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.header case final header?)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    page.left,
                    page.top,
                    page.right,
                    0,
                  ),
                  child: header,
                ),
              Expanded(
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  // The header above carries the page's top and side insets.
                  padding: EdgeInsets.fromLTRB(
                    page.left,
                    t.space.cardGap,
                    page.right,
                    page.bottom,
                  ),
                  children: [
                    for (var i = 0; i < cols.length; i++) ...[
                      if (i > 0) SizedBox(width: t.space.cardGap),
                      SizedBox(
                        width: t.sizes.boardColumn,
                        child: column(cols[i].$1, cols[i].$2),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
