import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/key_nav.dart';
import 'package:davdart_app/ui/board_layout.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Task _done(int i, {String? status}) => Task(
  uid: 'd$i',
  summary: 'Done $i',
  status: status ?? 'COMPLETED',
  lastModified: DateTime.utc(2026, 1, 1).add(Duration(days: i)),
);

void main() {
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() => LocalZone.use(null));

  group('backlog column only when used', () {
    testWidgets('a hidden backlog is still reachable by the status menu', (
      t,
    ) async {
      final s = await pumpHomeApp(t, tasks: [mkTask('a')]);
      await s.setTaskStatus('a', 'backlog');
      expect(s.taskById('a')!.boardStatus, 'backlog');
    });
  });

  group('done cap', () {
    test('boardCapped orders newest first and cuts at the cap', () {
      final items = [for (var i = 0; i < 14; i++) _done(i)];
      final cut = boardCapped('done', items, (x) => x.lastModified);
      expect(cut.length, boardDoneCap);
      expect(cut.first.uid, 'd13');
      expect(cut.last.uid, 'd4');
      expect(
        boardCapped('done', items, (x) => x.lastModified, showAll: true).length,
        14,
      );
      expect(boardCapped('todo', items, (x) => x.lastModified).length, 14);
    });
  });

  group('task card priority and due', () {});

  group('show all follow-ups', () {
    testWidgets('keyboard rows follow Show all and Show fewer', (t) async {
      final s = await pumpHomeApp(
        t,
        size: const Size(1280, 2400),
        notes: [
          for (var i = 0; i < 13; i++)
            Note(
              uid: 'n$i',
              summary: 'Note $i',
              categories: [cardTag, 'status-done'],
              lastModified: DateTime.utc(2026, 1, 1).add(Duration(days: i)),
            ),
        ],
      );
      int rows() => s.nav
          .rowsOf(KeyNav.homeList)
          .where((e) => e.id.startsWith('card-'))
          .length;
      expect(rows(), boardDoneCap);
      await t.tap(_k('board-done-show-all'));
      await t.pumpAndSettle();
      expect(rows(), 13);
      await t.tap(_k('board-done-show-fewer'));
      await t.pumpAndSettle();
      expect(rows(), boardDoneCap);
      expect(_k('board-done-show-all'), findsOneWidget);
    });

    test('a Space change clears Show all', () async {
      final prefs = MemoryStorage();
      final c = catalogWithPlanning(prefs, planningSeed: SeedNotes(const []));
      final s = AppState(c.sourceFor(c.current!), prefs: prefs, catalog: c);
      await s.load();
      s.nav.boardOpen[boardDoneAllKey] = true;
      await s.createSpace('Inbox');
      expect(s.nav.boardOpen.containsKey(boardDoneAllKey), isFalse);
    });
  });

  group('home column toggle', () {
    testWidgets('note board hides columns', (t) async {
      final s = await pumpHomeApp(
        t,
        notes: [
          Note(
            uid: 'n1',
            summary: 'One',
            categories: [cardTag, 'status-todo', 'red'],
          ),
          Note(
            uid: 'n2',
            summary: 'Two',
            categories: [cardTag, 'status-doing', 'blue'],
          ),
        ],
      );
      expect([for (final c in s.homeColumns()) c.$1], ['todo', 'doing']);
      s.toggleHomeCol('todo');
      expect([for (final c in s.homeColumns()) c.$1], ['doing']);
    });

    testWidgets('hidden columns survive a rebuilt state', (t) async {
      final prefs = MemoryStorage();
      final s = await pumpHomeApp(
        t,
        prefs: prefs,
        tasks: [
          mkTask('a', tags: ['red']),
        ],
      );
      s.toggleHomeCol('doing');
      final s2 = await pumpHomeApp(
        t,
        prefs: prefs,
        tasks: [
          mkTask('a', tags: ['red']),
        ],
      );
      expect(s2.homeHiddenCols(), {'doing'});
    });
  });

  group('unified board', () {
    // The saved-view board can no longer be opened from the UI (Views were
    // removed), so the shared card popover is checked on the unified board.
    testWidgets('a card has the shared properties popover', (t) async {
      final s = await pumpHomeApp(
        t,
        notes: [
          Note(
            uid: 'n1',
            summary: 'One',
            description: 'status: todo\n\nbody',
            categories: [cardTag, 'status-todo'],
          ),
        ],
      );
      s.setView(ViewMode.board);
      await t.pumpAndSettle();
      expect(_k('card-more-n1'), findsOneWidget);
      await t.tap(_k('card-more-n1'));
      await t.pumpAndSettle();
      await t.tap(_k('property-option-card-priority-high'));
      await t.pumpAndSettle();
      expect(PlanItem.fromNote(s.tree.find('n1')!.note).priorityWord, 'high');
      await t.tap(_k('card-more-n1'));
      await t.pumpAndSettle();
      await t.tap(_k('property-option-card-status-doing'));
      await t.pumpAndSettle();
      expect(PlanItem.fromNote(s.tree.find('n1')!.note).status, 'doing');
    });

    testWidgets('phone: the card editor is a full-width sheet on screen', (
      t,
    ) async {
      final s = await pumpHomeApp(
        t,
        notes: [
          Note(
            uid: 'n1',
            summary: 'One',
            description: 'status: todo\n\nbody',
            categories: [cardTag, 'status-todo'],
          ),
        ],
        size: const Size(360, 780),
      );
      s.setView(ViewMode.board);
      await t.pumpAndSettle();
      if (_k('card-more-n1').evaluate().isEmpty) {
        await t.tap(_k('board-acc-todo-toggle'));
        await t.pumpAndSettle();
      }
      await t.tap(_k('card-more-n1'));
      await t.pumpAndSettle();
      final sheet = _k('card-properties-sheet');
      expect(sheet, findsOneWidget);
      final r = t.getRect(sheet);
      expect(r.left, greaterThanOrEqualTo(0));
      expect(r.right, lessThanOrEqualTo(360));
      expect(r.width, greaterThanOrEqualTo(360 - 32));
      expect(r.top, greaterThanOrEqualTo(0));
      expect(r.bottom, lessThanOrEqualTo(780));
      expect(find.text('Unassigned'), findsOneWidget);
      final label = t.getRect(find.text('Unassigned'));
      expect(label.left, greaterThanOrEqualTo(0));
      expect(label.right, lessThanOrEqualTo(360));
      await t.tap(_k('property-option-card-priority-high'));
      await t.pumpAndSettle();
      expect(PlanItem.fromNote(s.tree.find('n1')!.note).priorityWord, 'high');
      expect(sheet, findsNothing);
    });
  });
}
