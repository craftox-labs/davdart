import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Note _card(String uid) => Note(
  uid: uid,
  summary: 'Card $uid',
  description: 'status: doing\n\nx',
  categories: [cardTag, 'status-doing'],
);

void main() {
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() => LocalZone.use(null));

  testWidgets(
    'convert to card and back, with Undo; plain notes off the Board',
    (t) async {
      final s = await pumpHomeApp(
        t,
        notes: [Note(uid: 'n', summary: 'Idea')],
      );
      expect(s.homeItems, isEmpty);
      await s.convertNote('n', toCard: true);
      var n = s.tree.find('n')!.note;
      expect(isCard(n), isTrue);
      expect(PlanItem.fromNote(n).status, 'backlog');
      expect([for (final i in s.homeItems) i.uid], ['n']);
      // Cards are not in the Notes lists.
      expect([for (final x in s.filtered) x.uid], isNot(contains('n')));
      await s.undoBoard(s.pendingUndo!);
      n = s.tree.find('n')!.note;
      expect(isCard(n), isFalse);
      expect(PlanItem.fromNote(n).status, isNull);
      await s.convertNote('n', toCard: true);
      await s.convertNote('n', toCard: false);
      n = s.tree.find('n')!.note;
      expect(isCard(n), isFalse);
      expect(PlanItem.fromNote(n).status, isNull);
    },
  );

  testWidgets(
    'a card shows its linked task progress; tasks stay off the Board',
    (t) async {
      final s = await pumpHomeApp(
        t,
        notes: [_card('c')],
        tasks: [
          mkTask('a', parent: 'c', status: 'COMPLETED'),
          mkTask('b', parent: 'c'),
          mkTask('loose'),
        ],
      );
      expect(_k('card-progress-c'), findsOneWidget);
      expect(find.text('1/2'), findsOneWidget);
      expect([for (final i in s.homeItems) i.isTask], everyElement(isFalse));
      expect(find.text('loose'), findsNothing);
      expect(_k('board-add-doing'), findsOneWidget);
    },
  );

  testWidgets('a card page lists its tasks with an add field', (t) async {
    final s = await pumpHomeApp(
      t,
      notes: [_card('c')],
      tasks: [mkTask('a', parent: 'c', summary: 'Linked one')],
    );
    await s.openNote('c');
    await t.pumpAndSettle();
    expect(_k('child-tasks-c'), findsOneWidget);
    expect(find.text('Linked one'), findsWidgets);
  });

  testWidgets('status rules: a status makes a note a card; a card keeps one', (
    t,
  ) async {
    final s = await pumpHomeApp(
      t,
      notes: [Note(uid: 'n', summary: 'Idea')],
    );
    await s.setStatus('n', 'todo');
    expect(isCard(s.tree.find('n')!.note), isTrue);
    await s.undoBoard(s.pendingUndo!);
    expect(isCard(s.tree.find('n')!.note), isFalse);
    await s.setStatus('n', 'todo');
    await s.setStatus('n', null); // ignored on a card
    expect(PlanItem.fromNote(s.tree.find('n')!.note).status, 'todo');
    await s.convertNote('n', toCard: false);
    final n = s.tree.find('n')!.note;
    expect(PlanItem.fromNote(n).status, isNull);
    expect(cardMigrationCandidates([n]), isEmpty);
    // The Board's onBoard test is isCard: a status-only note is not a card.
    expect(s.homeItems, isEmpty);
  });
}
