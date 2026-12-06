import 'package:davdart_app/ui/project_overview.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:davdart_app/theme/tokens.dart';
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

Future<void> _pumpStats(
  WidgetTester t, {
  required Size size,
  required List<StatTileData> stats,
  bool spread = false,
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
        body: StatTiles(keyPrefix: 't', spread: spread, stats: stats),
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

  testWidgets('wide: the value centres between the title and the caption', (
    t,
  ) async {
    await _pumpStats(
      t,
      size: const Size(900, 400),
      spread: true,
      stats: const [
        StatTileData('a', 'Alpha', 1, caption: 'one done'),
        StatTileData('b', 'Beta', 2),
      ],
    );
    double cy(String id) => t.getCenter(find.byKey(Key('t-$id-value'))).dy;
    double tb(String id) => t.getBottomLeft(find.byKey(Key('t-$id-title'))).dy;
    // The row stretches both tiles to one height: the one with no caption is
    // taller than its content, so its figure must centre in the space below
    // the title. The title stays on the top edge and the caption on the
    // bottom edge of the stretched tile.
    final a = find.byKey(const Key('t-a'));
    final b = find.byKey(const Key('t-b'));
    expect(t.getSize(b).height, t.getSize(a).height);
    final insetTop = Tokens.light.space.cardInsetTop;
    final insetBottom = Tokens.light.space.cardInset;
    expect(
      t.getTopLeft(find.byKey(const Key('t-a-title'))).dy,
      closeTo(t.getTopLeft(a).dy + insetTop, 1),
    );
    expect(
      t.getBottomLeft(find.byKey(const Key('t-a-caption'))).dy,
      closeTo(t.getBottomLeft(a).dy - insetBottom, 1),
    );
    final captionTop = t.getTopLeft(find.byKey(const Key('t-a-caption'))).dy;
    expect(cy('a'), closeTo((tb('a') + captionTop) / 2, 1));
    // Without a caption the space below the title ends at the card's inner
    // bottom edge (the tile less its bottom padding).
    final bBottom = t.getBottomLeft(b).dy - insetBottom;
    expect(cy('b'), closeTo((tb('b') + bBottom) / 2, 1));
    expect(t.takeException(), isNull);
  });

  testWidgets('phone: the value centres between the title and the caption', (
    t,
  ) async {
    await _pumpStats(
      t,
      size: const Size(360, 800),
      touch: true,
      stats: const [
        StatTileData('a', 'Alpha', 1, caption: 'one done'),
        StatTileData('b', 'Beta', 2),
      ],
    );
    double cy(String id) => t.getCenter(find.byKey(Key('t-$id-value'))).dy;
    double tb(String id) => t.getBottomLeft(find.byKey(Key('t-$id-title'))).dy;
    final b = find.byKey(const Key('t-b'));
    expect(t.getSize(b).height, t.getSize(find.byKey(const Key('t-a'))).height);
    final captionTop = t.getTopLeft(find.byKey(Key('t-a-caption'))).dy;
    expect(cy('a'), closeTo((tb('a') + captionTop) / 2, 1));
    final bBottom = t.getBottomLeft(b).dy - Tokens.light.space.cardInset;
    expect(cy('b'), closeTo((tb('b') + bBottom) / 2, 1));
    expect(t.takeException(), isNull);
  });
}
