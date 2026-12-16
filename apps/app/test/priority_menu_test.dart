import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/tab_state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'tasks_helper.dart';

const _phone = Size(390, 844);

Finder _k(String k) => find.byKey(Key(k));

/// The check that marks the current choice of a submenu.
Finder _marked(String k) =>
    find.descendant(of: _k(k), matching: find.byIcon(FLucideIcons.check));

Note _note(String uid, String title, {String? priority}) => Note(
  uid: uid,
  summary: title,
  description: [
    if (priority != null) 'priority: $priority',
    'status: todo',
    '',
    'body',
  ].join('\n'),
  categories: [cardTag, 'status-todo'],
  lastModified: DateTime.utc(2026, 1, 1),
);

String? _word(AppState s, String uid) =>
    PlanItem.fromNote(s.tree.find(uid)!.note).priorityWord;

void main() {
  group('context menu', () {});

  group('phone menu sheet', () {
    testWidgets('drill-in rows set, clear and mark the priority', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final s = await pumpHomeApp(
        t,
        notes: [_note('n', 'Alpha', priority: 'high')],
        tasks: [mkTask('k1', summary: 'Pay rent', priority: 1)],
        size: _phone,
      );
      s.openTaskTab('k1');
      await t.pumpAndSettle();
      await t.tap(_k('item-more'));
      await t.pumpAndSettle();
      await t.tap(_k('menu-priority'));
      await t.pumpAndSettle();
      expect(_marked('menu-priority-high'), findsOneWidget);
      await t.tap(_k('menu-priority-low'));
      await t.pumpAndSettle();
      expect(_k('menu-sheet'), findsNothing);
      expect(s.taskById('k1')!.priority, 9);
      await t.pump(const Duration(seconds: 6)); // the undo toast leaves
      await t.pumpAndSettle();
      await t.tap(_k('item-more'));
      await t.pumpAndSettle();
      await t.tap(_k('menu-priority'));
      await t.pumpAndSettle();
      expect(_marked('menu-priority-low'), findsOneWidget);
      await t.tap(_k('menu-priority-none'));
      await t.pumpAndSettle();
      expect(s.taskById('k1')!.priority, isNull);
      // The same sheet on a note, after the task tab is gone.
      await t.runAsync(() => s.closeTab(const DocTab.task('k1')));
      await t.pumpAndSettle();
      await s.openNote('n');
      await t.pumpAndSettle();
      await t.tap(_k('item-more'));
      await t.pumpAndSettle();
      await t.tap(_k('menu-priority'));
      await t.pumpAndSettle();
      expect(_marked('menu-priority-high'), findsOneWidget);
      await t.tap(_k('menu-priority-medium'));
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 6)); // the undo toast leaves
      await t.pumpAndSettle();
      expect(_word(s, 'n'), 'medium');
      await t.tap(_k('item-more'));
      await t.pumpAndSettle();
      await t.tap(_k('menu-priority'));
      await t.pumpAndSettle();
      await t.tap(_k('menu-priority-none'));
      await t.pumpAndSettle();
      expect(_word(s, 'n'), isNull);
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      await t.tap(_k('item-more'));
      await t.pumpAndSettle();
      await t.tap(_k('menu-priority'));
      await t.pumpAndSettle();
      expect(_marked('menu-priority-none'), findsOneWidget);
    });
  });
}
