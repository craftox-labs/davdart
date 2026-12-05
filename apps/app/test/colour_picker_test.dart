import 'package:flutter/material.dart';
import 'package:forui/forui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/colour_picker.dart';
import 'package:davdart_app/ui/icon_picker.dart';
import 'package:davdart_app/ui/entity_icons.dart';
import 'package:davdart_app/ui/theme.dart';

Future<void> _pump(WidgetTester t, Widget child, double width) => t.pumpWidget(
  MaterialApp(
    builder: (c, w) =>
        FTheme(data: buildTheme(Brightness.light, touch: false), child: w!),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: width, child: child),
      ),
    ),
  ),
);

/// The cell rects in order; asserts the grid spans [box] edge to edge with
/// the same gap between columns and between rows.
void _expectGrid(WidgetTester t, List<Key> keys, Rect box) {
  final r = [for (final k in keys) t.getRect(find.byKey(k))];
  final gap = Tokens.light.sizes.swatchGap;
  final cols = r.where((x) => x.top == r.first.top).length;
  expect(r.first.left, closeTo(box.left, 0.5));
  expect(r[cols - 1].right, closeTo(box.right, 0.5));
  for (var i = 1; i < cols; i++) {
    expect(r[i].left - r[i - 1].right, closeTo(gap, 0.5));
  }
  for (var i = cols; i < r.length; i++) {
    expect(r[i].top - r[i - cols].bottom, closeTo(gap, 0.5));
    expect(r[i].left, closeTo(r[i - cols].left, 0.5));
  }
  expect(r.first.width, closeTo(r.first.height, 0.5));
}

void main() {
  test('the palette has 22 colours and the first eight are the defaults', () {
    final keys = [for (final c in Tokens.light.palette.colours) c.key];
    expect(keys.length, 22);
    expect(keys.toSet().length, 22);
    expect(keys.take(8), [
      'indigo',
      'blue',
      'purple',
      'teal',
      'pink',
      'amber',
      'green',
      'grey',
    ]);
    expect(PaletteTokens.dark.colours.map((c) => c.key), keys);
    expect(PaletteTokens.defaultCount, 8);
  });

  testWidgets('swatches fill the width, equal gaps on both axes', (t) async {
    await _pump(
      t,
      ColourPicker(
        key: const Key('picker'),
        selected: null,
        id: 'x',
        onChanged: (_) {},
      ),
      440,
    );
    _expectGrid(t, [
      for (final c in Tokens.light.palette.colours) Key('colour-pick-${c.key}'),
    ], t.getRect(find.byKey(const Key('picker'))));
  });

  testWidgets('icons fill the width the same way, with the same columns', (
    t,
  ) async {
    await _pump(
      t,
      Column(
        children: [
          ColourPicker(
            key: const Key('c'),
            selected: null,
            id: 'x',
            onChanged: (_) {},
          ),
          IconPicker(key: const Key('i'), selected: null, onChanged: (_) {}),
        ],
      ),
      440,
    );
    final box = t.getRect(find.byKey(const Key('i')));
    final icons = [
      for (final k in entityIcons.keys.take(22)) Key('icon-pick-$k'),
    ];
    _expectGrid(t, icons, box);
    final colours = [
      for (final c in Tokens.light.palette.colours.take(11))
        Key('colour-pick-${c.key}'),
    ];
    for (var i = 0; i < 11; i++) {
      expect(
        t.getRect(find.byKey(colours[i])).left,
        closeTo(t.getRect(find.byKey(icons[i])).left, 0.5),
      );
    }
    // 22 colours fill two rows of 11 at this width.
    expect(
      t.getRect(find.byKey(const Key('colour-pick-slate'))).top,
      isNot(t.getRect(find.byKey(const Key('colour-pick-indigo'))).top),
    );
  });
}
