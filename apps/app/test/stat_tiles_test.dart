import 'package:davdart_app/ui/project_overview.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

Future<void> _pump(WidgetTester t, int n) async {
  t.view.physicalSize = const Size(360, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      builder: (c, child) => FTheme(
        data: buildTheme(Brightness.light, touch: true),
        child: child!,
      ),
      home: Scaffold(
        body: StatTiles(
          keyPrefix: 't',
          stats: [for (var i = 0; i < n; i++) StatTileData('$i', 'Tile $i', i)],
        ),
      ),
    ),
  );
}

double _y(WidgetTester t, int i) => t.getTopLeft(find.byKey(Key('t-$i'))).dy;

Future<void> _pumpStats(
  WidgetTester t, {
  required Size size,
  required List<StatTileData> stats,
  bool touch = false,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      builder: (c, child) => FTheme(
        data: buildTheme(Brightness.light, touch: touch),
        child: child!,
      ),
      home: Scaffold(
        body: StatTiles(keyPrefix: 't', stats: stats),
      ),
    ),
  );
}

void main() {
  testWidgets('phone: up to three tiles share one row', (t) async {
    await _pump(t, 3);
    expect({_y(t, 0), _y(t, 1), _y(t, 2)}, hasLength(1));
    expect(t.takeException(), isNull);
  });

  testWidgets('phone: four tiles sit two by two', (t) async {
    await _pump(t, 4);
    expect(_y(t, 0), _y(t, 1));
    expect(_y(t, 2), _y(t, 3));
    expect(_y(t, 2), greaterThan(_y(t, 0)));
    expect(t.takeException(), isNull);
  });

  testWidgets('wide: the figure sits one tile gap under the title', (t) async {
    await _pumpStats(
      t,
      size: const Size(900, 400),
      stats: const [StatTileData('a', 'Alpha', 1)],
    );
    final gap =
        t.getTopLeft(find.byKey(const Key('t-a-value'))).dy -
        t.getBottomLeft(find.byKey(const Key('t-a-title'))).dy;
    expect(gap, closeTo(Tokens.light.space.tileGap, 1));
    expect(t.takeException(), isNull);
  });

  testWidgets('only a tile with onPress is a button; Enter presses it', (
    t,
  ) async {
    var n = 0;
    await _pumpStats(
      t,
      size: const Size(800, 600),
      stats: [
        StatTileData('a', 'A', 1, onPress: () => n++),
        const StatTileData('b', 'B', 2),
      ],
    );
    expect(find.byKey(const Key('t-a-go')), findsOneWidget);
    expect(find.byKey(const Key('t-b-go')), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(n, 1);
  });
}
