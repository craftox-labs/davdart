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

// The tile's two steps: the title to the figure, and the figure to the caption.
double gapTitleToFigure(WidgetTester t, String id) =>
    t.getTopLeft(find.byKey(Key('t-$id-value'))).dy -
    t.getBottomLeft(find.byKey(Key('t-$id-title'))).dy;
double gapFigureToCaption(WidgetTester t, String id) =>
    t.getTopLeft(find.byKey(Key('t-$id-caption'))).dy -
    t.getBottomLeft(find.byKey(Key('t-$id-value'))).dy;

// From the content's bottom (the caption, or the figure when the tile has
// none) to the card's inner bottom edge.
double gapContentToBottom(WidgetTester t, String id) =>
    t.getBottomLeft(find.byKey(Key('t-$id'))).dy -
    Tokens.light.borders.hairline -
    t
        .getBottomLeft(
          find.byKey(
            Key(
              find.byKey(Key('t-$id-caption')).evaluate().isEmpty
                  ? 't-$id-value'
                  : 't-$id-caption',
            ),
          ),
        )
        .dy;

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

  testWidgets('wide: one gap for both steps — title to figure, figure to '
      'caption', (t) async {
    await _pumpStats(
      t,
      size: const Size(900, 400),
      spread: true,
      stats: const [
        StatTileData('a', 'Alpha', 1, caption: 'one done'),
        StatTileData('b', 'Beta', 2, caption: 'two done'),
      ],
    );
    final gap = Tokens.light.space.tileGap;
    for (final id in ['a', 'b']) {
      expect(gapTitleToFigure(t, id), closeTo(gap, 1), reason: 'tile $id');
      expect(gapFigureToCaption(t, id), closeTo(gap, 1), reason: 'tile $id');
      expect(
        gapTitleToFigure(t, id),
        closeTo(gapFigureToCaption(t, id), 1),
        reason: 'tile $id',
      );
    }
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
    // No reserved caption line: the same title-to-figure gap puts both figures
    // on one line.
    expect(
      t.getTopLeft(find.byKey(const Key('t-b-value'))).dy,
      t.getTopLeft(find.byKey(const Key('t-a-value'))).dy,
    );
    expect(find.byKey(const Key('t-b-caption')), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('wide: a tile is compact — the caption sits one card inset above '
      'the bottom edge, the title on the cards\' title line', (t) async {
    await _pumpStats(
      t,
      size: const Size(1200, 600),
      stats: const [
        StatTileData('a', 'Alpha', 1, caption: 'one done'),
        StatTileData('b', 'Beta', 2),
      ],
    );
    final inset = Tokens.light.space.cardInset;
    // The Wrap layout gives each tile its natural height.
    expect(gapContentToBottom(t, 'a'), closeTo(inset, 1));
    expect(gapContentToBottom(t, 'b'), closeTo(inset, 1));
    // The title starts where a card's title does: the card's top padding, then
    // half of what the header row has left over above the label's line box.
    final title = find.byKey(const Key('t-a-title'));
    final lineBox = t.getSize(title).height;
    final top =
        t.getTopLeft(find.byKey(const Key('t-a'))).dy +
        Tokens.light.borders.hairline +
        Tokens.light.space.cardInsetTop +
        (Tokens.light.sizes.cardHeader - lineBox) / 2;
    expect(t.getTopLeft(title).dy, closeTo(top, 0.5));
    expect(t.takeException(), isNull);
  });

  testWidgets('wide: a stretched tile keeps the block at the top', (t) async {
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
    final gap = Tokens.light.space.tileGap;
    // The two-line caption makes the row taller than this tile's own content.
    expect(
      t.getSize(find.byKey(const Key('t-d'))).height,
      t.getSize(find.byKey(const Key('t-a'))).height,
    );
    // The extra the row gives is at the bottom, not between title and figure.
    for (final id in ['b', 'c', 'd']) {
      expect(gapTitleToFigure(t, id), closeTo(gap, 1), reason: 'tile $id');
      expect(
        t.getTopLeft(find.byKey(Key('t-$id-value'))).dy,
        t.getTopLeft(find.byKey(const Key('t-a-value'))).dy,
        reason: 'tile $id',
      );
    }
    expect(
      gapContentToBottom(t, 'c'),
      greaterThan(gap + Tokens.light.space.cardInset),
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('figure and caption keep the title left edge', (t) async {
    for (final size in const [Size(900, 400), Size(360, 600)]) {
      await _pumpStats(
        t,
        size: size,
        spread: true,
        stats: const [
          StatTileData('a', 'Alpha', 1, caption: 'one done'),
          StatTileData('b', 'Beta', 2, caption: 'two done'),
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

  testWidgets('phone: equal heights, one gap for both steps, figures on one '
      'line', (t) async {
    await _pumpStats(
      t,
      size: const Size(360, 800),
      touch: true,
      stats: const [
        StatTileData('a', 'Alpha', 1, caption: 'one done'),
        StatTileData('b', 'Beta', 2),
      ],
    );
    final gap = Tokens.light.space.tileGap;
    expect(
      t.getSize(find.byKey(const Key('t-b'))).height,
      t.getSize(find.byKey(const Key('t-a'))).height,
    );
    expect(gapTitleToFigure(t, 'a'), closeTo(gap, 1));
    expect(gapFigureToCaption(t, 'a'), closeTo(gap, 1));
    expect(gapTitleToFigure(t, 'b'), closeTo(gap, 1));
    expect(
      t.getTopLeft(find.byKey(const Key('t-b-value'))).dy,
      t.getTopLeft(find.byKey(const Key('t-a-value'))).dy,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('phone: no overflow at 320 px', (t) async {
    await _pumpStats(
      t,
      size: const Size(320, 600),
      touch: true,
      stats: const [
        StatTileData(
          'a',
          'Alpha',
          1234,
          caption:
              'a caption that has to '
              'wrap onto a second line',
        ),
        StatTileData('b', 'Beta', 2),
        StatTileData('c', 'Gamma', 3, caption: 'three done'),
      ],
    );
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
