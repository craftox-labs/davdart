import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/grid.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

Finder _k(String k) => find.byKey(Key(k));

Widget _cell(String k, {double? height}) =>
    SizedBox(key: Key(k), height: height ?? 10);

Future<void> _grid(
  WidgetTester t,
  List<GridCell> cells, {
  double width = 1200,
  bool collapse = true,
  bool scroll = true,
  CrossAxisAlignment crossAxis = CrossAxisAlignment.stretch,
}) async {
  t.view.physicalSize = Size(width, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final grid = Grid12(cells: cells, collapse: collapse, crossAxis: crossAxis);
  await t.pumpWidget(
    MaterialApp(
      builder: (c, child) => FTheme(
        data: buildTheme(Brightness.light, touch: false),
        child: child!,
      ),
      home: Scaffold(body: scroll ? SingleChildScrollView(child: grid) : grid),
    ),
  );
}

double _gap(WidgetTester t) =>
    tokensOf(t.element(find.byType(Grid12))).space.cardGap;

void main() {
  testWidgets('7 and 5 fill the width less one gap, in proportion', (t) async {
    await _grid(t, [
      GridCell(span: 7, child: _cell('a')),
      GridCell(span: 5, child: _cell('b')),
    ]);
    final a = t.getRect(_k('a')), b = t.getRect(_k('b'));
    final gap = _gap(t);
    expect(a.width + gap + b.width, closeTo(1200, 0.01));
    final u = (1200 - 11 * gap) / 12;
    expect(a.width, closeTo(7 * u + 6 * gap, 0.01));
    expect(b.width, closeTo(5 * u + 4 * gap, 0.01));
    expect(b.left - a.right, closeTo(gap, 0.01));
    expect(a.top, b.top);
  });

  testWidgets('spans past 12 wrap to a new row', (t) async {
    await _grid(t, [
      for (final k in ['a', 'b', 'c']) GridCell(span: 6, child: _cell(k)),
    ]);
    final a = t.getRect(_k('a')), b = t.getRect(_k('b'));
    final c = t.getRect(_k('c'));
    expect(a.top, b.top);
    expect(c.top, greaterThan(a.bottom));
    expect(c.left, a.left);
    // A short row keeps its proportion: half the width, not all of it.
    expect(c.width, closeTo(a.width, 0.01));
  });

  testWidgets('below the breakpoint the cells stack', (t) async {
    await _grid(t, [
      GridCell(span: 7, child: _cell('a')),
      GridCell(span: 5, child: _cell('b')),
    ], width: Tokens.gridBreakpoint - 1);
    final a = t.getRect(_k('a')), b = t.getRect(_k('b'));
    expect(a.left, b.left);
    expect(a.width, b.width);
    expect(b.top - a.bottom, closeTo(_gap(t), 0.01));
  });

  testWidgets('collapse off keeps the columns at any width', (t) async {
    await _grid(
      t,
      [
        GridCell(span: 6, child: _cell('a')),
        GridCell(span: 6, child: _cell('b')),
      ],
      width: 400,
      collapse: false,
    );
    expect(t.getRect(_k('a')).top, t.getRect(_k('b')).top);
  });

  testWidgets('a cell below its minWidth stacks its row', (t) async {
    final cells = [
      GridCell(span: 7, child: _cell('a')),
      GridCell(span: 5, minWidth: 400, child: _cell('b')),
    ];
    // 900 wide: 5 columns are under 400, so the row stacks.
    await _grid(t, cells, width: 900);
    expect(t.getRect(_k('a')).left, t.getRect(_k('b')).left);
    // 1200 wide: it fits.
    await _grid(t, cells, width: 1300);
    expect(t.getRect(_k('a')).top, t.getRect(_k('b')).top);
  });

  testWidgets('cells of a row stretch to the tallest, or do not', (t) async {
    final cells = [
      GridCell(span: 6, child: _cell('a', height: 40)),
      GridCell(span: 6, child: _cell('b', height: 90)),
    ];
    await _grid(t, cells);
    expect(t.getSize(_k('a')).height, 90);
    await _grid(t, cells, crossAxis: CrossAxisAlignment.start);
    expect(t.getSize(_k('a')).height, 40);
    expect(t.getSize(_k('b')).height, 90);
  });

  testWidgets('no overflow from 320 to 1600, in a scroll view or not', (
    t,
  ) async {
    for (final w in [320.0, 600.0, 879.0, 880.0, 1000.0, 1280.0, 1600.0]) {
      for (final scroll in [true, false]) {
        await _grid(
          t,
          [
            GridCell(span: 7, child: _cell('a', height: 50)),
            GridCell(span: 5, minWidth: 320, child: _cell('b', height: 80)),
            GridCell(span: 12, child: _cell('c')),
          ],
          width: w,
          scroll: scroll,
        );
        expect(t.takeException(), isNull, reason: 'width $w scroll $scroll');
        expect(t.getRect(_k('a')).right, lessThanOrEqualTo(w + 0.01));
      }
    }
  });

  testWidgets('fill gives each cell the bounded height, to scroll on its own', (
    t,
  ) async {
    t.view.physicalSize = const Size(1200, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        builder: (c, child) => FTheme(
          data: buildTheme(Brightness.light, touch: false),
          child: child!,
        ),
        home: Scaffold(
          body: Column(
            children: [
              const SizedBox(height: 100),
              Expanded(
                child: Grid12(
                  collapse: false,
                  fill: true,
                  cells: [
                    GridCell(
                      span: 7,
                      child: SingleChildScrollView(
                        child: SizedBox(key: const Key('a'), height: 2000),
                      ),
                    ),
                    GridCell(span: 5, child: _cell('b', height: 10)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(t.takeException(), isNull);
    final scroll = find.byType(SingleChildScrollView);
    expect(t.getSize(scroll).height, 500);
    expect(
      t.getSize(_k('b')).width,
      closeTo(t.getSize(_k('a')).width * 5 / 7, 20),
    );
    await t.drag(scroll, const Offset(0, -300));
    await t.pump();
    expect(t.getTopLeft(_k('a')).dy, lessThan(0));
    expect(t.getTopLeft(_k('b')).dy, 100);
  });

  test('a span outside 1..12 is refused', () {
    expect(
      () => GridCell(span: 0, child: const SizedBox()),
      throwsAssertionError,
    );
    expect(
      () => GridCell(span: 13, child: const SizedBox()),
      throwsAssertionError,
    );
  });
}
