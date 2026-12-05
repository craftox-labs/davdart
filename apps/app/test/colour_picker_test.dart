import 'package:flutter/material.dart';
import 'package:forui/forui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/colour_picker.dart';
import 'package:davdart_app/ui/theme.dart';

void main() {
  testWidgets('swatches spread edge to edge in balanced rows', (t) async {
    await t.pumpWidget(
      MaterialApp(
        builder: (c, child) => FTheme(
          data: buildTheme(Brightness.light, touch: false),
          child: child!,
        ),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 440,
              child: ColourPicker(
                key: const Key('picker'),
                selected: null,
                id: 'x',
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    final keys = [
      for (final c in Tokens.light.palette.colours) Key('colour-pick-${c.key}'),
    ];
    final lefts = [for (final k in keys) t.getTopLeft(find.byKey(k)).dx];
    final rights = [for (final k in keys) t.getBottomRight(find.byKey(k)).dx];
    final box = t.getRect(find.byKey(const Key('picker')));
    expect(lefts.reduce((a, b) => a < b ? a : b), closeTo(box.left, 0.5));
    expect(rights.reduce((a, b) => a > b ? a : b), closeTo(box.right, 0.5));
  });
}
