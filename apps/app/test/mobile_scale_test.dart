import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

// The phone at a larger text size: the screens a phone user lands on lay out
// without a render overflow (an overflow is a test failure). flutter_test's
// font is a full em wide, so 1.5x overflows here where a real font does not.
void main() {
  for (final scale in [1.0, 1.3]) {
    testWidgets('phone screens lay out at text scale $scale', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearAllTestValues);
      final s = await pumpTasksApp(
        t,
        size: const Size(360, 780),
        notes: [
          Note(uid: 'a', summary: 'Alpha note with a rather long title'),
          buildInboxNote(
            uid: 'i1',
            title: 'Look at Alpha, a rather long request title',
            body: 'Please look at this soon.',
            recipient: 'tm',
            from: 'claude',
            reason: InboxReason.notify,
            targetUid: 'a',
            now: DateTime.now().toUtc(),
          ),
        ],
        tasks: [mkTask('k', days: 0)],
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      // The side menu with its strip and panel.
      await t.tap(_k('menu'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      // The Inbox page, then an item on its page.
      await t.tap(_k('rail-home'));
      await t.pumpAndSettle();
      await t.tap(_k('mywork-tab-inbox'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.tap(_k('inbox-item-i1'));
      await t.pumpAndSettle();
      expect(_k('inbox-detail-page'), findsOneWidget);
      expect(t.takeException(), isNull);
      s.showHome();
      await t.pump(const Duration(seconds: 1));
    });
  }
}
