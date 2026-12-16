import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/app_action.dart';
import 'package:davdart_app/state/key_nav.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/app_actions.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

const _ms = Duration(milliseconds: 50);

Future<void> _press(WidgetTester t, LogicalKeyboardKey k) async {
  await t.sendKeyEvent(k);
  await t.pump(_ms);
}

Future<void> _shiftTap(WidgetTester t, Finder f) async {
  await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await t.tap(f);
  await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await t.pumpAndSettle();
}

/// The Tasks page, whose rows can be picked like any list row.
Future<AppState> _tasks(WidgetTester t, {Size? size}) async {
  final s = await pumpTasksApp(
    t,
    size: size ?? const Size(1280, 900),
    tasks: [mkTask('a'), mkTask('b'), mkTask('c')],
  );
  await s.activateTab(null);
  s.showWorkspacePage(WorkspacePage.tasks);
  await t.pumpAndSettle();
  return s;
}

String _count(WidgetTester t) => t.widget<Text>(_k('bulk-count')).data!;

void main() {
  setUp(() {
    workspaceListPages = true;
    projectCalendarTab = true;
  });
  tearDown(() {
    workspaceListPages = false;
    projectCalendarTab = false;
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  group('mouse', () {
    testWidgets('Shift-click picks a task row and shows the bar', (t) async {
      final s = await _tasks(t);
      expect(_k('bulk-count'), findsNothing);
      await _shiftTap(t, _k('wt-row-a'));
      expect(s.selectedUids, ['a']);
      expect(s.peekUid, isNull, reason: 'a pick does not open the task');
      expect(_count(t), '1 selected');
      // A plain click now picks, a second click drops.
      await t.tap(_k('wt-row-b'));
      await t.pumpAndSettle();
      expect(_count(t), '2 selected');
      await t.tap(_k('wt-row-b'));
      await t.pumpAndSettle();
      expect(_count(t), '1 selected');
      await t.tap(_k('bulk-clear'));
      await t.pumpAndSettle();
      expect(s.selecting, isFalse);
      expect(_k('bulk-count'), findsNothing);
    });

    testWidgets('Ctrl-click while picking opens in the other pane', (t) async {
      final s = await _tasks(t);
      // Opening into the peek leaves the panel (and the picks) in place.
      s.setOpenMode(OpenMode.main);
      await t.pumpAndSettle();
      await _shiftTap(t, _k('wt-row-a'));
      expect(s.selectedUids, ['a']);
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.tap(_k('wt-row-b'));
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await t.pumpAndSettle();
      expect(s.selectedUids, ['a'], reason: 'the click did not pick b');
      expect(s.peekUid, 'b', reason: 'the main setting opens it in the peek');
    });

    testWidgets('the context menu has Select', (t) async {
      final s = await _tasks(t);
      await t.tap(_k('wt-more-a'));
      await t.pumpAndSettle();
      await t.tap(_k('menu-select'));
      await t.pumpAndSettle();
      expect(s.selectedUids, ['a']);
    });

    testWidgets('Status from the bar sets all, one Undo toast restores', (
      t,
    ) async {
      final s = await _tasks(t);
      s.selectAll(['a', 'b']);
      await t.pumpAndSettle();
      await t.tap(_k('bulk-status'));
      await t.pumpAndSettle();
      await t.tap(_k('property-option-bulk-status-doing'));
      await t.pumpAndSettle();
      expect(s.taskById('a')!.boardStatus, 'doing');
      expect(s.taskById('b')!.boardStatus, 'doing');
      expect(s.taskById('c')!.boardStatus, 'todo');
      expect(s.selecting, isFalse);
      expect(_k('board-undo'), findsOneWidget);
      await t.tap(_k('board-undo'));
      await t.pumpAndSettle();
      expect(s.taskById('a')!.boardStatus, 'todo');
      expect(s.taskById('b')!.boardStatus, 'todo');
    });

    testWidgets('Priority and Assign from the bar', (t) async {
      final s = await _tasks(t);
      s.selectAll(['a', 'b']);
      await t.pumpAndSettle();
      await t.tap(_k('bulk-priority'));
      await t.pumpAndSettle();
      await t.tap(_k('property-option-bulk-priority-high'));
      await t.pumpAndSettle();
      expect(s.taskById('a')!.priority, 1);
      expect(s.taskById('b')!.priority, 1);
      s.selectAll(['a', 'c']);
      await t.pumpAndSettle();
      await t.tap(_k('bulk-assign'));
      await t.pumpAndSettle();
      await t.tap(_k('property-option-bulk-assignee-${s.meName}'));
      await t.pumpAndSettle();
      expect(s.assigneeOfItem(s.taskById('a')!), s.meName);
      expect(s.assigneeOfItem(s.taskById('c')!), s.meName);
      expect(s.assigneeOfItem(s.taskById('b')!), isNull);
    });

    testWidgets('Move opens the shared parent picker', (t) async {
      final s = await _tasks(t);
      s.selectAll(['a']);
      await t.pumpAndSettle();
      await t.tap(_k('bulk-move'));
      await t.pumpAndSettle();
      expect(find.textContaining('Move to project'), findsWidgets);
      expect(find.textContaining('1 selected'), findsWidgets);
    });

    testWidgets('Move leaves out the picked items and what is under them', (
      t,
    ) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          Note(uid: 'n', summary: 'Alpha'),
          Note(uid: 'kid', summary: 'Beta child', parentUid: 'n'),
          Note(uid: 'other', summary: 'Gamma'),
        ],
        tasks: [mkTask('a'), mkTask('b')],
      );
      s.setSection(Section.tasks);
      await t.pumpAndSettle();
      s.selectAll(['n', 'a']);
      await t.pumpAndSettle();
      await t.tap(_k('bulk-move'));
      await t.pumpAndSettle();
      await t.enterText(_k('property-parent-bulk-move-search'), 'alpha');
      await t.pumpAndSettle();
      expect(
        _k('property-parent-bulk-move-n'),
        findsNothing,
        reason: 'a picked item is not its own destination',
      );
      await t.enterText(_k('property-parent-bulk-move-search'), 'beta');
      await t.pumpAndSettle();
      expect(
        _k('property-parent-bulk-move-kid'),
        findsNothing,
        reason: 'nor is anything under one',
      );
      await t.enterText(_k('property-parent-bulk-move-search'), 'gamma');
      await t.pumpAndSettle();
      expect(_k('property-parent-bulk-move-other'), findsOneWidget);
    });

    testWidgets('Delete asks first; Undo brings the tasks back', (t) async {
      final s = await _tasks(t);
      s.selectAll(['a', 'b']);
      await t.pumpAndSettle();
      await t.tap(_k('bulk-delete'));
      await t.pumpAndSettle();
      expect(find.text('Delete 2 items?'), findsOneWidget);
      expect(s.taskById('a'), isNotNull);
      await t.tap(_k('bulk-delete-confirm'));
      await t.pumpAndSettle();
      expect(s.taskById('a'), isNull);
      expect(s.taskById('b'), isNull);
      await t.tap(_k('board-undo'));
      await t.pumpAndSettle();
      expect(s.taskById('a'), isNotNull);
      expect(s.taskById('b'), isNotNull);
    });

    testWidgets('a read-only Space has no bar actions', (t) async {
      final s = await pumpTasksApp(t, tasks: [mkTask('a')], readOnly: true);
      await s.activateTab(null);
      s.showWorkspacePage(WorkspacePage.tasks);
      await t.pumpAndSettle();
      await _shiftTap(t, _k('wt-row-a'));
      expect(s.selecting, isFalse);
      expect(_k('bulk-count'), findsNothing);
    });
  });

  group('keyboard', () {
    testWidgets('v picks the cursor row, x picks more, Esc clears', (t) async {
      final s = await _tasks(t);
      s.nav.focusArea(NavArea.main, list: KeyNav.homeList);
      await t.pump();
      await _press(t, LogicalKeyboardKey.keyJ);
      final first = s.nav.cursorEntry(KeyNav.homeList)!.uid!;
      await _press(t, LogicalKeyboardKey.keyV);
      expect(s.selectedUids, [first]);
      await _press(t, LogicalKeyboardKey.keyJ);
      final second = s.nav.cursorEntry(KeyNav.homeList)!.uid!;
      expect(second, isNot(first));
      // While picking, x picks the row instead of completing the task.
      await _press(t, LogicalKeyboardKey.keyX);
      expect(s.selectedUids, [first, second]);
      expect(s.taskById(second)!.isClosed, isFalse);
      await _press(t, LogicalKeyboardKey.keyX);
      expect(s.selectedUids, [first]);
      await _press(t, LogicalKeyboardKey.escape);
      expect(s.selecting, isFalse);
      await t.pumpAndSettle();
      // Outside selection mode x completes again.
      await _press(t, LogicalKeyboardKey.keyX);
      expect(s.taskById(second)!.isClosed, isTrue);
    });

    testWidgets('palette actions: Select all in view, Clear selection', (
      t,
    ) async {
      final s = await _tasks(t);
      AppAction a(String id) => buildActions(s).firstWhere((e) => e.id == id);
      expect(a('select.all').enabled(s), isTrue);
      expect(a('select.clear').enabled(s), isFalse);
      a('select.all').run(ActionContext(s, t.element(_k('ws-page-tasks'))));
      await t.pumpAndSettle();
      expect(s.selectedUids.toSet(), {'a', 'b', 'c'});
      expect(_count(t), '3 selected');
      expect(a('select.clear').enabled(s), isTrue);
      a('select.clear').run(ActionContext(s, t.element(_k('ws-page-tasks'))));
      await t.pumpAndSettle();
      expect(s.selecting, isFalse);
    });
  });

  group('board', () {
    testWidgets('Shift-click picks a board card, the bar acts on it', (
      t,
    ) async {
      final s = await pumpHomeApp(
        t,
        tasks: [
          mkTask('a', status: 'NEEDS-ACTION'),
          mkTask('b', status: 'NEEDS-ACTION'),
        ],
      );
      expect(_k('task-card-a'), findsOneWidget);
      await _shiftTap(t, _k('task-card-a'));
      expect(s.selectedUids, ['a']);
      expect(_k('select-a'), findsOneWidget);
      expect(_k('select-b'), findsOneWidget);
      await t.tap(_k('task-card-b'));
      await t.pumpAndSettle();
      expect(_count(t), '2 selected');
      // Select all in view picks every card of the board.
      s.clearSelection();
      buildActions(s)
          .firstWhere((e) => e.id == 'select.all')
          .run(ActionContext(s, t.element(_k('task-card-a'))));
      await t.pumpAndSettle();
      expect(s.selectedUids.toSet(), {'a', 'b'});
      await t.tap(_k('bulk-status'));
      await t.pumpAndSettle();
      await t.tap(_k('property-option-bulk-status-doing'));
      await t.pumpAndSettle();
      expect(s.taskById('a')!.boardStatus, 'doing');
      expect(s.taskById('b')!.boardStatus, 'doing');
    });
  });

  group('phone', () {
    testWidgets('a long press on a board card enters selection mode', (
      t,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final s = await pumpHomeApp(
        t,
        size: const Size(390, 844),
        tasks: [mkTask('a'), mkTask('b')],
      );
      if (_k('task-card-a').evaluate().isEmpty) {
        await t.tap(_k('board-acc-todo-toggle'));
        await t.pumpAndSettle();
      }
      await t.longPress(_k('task-card-a'));
      await t.pumpAndSettle();
      expect(_k('menu-sheet'), findsNothing);
      expect(s.selectedUids, ['a']);
      expect(_count(t), '1 selected');
      for (final id in ['status', 'priority', 'assign', 'move', 'delete']) {
        expect(_k('bulk-$id'), findsOneWidget);
      }
      expect(t.takeException(), isNull);
      // Tapping a card now picks it; the bar sits at the top, in the window.
      await t.tap(_k('task-card-b'));
      await t.pumpAndSettle();
      expect(_count(t), '2 selected');
      expect(t.getTopLeft(_k('bulk-clear')).dy, lessThan(120));
      expect(t.getTopRight(_k('bulk-delete')).dx, lessThanOrEqualTo(390));
    });

    testWidgets('a long press on a task row enters selection mode', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final s = await pumpTasksApp(
        t,
        size: const Size(390, 844),
        tasks: [mkTask('a'), mkTask('b')],
      );
      await s.activateTab(null);
      s.showWorkspacePage(WorkspacePage.tasks);
      await t.pumpAndSettle();
      expect(_k('wt-row-a'), findsOneWidget);
      await t.longPress(_k('wt-row-a'));
      await t.pumpAndSettle();
      expect(s.selectedUids, ['a']);
    });
  });

  group('layout', () {
    testWidgets('the bar starts where the tasks list starts on a wide pane', (
      t,
    ) async {
      final s = await _tasks(t);
      s.selectAll(['a']);
      await t.pumpAndSettle();
      // The bar floats over the page's content (beside the docked panel), at
      // the page's own inset.
      expect(t.getTopLeft(_k('bulk-bar')).dx, t.getTopLeft(_k('wt-search')).dx);
      expect(t.getTopRight(_k('bulk-bar')).dx, lessThan(1280));
    });

    testWidgets('the bar starts where the board starts on a phone', (t) async {
      final s = await pumpHomeApp(
        t,
        size: const Size(360, 800),
        tasks: [mkTask('a', status: 'NEEDS-ACTION')],
      );
      if (_k('task-card-a').evaluate().isEmpty) {
        await t.tap(_k('board-acc-todo-toggle'));
        await t.pumpAndSettle();
      }
      s.selectAll(['a']);
      await t.pumpAndSettle();
      expect(
        t.getTopLeft(_k('bulk-bar')).dx,
        t.getTopLeft(_k('task-card-a')).dx,
      );
      // Still clear of the bar and the add button under it.
      expect(
        t.getBottomLeft(_k('bulk-bar')).dy,
        lessThan(t.getTopLeft(_k('mobile-bar')).dy),
      );
    });
  });

  group('clearing', () {
    test('a Space switch clears the selection', () async {
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage);
      final other = c.add('Other');
      final first = c.current!;
      final s = AppState(c.sourceFor(first), prefs: storage, catalog: c);
      await s.load();
      s.bulk.addAll(['x']);
      await s.switchSpace(other.id);
      expect(s.selecting, isFalse);
    });
  });
}
