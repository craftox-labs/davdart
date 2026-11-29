import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Future<List<InboxItem>> _inboxOf(AppState s, {bool closed = true}) async => [
  for (final n in await s.source.load())
    if (isInboxNote(n)) InboxItem.fromNote(n),
].where((i) => closed || !i.closed).toList();

String _value(WidgetTester t, String id) =>
    t.widget<Text>(_k('home-tile-$id-value')).data!;

void main() {
  group('isMine', () {
    testWidgets('unassigned and mine count, others do not', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          Note(
            uid: 'n1',
            summary: 'n1',
            extraLines: ['X-DAVDART-ASSIGNEE:claude'],
          ),
        ],
        tasks: [
          mkTask('free'),
          Task(
            uid: 'mine',
            summary: 'mine',
            extraLines: ['X-DAVDART-ASSIGNEE:tm'],
          ),
          Task(
            uid: 'theirs',
            summary: 'theirs',
            extraLines: ['X-DAVDART-ASSIGNEE:Claude'],
          ),
        ],
        events: [mkEvent('ev')],
      );
      expect(s.isMine(s.taskById('free')!), isTrue);
      expect(s.isMine(s.taskById('mine')!), isTrue);
      expect(s.isMine(s.taskById('theirs')!), isFalse);
      expect(s.isMine(s.tree.find('n1')!.note), isFalse);
      expect(s.isMine(s.events.first), isTrue);
      s.actorName = 'claude';
      expect(s.meName, 'claude');
      expect(s.isMine(s.taskById('theirs')!), isTrue);
      expect(s.isMine(s.taskById('mine')!), isFalse);
    });

    testWidgets('Home tiles and the Personal list drop what is for others', (
      t,
    ) async {
      final s = await pumpTasksApp(
        t,
        tasks: [mkTask('a', days: 1), mkTask('b', days: -2), mkTask('c')],
      );
      await s.activateTab(null);
      await t.pumpAndSettle();
      expect(_value(t, 'open'), '3');
      expect(_value(t, 'overdue'), '1');
      expect(s.taskInScope(s.taskById('b')!), isTrue);
      await t.runAsync(() => s.setAssignee('b', 'claude'));
      await t.pumpAndSettle();
      expect(_value(t, 'open'), '2');
      expect(_value(t, 'overdue'), '0');
      expect(s.taskInScope(s.taskById('b')!), isFalse);
      // Assigned to me again: it is back.
      await t.runAsync(() => s.setAssignee('b', 'tm'));
      await t.pumpAndSettle();
      expect(_value(t, 'open'), '3');
      expect(s.taskInScope(s.taskById('b')!), isTrue);
    });
  });

  group('setAssignee', () {
    testWidgets('assign, change and clear on task, note and event', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [Note(uid: 'n', summary: 'N')],
        tasks: [mkTask('k')],
        events: [mkEvent('ev')],
      );
      for (final uid in ['k', 'n', 'ev']) {
        await t.runAsync(() => s.setAssignee(uid, ' @Claude '));
        expect(s.assigneeOfItem(s.findItem(uid)!), 'claude', reason: uid);
      }
      expect(s.assigneeNames, containsAll(['tm', 'claude']));
      await t.runAsync(() => s.setAssignee('k', 'cod'));
      expect(s.assigneeOfItem(s.taskById('k')!), 'cod');
      await t.runAsync(() => s.setAssignee('k', null));
      expect(s.assigneeOfItem(s.taskById('k')!), isNull);
      // A name with spaces is refused and says why.
      expect(await t.runAsync(() => s.setAssignee('k', 'a b')), isFalse);
      expect(s.error, contains('assignee'));
    });

    testWidgets('an inbox item for the assignee; none for myself; closed on '
        'reassign and unassign', (t) async {
      final s = await pumpTasksApp(t, tasks: [mkTask('k', summary: 'Fix')]);
      await t.runAsync(() => s.setAssignee('k', 'tm'));
      expect(await t.runAsync(() => _inboxOf(s)), isEmpty);

      await t.runAsync(() => s.setAssignee('k', 'claude'));
      var items = (await t.runAsync(() => _inboxOf(s)))!;
      expect(items, hasLength(1));
      expect(items.single.recipient, 'claude');
      expect(items.single.from, 'tm');
      expect(items.single.reason, InboxReason.assigned);
      expect(items.single.targetUid, 'k');
      expect(items.single.closed, isFalse);
      expect(items.single.title, contains('Fix'));
      // The app user's own inbox does not show it.
      expect(s.inboxOpen, isEmpty);

      await t.runAsync(() => s.setAssignee('k', 'cod'));
      items = (await t.runAsync(() => _inboxOf(s)))!;
      expect(items, hasLength(2));
      expect(items.where((i) => i.recipient == 'claude').single.closed, isTrue);
      expect(items.where((i) => i.recipient == 'cod').single.closed, isFalse);

      await t.runAsync(() => s.setAssignee('k', null));
      items = (await t.runAsync(() => _inboxOf(s)))!;
      expect(items.every((i) => i.closed), isTrue);
    });

    testWidgets('assigned to me by someone else lands in my inbox, in the '
        'item\'s project', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          Note(
            uid: 'pc',
            summary: 'Projects',
            categories: [folderTag, projectsTag],
          ),
          Note(
            uid: 'p1',
            summary: 'Alpha',
            parentUid: 'pc',
            categories: [folderTag],
          ),
        ],
        tasks: [mkTask('k', summary: 'In alpha', parent: 'p1')],
      );
      s.actorName = 'claude';
      // The app user is now "claude"; the inbox recipient stays tm, so an
      // assignment to tm from claude shows up there.
      await t.runAsync(() => s.setAssignee('k', 'tm'));
      await t.pumpAndSettle();
      final mine = s.inboxOpen;
      expect(mine, hasLength(1));
      expect(mine.single.from, 'claude');
      expect(mine.single.reason, InboxReason.assigned);
      expect(mine.single.projectUid, 'p1');
      expect(s.inboxCount, 1);
    });

    testWidgets('Undo puts the assignee back', (t) async {
      final s = await pumpTasksApp(t, tasks: [mkTask('k')]);
      await t.runAsync(() => s.setAssignee('k', 'claude'));
      await t.pump();
      expect(s.pendingUndo, isNotNull);
      await t.runAsync(() => s.pendingUndo!.undo());
      expect(s.assigneeOfItem(s.taskById('k')!), isNull);
    });
  });

  group('the Assignee row', () {
    testWidgets('task page: pick Me, another name, a typed name, clear', (
      t,
    ) async {
      final s = await pumpTasksApp(t, tasks: [mkTask('k', summary: 'Pay')]);
      s.select('k');
      await t.pumpAndSettle();
      expect(_k('property-assignee'), findsOneWidget);
      await t.tap(_k('property-assignee'));
      await t.pumpAndSettle();
      await t.tap(_k('property-option-assignee-tm'));
      await t.pumpAndSettle();
      expect(s.assigneeOfItem(s.taskById('k')!), 'tm');
      expect(find.text('Me'), findsWidgets);

      await t.tap(_k('property-assignee'));
      await t.pumpAndSettle();
      await t.enterText(_k('property-assignee-assignee-field'), 'Claude');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(s.assigneeOfItem(s.taskById('k')!), 'claude');
      expect(find.text('@claude'), findsWidgets);

      await t.tap(_k('property-assignee'));
      await t.pumpAndSettle();
      await t.tap(_k('property-option-assignee-clear'));
      await t.pumpAndSettle();
      expect(s.assigneeOfItem(s.taskById('k')!), isNull);
    });

    testWidgets('note and event pages carry the row too', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [Note(uid: 'n', summary: 'N')],
        events: [mkEvent('ev')],
      );
      s.select('n');
      await t.pumpAndSettle();
      expect(_k('property-assignee'), findsOneWidget);
      await t.tap(_k('property-assignee'));
      await t.pumpAndSettle();
      await t.tap(_k('property-option-assignee-tm'));
      await t.pumpAndSettle();
      expect(s.assigneeOfItem(s.tree.find('n')!.note), 'tm');

      await s.openEvent('ev');
      await t.pumpAndSettle();
      expect(_k('property-assignee'), findsOneWidget);
    });

    testWidgets('board cards label items assigned to others only', (t) async {
      await pumpHomeApp(
        t,
        tasks: [
          Task(
            uid: 'o',
            summary: 'Other',
            extraLines: ['X-DAVDART-ASSIGNEE:claude'],
          ),
          Task(
            uid: 'm',
            summary: 'Mine',
            extraLines: ['X-DAVDART-ASSIGNEE:tm'],
          ),
          Task(uid: 'f', summary: 'Free'),
        ],
      );
      expect(_k('assignee-o'), findsOneWidget);
      expect(t.widget<Text>(_k('assignee-o')).data, '@claude');
      expect(_k('assignee-m'), findsNothing);
      expect(_k('assignee-f'), findsNothing);
    });
  });
}
