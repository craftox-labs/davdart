import 'package:davdart_app/ui/project_overview.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/material.dart';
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
}
