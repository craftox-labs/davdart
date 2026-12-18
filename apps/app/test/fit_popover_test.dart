import 'dart:async';

import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/fit_popover.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'package:davdart_app/ui/theme.dart';

void main() {
  testWidgets(
    'a popover at the right edge keeps its margin and clears its button',
    (t) async {
      const size = Size(600, 700);
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final c = FPopoverController(vsync: const TestVSync());
      addTearDown(c.dispose);
      await t.pumpWidget(
        FTheme(
          data: buildTheme(
            Brightness.light,
            touch: false,
            tokens: Tokens.light,
          ),
          child: TokensScope(
            tokens: Tokens.light,
            child: MediaQuery(
              data: const MediaQueryData(size: size),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Navigator(
                  onGenerateRoute: (_) => PageRouteBuilder<void>(
                    pageBuilder: (_, _, _) => Stack(
                      children: [
                        Positioned(
                          right: 0,
                          top: 100,
                          child: FitPopover(
                            control: FPopoverControl.managed(controller: c),
                            align: -1,
                            minWidth: 280,
                            maxWidth: 280,
                            popoverBuilder: (_, _) => const SizedBox(
                              key: Key('pop'),
                              width: 280,
                              height: 100,
                            ),
                            builder: (_, _, child) => child!,
                            child: const SizedBox(
                              key: Key('btn'),
                              width: 60,
                              height: 30,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      unawaited(c.show());
      await t.pumpAndSettle();
      final m = Tokens.light.property.menuMargin;
      final pop = t.getRect(find.byKey(const Key('pop')));
      final btn = t.getRect(find.byKey(const Key('btn')));
      expect(pop.right, lessThanOrEqualTo(size.width - m));
      expect(pop.left, greaterThanOrEqualTo(m));
      expect(pop.overlaps(btn), isFalse);
    },
  );
}
