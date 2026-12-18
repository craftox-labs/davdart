import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

void main() {
  testWidgets('a filter popover keeps its margin from the window and its '
      'last row clears the footer', (t) async {
    const size = Size(1280, 360);
    final s = await pumpTasksApp(t, size: size, tasks: [mkTask('a')]);
    await s.activateTab(null);
    s.showWorkspacePage(WorkspacePage.tasks);
    await t.pumpAndSettle();
    await t.tap(_k('wt-filter'));
    await t.pumpAndSettle();
    final m = Tokens.light.property.menuMargin;
    final close = t.getRect(_k('wt-filter-close'));
    expect(close.bottom, lessThanOrEqualTo(size.height - m));
    // Scrolled to its end, the list's last row is above the footer.
    final menu = _k('wt-filter-menu');
    await t.drag(menu, const Offset(0, -2000));
    await t.pumpAndSettle();
    final last = find.descendant(of: menu, matching: find.byType(FItem)).last;
    expect(t.getRect(last).bottom, lessThanOrEqualTo(close.top));
    expect(
      t.getRect(menu).bottom,
      lessThanOrEqualTo(close.top),
      reason: 'the footer is outside the scroll area',
    );
    await t.pump(const Duration(seconds: 1));
  });
}
