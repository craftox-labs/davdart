import 'package:davdart_app/ui/parts.dart';
import 'package:davdart_app/ui/section_card.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

void main() {
  for (final width in [600.0, 900.0]) {
    testWidgets('a list row spans the card: the note ends at its right edge, '
        'the title grows (card $width)', (t) async {
      t.view.physicalSize = Size(width + 100, 600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          builder: (c, child) => FTheme(
            data: buildTheme(Brightness.light, touch: false),
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: SectionCard(
                  key: const Key('card'),
                  title: 'Recent',
                  children: [
                    ItemRow(
                      key: const Key('row'),
                      icon: FLucideIcons.fileText,
                      title: 'A long title ' * 12,
                      note: '5 Dec',
                      onPress: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final card = t.getRect(find.byKey(const Key('card')));
      final inset = tokensOf(t.element(find.byKey(const Key('card'))))
          .space
          .cardInset;
      final note = t.getRect(find.text('5 Dec'));
      final title = t.getRect(find.textContaining('A long title').first);
      // The row's own side inset sits inside the card's.
      final tight = tokensOf(t.element(find.byKey(const Key('card'))))
          .space
          .inlineGapTight;
      expect(note.right, closeTo(card.right - inset - tight, 1));
      // The title fills what the note leaves.
      expect(title.right, lessThan(note.left));
      expect(note.left - title.right, lessThan(60));
      expect(title.width, greaterThan(width / 2));
    });
  }
}
