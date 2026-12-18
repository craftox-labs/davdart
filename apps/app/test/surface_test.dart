import 'package:davdart_app/ui/surface.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

Future<Color?> _fill(WidgetTester t, Size size, TargetPlatform p) async {
  debugDefaultTargetPlatformOverride = p;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    FTheme(
      data: buildTheme(Brightness.light, touch: size.width < 880),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(size: size),
          child: const Surface(hovered: true, child: SizedBox(height: 10)),
        ),
      ),
    ),
  );
  final box = t.widget<DecoratedBox>(
    find.descendant(
      of: find.byType(Surface),
      matching: find.byType(DecoratedBox),
    ),
  );
  return (box.decoration as BoxDecoration).color;
}

void main() {
  testWidgets('hover tints with a mouse at any width, never on touch', (
    t,
  ) async {
    expect(
      await _fill(t, const Size(1280, 800), TargetPlatform.linux),
      isNotNull,
    );
    expect(
      await _fill(t, const Size(700, 800), TargetPlatform.linux),
      isNotNull,
    );
    expect(
      await _fill(t, const Size(360, 800), TargetPlatform.android),
      isNull,
    );
  });
}
