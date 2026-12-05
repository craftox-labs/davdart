import 'package:davdart_app/ui/parts.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

Finder _k(String k) => find.byKey(Key(k));

/// A sample app that opens [open] from a button.
Future<void> _pump(
  WidgetTester t,
  double width,
  VoidCallback Function(BuildContext) open,
) async {
  t.view.physicalSize = Size(width, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      builder: (c, child) => FTheme(
        data: buildTheme(Brightness.light, touch: width < 600),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              key: const Key('open'),
              onPressed: open(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  for (final width in [1000.0, 390.0]) {
    group('dialog frame at $width', () {
      var saved = 0;
      setUp(() => saved = 0);

      Future<void> form(WidgetTester t, {bool destructive = false}) async {
        await _pump(
          t,
          width,
          (context) =>
              () => showAppDialog(
                context,
                title: 'Sample',
                destructive: destructive,
                content: const Text('body'),
                actions: [
                  const CancelButton(),
                  ActionButton(
                    'Save',
                    key: const Key('save'),
                    onPress: (ctx) {
                      saved++;
                      Navigator.of(ctx).pop();
                    },
                  ),
                ],
              ),
        );
        await t.tap(_k('open'));
        await t.pumpAndSettle();
        expect(find.text('Sample'), findsOneWidget);
      }

      testWidgets('the X closes without saving', (t) async {
        await form(t);
        expect(_k('dialog-close'), findsOneWidget);
        if (width < 600) {
          expect(
            t.getSize(_k('dialog-close')).height,
            greaterThanOrEqualTo(44),
          );
        }
        await t.tap(_k('dialog-close'));
        await t.pumpAndSettle();
        expect(find.text('Sample'), findsNothing);
        expect(saved, 0);
      });

      testWidgets('Escape closes without saving', (t) async {
        await form(t);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
        expect(find.text('Sample'), findsNothing);
        expect(saved, 0);
      });

      testWidgets('a tap on the scrim closes without saving', (t) async {
        await form(t);
        await t.tapAt(const Offset(4, 4));
        await t.pumpAndSettle();
        expect(find.text('Sample'), findsNothing);
        expect(saved, 0);
      });

      testWidgets('a plain dialog drops Cancel; the primary stays', (t) async {
        await form(t);
        expect(find.text('Cancel'), findsNothing);
        expect(_k('save'), findsOneWidget);
        if (width < 600) {
          // Full width on a phone.
          final dialog = t.getRect(find.byType(FDialog));
          expect(t.getSize(_k('save')).width, greaterThan(dialog.width / 2));
        } else {
          // Right-aligned.
          final dialog = t.getRect(find.byType(FDialog));
          expect(t.getRect(_k('save')).right, lessThanOrEqualTo(dialog.right));
          expect(t.getRect(_k('save')).left, greaterThan(dialog.center.dx));
        }
        await t.tap(_k('save'));
        await t.pumpAndSettle();
        expect(saved, 1);
      });

      testWidgets('a destructive dialog keeps Cancel next to the action', (
        t,
      ) async {
        await form(t, destructive: true);
        expect(find.text('Cancel'), findsOneWidget);
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
        expect(find.text('Sample'), findsNothing);
        expect(saved, 0);
      });

      testWidgets('a picker with no actions has no footer', (t) async {
        await _pump(
          t,
          width,
          (context) =>
              () => showAppDialog(
                context,
                title: 'Pick',
                content: const Text('options'),
                actions: const [],
              ),
        );
        await t.tap(_k('open'));
        await t.pumpAndSettle();
        // Only the close X is a button.
        expect(find.byType(FButton), findsOneWidget);
        expect(_k('dialog-close'), findsOneWidget);
      });

      testWidgets('while busy nothing closes it: X, Escape, scrim, Cancel', (
        t,
      ) async {
        final busy = ValueNotifier<bool>(true);
        addTearDown(busy.dispose);
        await _pump(
          t,
          width,
          (context) =>
              () => showAppDialog(
                context,
                title: 'Sample',
                destructive: true,
                busy: busy,
                content: const Text('working'),
                actions: [const CancelButton()],
              ),
        );
        await t.tap(_k('open'));
        await t.pumpAndSettle();
        await t.tap(_k('dialog-close'), warnIfMissed: false);
        await t.pumpAndSettle();
        expect(find.text('Sample'), findsOneWidget);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
        expect(find.text('Sample'), findsOneWidget);
        await t.tapAt(const Offset(4, 4));
        await t.pumpAndSettle();
        expect(find.text('Sample'), findsOneWidget);
        await t.tap(find.text('Cancel'));
        await t.pumpAndSettle();
        expect(find.text('Sample'), findsOneWidget);
        // Done: it closes again.
        busy.value = false;
        await t.pumpAndSettle();
        await t.tap(_k('dialog-close'));
        await t.pumpAndSettle();
        expect(find.text('Sample'), findsNothing);
      });
    });
  }
}
