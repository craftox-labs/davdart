import 'package:davdart_app/ui/note_menu.dart';
import 'package:davdart_app/ui/option_keys.dart';
import 'package:davdart_app/ui/parts.dart' show field;
import 'package:davdart_app/ui/property/option_picker.dart';
import 'package:davdart_app/ui/segmented.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

Finder _k(String k) => find.byKey(Key(k));

Future<void> _pump(WidgetTester t, Widget child, {bool vim = true}) async {
  t.view.physicalSize = const Size(1000, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    FTheme(
      data: buildTheme(Brightness.light, touch: false),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(1000, 800)),
          child: VimKeysScope(
            vim: vim,
            child: Overlay(
              initialEntries: [
                OverlayEntry(
                  builder: (_) =>
                      Align(alignment: Alignment.topLeft, child: child),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

/// The value of the row the cursor is on.
String? _cursor(WidgetTester t) {
  for (final v in ['a', 'b', 'c']) {
    final cursor = find.descendant(
      of: _k('property-option-x-$v'),
      matching: find.byType(KeyCursor),
    );
    if (t.widget<KeyCursor>(cursor.first).on) return v;
  }
  return null;
}

Widget _picker({String? value, ValueChanged<String?>? onPick}) => SizedBox(
  width: 300,
  child: OptionPicker<String>(
    id: 'x',
    value: value,
    onPick: onPick ?? (_) {},
    options: const [
      PickerOption('a', 'A'),
      PickerOption('b', 'B'),
      PickerOption('c', 'C'),
    ],
  ),
);

Future<void> _key(WidgetTester t, LogicalKeyboardKey k) async {
  await t.sendKeyEvent(k);
  await t.pump();
}

void main() {
  group('option keys', () {
    testWidgets('opening highlights the current option', (t) async {
      await _pump(t, _picker(value: 'b'));
      expect(_cursor(t), 'b');
    });

    testWidgets('j and Down go next, k and Up previous, both wrap', (t) async {
      await _pump(t, _picker(value: 'b'));
      await _key(t, LogicalKeyboardKey.keyJ);
      expect(_cursor(t), 'c');
      await _key(t, LogicalKeyboardKey.keyJ);
      expect(_cursor(t), 'a');
      await _key(t, LogicalKeyboardKey.keyK);
      expect(_cursor(t), 'c');
      await _key(t, LogicalKeyboardKey.arrowDown);
      expect(_cursor(t), 'a');
      await _key(t, LogicalKeyboardKey.arrowUp);
      expect(_cursor(t), 'c');
    });

    testWidgets('Enter and Space select the highlighted option', (t) async {
      final picked = <String?>[];
      await _pump(t, _picker(value: 'a', onPick: picked.add));
      await _key(t, LogicalKeyboardKey.keyJ);
      await _key(t, LogicalKeyboardKey.enter);
      await _key(t, LogicalKeyboardKey.arrowDown);
      await _key(t, LogicalKeyboardKey.space);
      expect(picked, ['b', 'c']);
    });

    testWidgets('Vim keys off: letters ignored, arrows still move', (t) async {
      await _pump(t, _picker(value: 'a'), vim: false);
      await _key(t, LogicalKeyboardKey.keyJ);
      expect(_cursor(t), 'a');
      await _key(t, LogicalKeyboardKey.keyK);
      expect(_cursor(t), 'a');
      await _key(t, LogicalKeyboardKey.arrowDown);
      expect(_cursor(t), 'b');
    });

    testWidgets('a text field keeps j and k, but Down still moves', (t) async {
      final c = TextEditingController();
      addTearDown(c.dispose);
      await _pump(
        t,
        SizedBox(
          width: 300,
          child: OptionKeys(
            count: 3,
            initial: 0,
            onSelect: (_) {},
            builder: (context, cursor) => Column(
              children: [
                field(key: const Key('f'), controller: c, hint: ''),
                Text('cursor $cursor', key: const Key('cur')),
              ],
            ),
          ),
        ),
      );
      await t.tap(_k('f'));
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await t.enterText(_k('f'), 'jk');
      await t.pump();
      expect(find.text('cursor 0'), findsOneWidget);
      await _key(t, LogicalKeyboardKey.arrowDown);
      expect(find.text('cursor 1'), findsOneWidget);
    });

    testWidgets('the segmented switcher moves focus with j and k', (t) async {
      await _pump(
        t,
        Segmented<String>(
          segments: const [
            Segment('a', 'A', 'seg-a'),
            Segment('b', 'B', 'seg-b'),
          ],
          value: 'a',
          onChanged: (_) {},
        ),
      );
      // The segment the focus is in (by its key).
      Key? focused() {
        Key? found;
        FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
          final k = e.widget.key;
          if (k is ValueKey && '${k.value}'.startsWith('seg-')) {
            found = k;
            return false;
          }
          return true;
        });
        return found;
      }

      Focus.of(t.element(find.text('A'))).requestFocus();
      await t.pump();
      expect(focused(), const Key('seg-a'));
      await _key(t, LogicalKeyboardKey.keyJ);
      expect(focused(), const Key('seg-b'));
      await _key(t, LogicalKeyboardKey.keyJ);
      expect(focused(), const Key('seg-a'));
    });

    // The key of the menu row the focus is in.
    Key? row() => FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<FItem>()
        ?.key;

    for (final vim in [true, false]) {
      testWidgets('a popover menu: j/k only with Vim on ($vim), arrows once', (
        t,
      ) async {
        await _pump(
          t,
          KeyPopoverMenu(
            menuBuilder: (ctx, c, _) => [
              FItemGroup(
                children: [
                  for (final n in ['a', 'b', 'c'])
                    FItem(key: Key('m-$n'), title: Text(n), onPress: () {}),
                ],
              ),
            ],
            builder: (ctx, c, _) => FButton(
              key: const Key('m-open'),
              onPress: c.toggle,
              child: const Text('Open'),
            ),
          ),
          vim: vim,
        );
        await t.tap(_k('m-open'));
        await t.pumpAndSettle();
        Focus.of(t.element(find.text('a'))).requestFocus();
        await t.pump();
        await _key(t, LogicalKeyboardKey.keyJ);
        expect(row(), vim ? const Key('m-b') : const Key('m-a'));
        await _key(t, LogicalKeyboardKey.arrowDown);
        expect(row(), vim ? const Key('m-c') : const Key('m-b'));
        await _key(t, LogicalKeyboardKey.keyK);
        expect(row(), const Key('m-b'));
      });

      testWidgets('a menu sheet: j/k only with Vim on ($vim), arrows once', (
        t,
      ) async {
        await _sheet(t, vim: vim);
        await _key(t, LogicalKeyboardKey.keyJ);
        expect(row(), vim ? const Key('s-a') : null);
        await _key(t, LogicalKeyboardKey.arrowDown);
        // One step: the first row (Vim off: none yet, Down is forui's).
        expect(row(), isNot(const Key('s-c')));
        if (vim) {
          expect(row(), const Key('s-b'));
          await _key(t, LogicalKeyboardKey.keyK);
          expect(row(), const Key('s-a'));
        }
      });
    }

    testWidgets('a menu sheet: a submenu swap starts j on its first row', (
      t,
    ) async {
      await _sheet(t, vim: true);
      await t.tap(_k('s-sub'));
      await t.pumpAndSettle();
      expect(_k('menu-back'), findsOneWidget);
      await _key(t, LogicalKeyboardKey.keyJ);
      expect(row(), const Key('menu-back'));
      await _key(t, LogicalKeyboardKey.keyJ);
      expect(row(), const Key('s-x'));
    });
  });
}

/// Opens a menu sheet of rows a, b and a submenu (x) and settles.
Future<void> _sheet(WidgetTester t, {required bool vim}) async {
  t.view.physicalSize = const Size(600, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    FTheme(
      data: buildTheme(Brightness.light, touch: false),
      child: VimKeysScope(
        vim: vim,
        child: WidgetsApp(
          color: const Color(0xFF000000),
          pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
            settings: settings,
            pageBuilder: (c, _, _) => builder(c),
          ),
          home: const _SheetHost(),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  await t.tap(_k('open-sheet'));
  await t.pumpAndSettle();
}

class _SheetHost extends StatefulWidget {
  const _SheetHost();
  @override
  State<_SheetHost> createState() => _SheetHostState();
}

class _SheetHostState extends State<_SheetHost> with TickerProviderStateMixin {
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topLeft,
    child: GestureDetector(
      key: const Key('open-sheet'),
      behavior: HitTestBehavior.opaque,
      onTap: () => showMenuSheet(
        context,
        this,
        (ctx, c) => [
          FItemGroup(
            children: menuRows(ctx, c, [
              NoteMenuItem(
                'a',
                FLucideIcons.pencil,
                () {},
                key: const Key('s-a'),
              ),
              NoteMenuItem(
                'b',
                FLucideIcons.pencil,
                () {},
                key: const Key('s-b'),
              ),
              NoteMenuItem(
                'sub',
                FLucideIcons.pencil,
                () {},
                key: const Key('s-sub'),
                children: [
                  NoteMenuItem(
                    'x',
                    FLucideIcons.pencil,
                    () {},
                    key: const Key('s-x'),
                  ),
                ],
              ),
            ]),
          ),
        ],
      ),
      child: const SizedBox(width: 40, height: 40),
    ),
  );
}
