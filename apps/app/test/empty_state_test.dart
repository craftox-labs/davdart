import 'package:davdart_app/ui/empty_state.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

Future<BuildContext> _pump(WidgetTester t, Size size) async {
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
          child: EmptyState(
            'Nothing here',
            actionLabel: 'New thing',
            actionKey: const Key('act'),
            onAction: () {},
          ),
        ),
      ),
    ),
  );
  return t.element(find.byType(EmptyState));
}

void main() {
  testWidgets('phone: body text and a touch-sized action', (t) async {
    final c = await _pump(t, const Size(360, 800));
    final tk = tokensOf(c);
    expect(
      t.widget<Text>(find.text('Nothing here')).style!.fontSize,
      tk.type.bodyStyle.fontSize,
    );
    expect(
      t.getSize(find.byKey(const Key('act'))).height,
      tk.sizes.touchTarget,
    );
  });

  testWidgets('desktop: the inline state keeps its small caption and button', (
    t,
  ) async {
    final c = await _pump(t, const Size(1280, 800));
    final tk = tokensOf(c);
    expect(
      t.widget<Text>(find.text('Nothing here')).style!.fontSize,
      tk.type.captionStyle.fontSize,
    );
    expect(
      t.getSize(find.byKey(const Key('act'))).height,
      lessThan(tk.sizes.touchTarget),
    );
  });
}
