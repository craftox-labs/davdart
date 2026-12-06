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

  // The block: the figure and its caption line. A tile with no caption still
  // lays the line out empty, so every tile's block ends at the same place and
  // the equal-gap rule below holds for both.
  double gapAbove(WidgetTester t, String id) =>
      t.getTopLeft(find.byKey(Key('t-$id-value'))).dy -
      t.getBottomLeft(find.byKey(Key('t-$id-title'))).dy;
  double gapBelow(WidgetTester t, String id) =>
      t.getBottomLeft(find.byKey(Key('t-$id'))).dy -
      Tokens.light.borders.hairline -
      t.getBottomLeft(find.byKey(Key('t-$id-caption'))).dy;

  testWidgets('wide: equal space above and below the figure block, with a '
      'caption and without', (t) async {
    await _pumpStats(
      t,
      size: const Size(900, 400),
      spread: true,
      stats: const [
        StatTileData('a', 'Alpha', 1, caption: 'one done'),
        StatTileData('b', 'Beta', 2),
      ],
    );
    // One token for both sides: the space above the block is one card inset
    // and the card's own bottom inset is the same token.
    final inset = Tokens.light.space.cardInset;
    expect(gapAbove(t, 'a'), closeTo(inset, 1));
    expect(gapBelow(t, 'a'), closeTo(inset, 1));
    expect(gapAbove(t, 'b'), closeTo(inset, 1));
    expect(gapBelow(t, 'b'), closeTo(inset, 1));
    expect(gapAbove(t, 'a'), closeTo(gapBelow(t, 'a'), 1));
    expect(gapAbove(t, 'b'), closeTo(gapBelow(t, 'b'), 1));
    // The title stays on the top edge, the block under it.
    expect(
      t.getTopLeft(find.byKey(const Key('t-a-title'))).dy,
      closeTo(
        t.getTopLeft(find.byKey(const Key('t-a'))).dy +
            Tokens.light.space.cardInsetTop,
        1,
      ),
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('wide: figures line up across a row of mixed tiles', (t) async {
    await _pumpStats(
      t,
      size: const Size(900, 400),
      spread: true,
      stats: const [
        StatTileData('a', 'Alpha', 1, caption: 'one done'),
        StatTileData('b', 'Beta', 2),
      ],
    );
    // The captionless tile reserves the caption's line, so its figure sits on
    // the same line as its neighbour's.
    expect(
      t.getTopLeft(find.byKey(const Key('t-b-value'))).dy,
      t.getTopLeft(find.byKey(const Key('t-a-value'))).dy,
    );
    expect(
      t.getBottomLeft(find.byKey(const Key('t-b-caption'))).dy,
      t.getBottomLeft(find.byKey(const Key('t-a-caption'))).dy,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('the block is centred vertically only: figure and caption keep '
      'the title\'s left edge', (t) async {
    for (final size in const [Size(900, 400), Size(360, 600)]) {
      await _pumpStats(
        t,
        size: size,
        spread: true,
        stats: const [
          StatTileData('a', 'Alpha', 1, caption: 'one done'),
          StatTileData('b', 'Beta', 2),
        ],
      );
      for (final id in ['a', 'b']) {
        final left = t.getTopLeft(find.byKey(Key('t-$id-title'))).dx;
        expect(t.getTopLeft(find.byKey(Key('t-$id-value'))).dx, left);
        expect(t.getTopLeft(find.byKey(Key('t-$id-caption'))).dx, left);
      }
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('wide: a tile stretched by a taller neighbour splits the extra '
      'space above and below the block', (t) async {
    await _pumpStats(
      t,
      size: const Size(1200, 900),
      spread: true,
      stats: const [
        StatTileData(
          'a',
          'Alpha',
          1,
          caption: 'a caption long enough to wrap onto a second line',
        ),
        StatTileData('b', 'Beta', 2, caption: 'one done'),
        StatTileData('c', 'Gamma', 3),
        StatTileData('d', 'Delta', 4, caption: 'four done'),
      ],
    );
    final inset = Tokens.light.space.cardInset;
    // The two-line caption makes the row taller than this tile's own content.
    expect(
      t.getSize(find.byKey(const Key('t-b'))).height,
      t.getSize(find.byKey(const Key('t-a'))).height,
    );
    // The extra is shared, not heaped above the figure.
    expect(gapAbove(t, 'b'), greaterThan(inset));
    expect(gapAbove(t, 'b'), closeTo(gapBelow(t, 'b'), 1));
    expect(gapAbove(t, 'c'), closeTo(gapBelow(t, 'c'), 1));
    // The title stays at the top.
    expect(
      t.getTopLeft(find.byKey(const Key('t-b-title'))).dy,
      closeTo(
        t.getTopLeft(find.byKey(const Key('t-b'))).dy +
            Tokens.light.space.cardInsetTop,
        1,
      ),
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('phone: equal space above and below the figure block', (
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
    expect(
      t.getSize(find.byKey(const Key('t-b'))).height,
      t.getSize(find.byKey(const Key('t-a'))).height,
    );
    for (final id in ['a', 'b']) {
      expect(gapAbove(t, id), closeTo(gapBelow(t, id), 1), reason: 'tile $id');
    }
    expect(
      t.getTopLeft(find.byKey(const Key('t-b-value'))).dy,
      t.getTopLeft(find.byKey(const Key('t-a-value'))).dy,
    );
    expect(t.takeException(), isNull);
  });
}
