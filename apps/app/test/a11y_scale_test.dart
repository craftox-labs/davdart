import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

void _noError(WidgetTester t) {
  final ex = t.takeException();
  expect(ex, isNull, reason: ex is FlutterError ? ex.toStringDeep() : '$ex');
}

void main() {
  testWidgets('side menu at text scale 1.5 does not overflow (360px)', (
    t,
  ) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(t.platformDispatcher.clearAllTestValues);
    await pumpTasksApp(
      t,
      size: const Size(360, 640),
      notes: [
        Note(uid: 'n', summary: 'Alpha', lastModified: DateTime.now().toUtc()),
      ],
    );
    await t.tap(_k('menu'));
    await t.pumpAndSettle();
    expect(_k('side-menu'), findsOneWidget);
    _noError(t);
    for (final s in ['settings']) {
      if (_k('rail-$s').evaluate().isEmpty) {
        await t.tap(_k('menu'));
        await t.pumpAndSettle();
      }
      await t.ensureVisible(_k('rail-$s'));
      await t.tap(_k('rail-$s'));
      await t.pumpAndSettle();
      _noError(t);
    }
  });

  testWidgets('phone top-bar Back is a 44dp box with a Back label', (t) async {
    final handle = t.ensureSemantics();
    final s = await pumpTasksApp(
      t,
      size: const Size(360, 640),
      notes: [Note(uid: 'plans', summary: 'Plans')],
      tasks: [mkTask('kid', summary: 'Kid', parent: 'plans')],
    );
    await s.openTask('kid');
    await t.pumpAndSettle();
    await s.openParentOf('kid');
    await t.pumpAndSettle();
    expect(_k('nav-back'), findsOneWidget);
    final r = t.getRect(_k('nav-back'));
    expect(r.width, greaterThanOrEqualTo(44));
    expect(r.height, greaterThanOrEqualTo(44));
    final label = find.descendant(
      of: _k('nav-back'),
      matching: find.bySemanticsLabel('Back'),
    );
    expect(label, findsOneWidget);
    final node = t.getSemantics(label);
    expect(node.label, 'Back');
    expect(node.flagsCollection.isButton, isTrue);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    handle.dispose();
  });
}
