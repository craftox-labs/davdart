import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/parts.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

Future<void> _open(WidgetTester t, double width, int buttons) async {
  t.view.physicalSize = Size(width, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  late BuildContext ctx;
  await t.pumpWidget(
    MaterialApp(
      builder: (c, child) => FTheme(
        data: buildTheme(Brightness.light, touch: false),
        child: child!,
      ),
      home: Builder(
        builder: (c) {
          ctx = c;
          return const SizedBox();
        },
      ),
    ),
  );
  showAppDialog<void>(
    ctx,
    title: 'Unsaved changes',
    content: const Text('This note has edits that are not saved yet.'),
    actions: [
      for (var i = 0; i < buttons; i++)
        FButton(
          key: Key('b$i'),
          mainAxisSize: MainAxisSize.min,
          onPress: () {},
          child: Text('Go $i'),
        ),
    ],
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets('320 px: three actions stack, primary on top, no overflow', (
    t,
  ) async {
    await _open(t, 320, 3);
    expect(t.takeException(), isNull);
    final top = [
      for (var i = 0; i < 3; i++) t.getTopLeft(find.byKey(Key('b$i'))),
    ];
    expect(top[2].dy, lessThan(top[1].dy));
    expect(top[1].dy, lessThan(top[0].dy));
    expect(top[0].dx, top[1].dx);
    expect(t.getTopLeft(find.byKey(const Key('b0'))).dx, greaterThan(0));
  });

  testWidgets('wide: three actions stay in one row', (t) async {
    await _open(t, 1000, 3);
    expect(t.takeException(), isNull);
    expect(
      t.getTopLeft(find.byKey(const Key('b0'))).dy,
      t.getTopLeft(find.byKey(const Key('b2'))).dy,
    );
  });

  testWidgets('phone: the dialog is the screen width minus two gutters', (
    t,
  ) async {
    await _open(t, 390, 1);
    final gutter = Tokens.light.phone.space.phoneDialogGutter;
    // The card: the frame's padded column fills it edge to edge.
    final edge = Tokens.light.phone.space.phoneDialogEdge;
    final box = t.getRect(
      find
          .byWidgetPredicate(
            (w) => w is Padding && w.padding.horizontal == 2 * edge,
          )
          .last, // the inner frame; an outer gutter padding may match too
    );
    expect(box.width, closeTo(390 - 2 * gutter, 0.5));
    expect(box.left, closeTo(gutter, 0.5));
  });

  testWidgets('the title row sits the card top inset below the frame', (
    t,
  ) async {
    await _open(t, 800, 1);
    final sp = Tokens.light.phone.space;
    final pad = find.byWidgetPredicate(
      (w) =>
          w is Padding &&
          w.padding ==
              EdgeInsets.fromLTRB(
                sp.phoneDialogEdge,
                sp.cardInsetTop,
                sp.phoneDialogEdge,
                sp.phoneDialogEdge,
              ),
    );
    expect(pad, findsOneWidget);
    // The frame's padding starts at the card top inset: the shared token.
    final frame = t.getRect(pad);
    final close = t.getRect(find.byKey(const Key('dialog-close')));
    final inset = sp.cardInsetTop;
    expect(close.top - frame.top, closeTo(inset, 2));
    // The title is centred in the same row as the close button.
    final title = t.getRect(find.text('Unsaved changes'));
    expect(title.center.dy, closeTo(close.center.dy, 1));
  });
}
