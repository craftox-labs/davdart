import 'package:davdart_app/state/nav_history.dart';
import 'package:davdart_app/state/tab_state.dart';
import 'package:flutter/widgets.dart';
import 'package:davdart/davdart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

const _a = DocTab.task('a');
const _b = DocTab.task('b');
const _c = DocTab.note('c');

Finder _k(String k) => find.byKey(Key(k));

void main() {
  group('NavHistory', () {
    test('push and pop come back newest first', () {
      final h = NavHistory()..push(_a);
      h.push(_b);
      expect(h.pop((_) => true), _b);
      expect(h.pop((_) => true), _a);
      expect(h.pop((_) => true), isNull);
    });

    test('the same page twice in a row is kept once', () {
      final h = NavHistory()
        ..push(_a)
        ..push(_a);
      expect(h.entries, [_a]);
    });

    test('pop skips pages that are gone', () {
      final h = NavHistory()
        ..push(_a)
        ..push(_b)
        ..push(_c);
      expect(h.pop((t) => t == _a), _a);
      expect(h.isEmpty, isTrue);
    });

    test('prune, remove and clear', () {
      final h = NavHistory()
        ..push(_a)
        ..push(_b)
        ..push(_c);
      h.prune((t) => t != _b);
      expect(h.entries, [_a, _c]);
      h.remove(_a);
      expect(h.entries, [_c]);
      h.clear();
      expect(h.isEmpty, isTrue);
    });

    test('the limit drops the oldest', () {
      final h = NavHistory(limit: 2)
        ..push(_a)
        ..push(_b)
        ..push(_c);
      expect(h.entries, [_b, _c]);
    });
  });

  group('phone Back', () {
    const size = Size(360, 640);
    final notes = [Note(uid: 'plans', summary: 'Plans')];
    final tasks = [
      mkTask('kid', summary: 'Kid', parent: 'plans'),
      mkTask('other', summary: 'Other'),
    ];

    testWidgets('opening the parent from a sub-task shows Back to it', (
      t,
    ) async {
      final s = await pumpTasksApp(t, notes: notes, tasks: tasks, size: size);
      await s.openTask('kid');
      await t.pumpAndSettle();
      expect(_k('nav-back'), findsNothing);
      await s.openParentOf('kid');
      await t.pumpAndSettle();
      expect(s.activeTab, const DocTab.note('plans'));
      expect(_k('nav-back'), findsOneWidget);
      await t.tap(_k('nav-back'));
      await t.pumpAndSettle();
      expect(s.activeTab, const DocTab.task('kid'));
      expect(_k('nav-back'), findsNothing);
    });

    testWidgets('the system back pops the stack before leaving the tab', (
      t,
    ) async {
      final s = await pumpTasksApp(t, notes: notes, tasks: tasks, size: size);
      await s.openTask('kid');
      await s.openParentOf('kid');
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(s.activeTab, const DocTab.task('kid'));
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(s.activeTab, isNull);
    });

    testWidgets('a deleted page is skipped', (t) async {
      final s = await pumpTasksApp(t, notes: notes, tasks: tasks, size: size);
      await s.openTask('kid');
      await s.openParentOf('kid');
      await t.pumpAndSettle();
      await t.runAsync(() => s.deleteTask('kid'));
      await t.pumpAndSettle();
      expect(s.canNavBack, isFalse);
      expect(_k('nav-back'), findsNothing);
    });

    testWidgets('switching tab clears the stack', (t) async {
      final s = await pumpTasksApp(t, notes: notes, tasks: tasks, size: size);
      await s.openTask('kid');
      await s.openParentOf('kid');
      await t.pumpAndSettle();
      expect(s.canNavBack, isTrue);
      await s.activateTab(null);
      await t.pumpAndSettle();
      expect(s.canNavBack, isFalse);
    });

    testWidgets('a project opened from the menu starts fresh', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          Note(
            uid: 'root',
            summary: 'Projects',
            categories: [folderTag, projectsTag],
          ),
          Note(
            uid: 'proj',
            summary: 'Proj',
            parentUid: 'root',
            categories: [folderTag],
          ),
          ...notes,
        ],
        tasks: tasks,
        size: size,
      );
      await s.openTask('kid');
      await s.openParentOf('kid');
      expect(s.canNavBack, isTrue);
      s.chromeOpen = true;
      s.openProjectTab('proj');
      s.chromeOpen = false;
      await t.pumpAndSettle();
      expect(s.canNavBack, isFalse);
    });

    testWidgets('Back hides once Home is shown or the page is the entry', (
      t,
    ) async {
      final s = await pumpTasksApp(t, notes: notes, tasks: tasks, size: size);
      await s.openTask('kid');
      await s.openTask('other');
      await t.pumpAndSettle();
      expect(s.canNavBack, isTrue);
      await s.closeTab(const DocTab.task('other'));
      await t.pumpAndSettle();
      // The next page is the entry itself: no Back left to press.
      expect(s.canNavBack, isFalse);
      s.showHome();
      expect(s.canNavBack, isFalse);
      expect(_k('nav-back'), findsNothing);
    });
  });
}
