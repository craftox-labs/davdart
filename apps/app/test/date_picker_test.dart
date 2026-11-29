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

    testWidgets('the calendar moves by exact days with h/j/k/l', (t) async {
      final press = await calendar(t, vim: true);
      // The first arrow enters the grid (on today); that day is the start.
      final base = (await press([LogicalKeyboardKey.arrowLeft]))!;
      final d = Duration(days: 1);
      final w = Duration(days: 7);
      // Stay inside the month: step back first late in it, else forward.
      final (day, week, undoDay, undoWeek) = base.day > 7
          ? (
              LogicalKeyboardKey.keyH,
              LogicalKeyboardKey.keyK,
              LogicalKeyboardKey.keyL,
              LogicalKeyboardKey.keyJ,
            )
          : (
              LogicalKeyboardKey.keyL,
              LogicalKeyboardKey.keyJ,
              LogicalKeyboardKey.keyH,
              LogicalKeyboardKey.keyK,
            );
      final sign = base.day > 7 ? -1 : 1;
      DateTime off(Duration x) => sign < 0 ? base.subtract(x) : base.add(x);
      expect(await press([day]), off(d));
      expect(await press([undoDay]), base);
      expect(await press([week]), off(w));
      expect(await press([undoWeek]), base);
    });

    testWidgets('a text field below keeps the letters', (t) async {
      final field = FocusNode();
      addTearDown(field.dispose);
      await _pump(
        t,
        GridKeys(
          child: Column(
            children: [
              EditableText(
                controller: TextEditingController(),
                focusNode: field,
                style: const TextStyle(),
                cursorColor: const Color(0xFF000000),
                backgroundCursorColor: const Color(0xFF000000),
              ),
              const SizedBox(
                width: 40,
                height: 40,
                child: Focus(child: Text('x')),
              ),
            ],
          ),
        ),
      );
      field.requestFocus();
      await t.pump();
      for (final k in [
        LogicalKeyboardKey.keyJ,
        LogicalKeyboardKey.keyK,
        LogicalKeyboardKey.keyH,
        LogicalKeyboardKey.keyL,
      ]) {
        await t.sendKeyEvent(k);
        await t.pump();
        expect(field.hasPrimaryFocus, isTrue);
      }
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
