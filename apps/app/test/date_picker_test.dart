import 'package:davdart/davdart.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/option_keys.dart';
import 'package:davdart_app/ui/property/date_property_picker.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

Finder _k(String k) => find.byKey(Key(k));

const _tokens = Tokens.light;

Future<void> _pump(
  WidgetTester t,
  Widget child, {
  double width = 1000,
  bool vim = true,
}) async {
  t.view.physicalSize = Size(width, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    FTheme(
      data: buildTheme(Brightness.light, touch: false),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(size: Size(width, 800)),
          child: VimKeysScope(
            vim: vim,
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(width: width, child: child),
            ),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

DateTime _day(int days) {
  final n = DateTime.now().add(Duration(days: days));
  return DateTime.utc(n.year, n.month, n.day);
}

void main() {
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() => LocalZone.use(null));

  group('DatePropertyPicker', () {
    // Focuses the 10th and returns a function that presses keys and then
    // Enter, giving the day picked.
    Future<Future<DateTime?> Function(List<LogicalKeyboardKey>)> calendar(
      WidgetTester t, {
      required bool vim,
    }) async {
      DateTime? picked;
      await _pump(
        t,
        DatePropertyPicker(id: 'd', onPick: (d) => picked = d),
        vim: vim,
      );
      Focus.of(
        t.element(
          find
              .descendant(
                of: _k('property-date-d-calendar'),
                matching: find.text('10'),
              )
              .first,
        ),
      ).requestFocus();
      await t.pump();
      // The test font overflows the calendar header.
      while (t.takeException() != null) {}
      return (keys) async {
        for (final k in [...keys, LogicalKeyboardKey.enter]) {
          await t.sendKeyEvent(k);
          await t.pump();
        }
        while (t.takeException() != null) {}
        return picked;
      };
    }

    testWidgets('the calendar moves with h/j/k/l like the arrows', (t) async {
      final press = await calendar(t, vim: true);
      final moved = await press([LogicalKeyboardKey.keyH]);
      // A day and a week away and back again, by arrows and letters.
      expect(await press([LogicalKeyboardKey.arrowRight]), isNot(moved));
      expect(await press([LogicalKeyboardKey.keyH]), moved);
      expect(await press([LogicalKeyboardKey.keyK]), isNot(moved));
      expect(await press([LogicalKeyboardKey.keyJ]), moved);
      expect(await press([LogicalKeyboardKey.arrowUp]), isNot(moved));
      expect(await press([LogicalKeyboardKey.keyJ]), moved);
      expect(await press([LogicalKeyboardKey.keyL]), isNot(moved));
    });

    testWidgets('with Vim off the calendar ignores the letters', (t) async {
      final press = await calendar(t, vim: false);
      final first = await press([LogicalKeyboardKey.keyH]);
      expect(await press([LogicalKeyboardKey.keyJ]), first);
      expect(await press([LogicalKeyboardKey.keyL]), first);
      expect(await press([LogicalKeyboardKey.arrowLeft]), isNot(first));
    });

    testWidgets('the relative days, then the week, a calendar and Clear', (
      t,
    ) async {
      await _pump(t, DatePropertyPicker(id: 'due', onPick: (_) {}));
      for (final (key, label) in [
        ('yesterday', 'Yesterday'),
        ('today', 'Today'),
        ('tomorrow', 'Tomorrow'),
      ]) {
        expect(_k('property-date-due-$key'), findsOneWidget);
        expect(
          find.descendant(
            of: _k('property-date-due-$key'),
            matching: find.text(label),
          ),
          findsOneWidget,
        );
      }
      // The next seven days, each worded like an event's day.
      for (var d = 2; d <= 8; d++) {
        expect(_k('property-date-due-$d'), findsOneWidget);
      }
      expect(_k('property-date-due-calendar'), findsOneWidget);
      expect(find.byType(FCalendar), findsOneWidget);
      expect(_k('property-date-due-clear'), findsOneWidget);
      t.takeException(); // the test font overflows the calendar header
    });

    testWidgets('a day row picks that day; Clear picks null', (t) async {
      final picked = <DateTime?>[];
      await _pump(t, DatePropertyPicker(id: 'due', onPick: picked.add));
      await t.tap(_k('property-date-due-tomorrow'));
      await t.pumpAndSettle();
      expect(picked, [_day(1)]);
      await t.tap(_k('property-date-due-clear'));
      await t.pumpAndSettle();
      expect(picked.last, isNull);
      t.takeException();
    });

    testWidgets('the picked day is checked', (t) async {
      await _pump(
        t,
        DatePropertyPicker(id: 'due', value: _day(0), onPick: (_) {}),
      );
      expect(
        find.descendant(
          of: _k('property-date-due-today'),
          matching: find.byIcon(FLucideIcons.check),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _k('property-date-due-tomorrow'),
          matching: find.byIcon(FLucideIcons.check),
        ),
        findsNothing,
      );
      t.takeException();
    });

    testWidgets('rows are touch tall', (t) async {
      await _pump(t, DatePropertyPicker(id: 'due', onPick: (_) {}));
      expect(
        t.getSize(_k('property-date-due-today')).height,
        _tokens.sizes.touchTarget,
      );
      t.takeException();
    });
  });
}
