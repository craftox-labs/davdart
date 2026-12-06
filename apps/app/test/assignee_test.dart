import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/inbox_panel.dart';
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
      // `all` means everyone in a listing, so it is no name either.
      expect(await t.runAsync(() => s.setAssignee('k', 'all')), isFalse);
      expect(s.error, contains('everyone in an inbox listing'));
      expect(s.assigneeOfItem(s.taskById('k')!), isNull);
    });

    testWidgets('an inbox item for the assignee, mine too, closed on '
        'reassign and unassign', (t) async {
      final s = await pumpTasksApp(t, tasks: [mkTask('k', summary: 'Fix')]);
      await t.runAsync(() => s.setAssignee('k', 'tm'));
      // My own assignment is a reminder in my own inbox.
      var items = (await t.runAsync(() => _inboxOf(s)))!;
      expect(items, hasLength(1));
      expect(items.single.recipient, 'tm');
      expect(items.single.from, 'tm');
      expect(items.single.reason, InboxReason.assigned);
      expect(items.single.targetUid, 'k');
      expect(items.single.closed, isFalse);
      // Neutral: my own reminder does not read as a message from somebody
      // else (the core writes the same title, see test/assignee_test.dart).
      expect(items.single.title, 'Assigned to yourself: Fix');
      expect(inboxSourceLabel(items.single), 'Reminder');
      expect(s.inboxOpen.single.targetUid, 'k');
      // The same name again adds nothing.
      await t.runAsync(() => s.setAssignee('k', 'tm'));
      items = (await t.runAsync(() => _inboxOf(s)))!;
      expect(items, hasLength(1));

      await t.runAsync(() => s.setAssignee('k', 'claude'));
      items = (await t.runAsync(() => _inboxOf(s)))!;
      expect(items, hasLength(2));
      expect(items.where((i) => i.recipient == 'tm').single.closed, isTrue);
      expect(
        items.where((i) => i.recipient == 'claude').single.closed,
        isFalse,
      );
      expect(items.where((i) => i.recipient == 'claude').single.from, 'tm');
      expect(
        items.where((i) => i.recipient == 'claude').single.title,
        '@tm assigned you "Fix"',
      );
      expect(
        inboxSourceLabel(items.where((i) => i.recipient == 'claude').single),
        'Assigned by tm',
      );
      // The app user's own inbox does not show it.
      expect(s.inboxOpen, isEmpty);

      await t.runAsync(() => s.setAssignee('k', 'cod'));
      items = (await t.runAsync(() => _inboxOf(s)))!;
      expect(items, hasLength(3));
      expect(items.where((i) => i.recipient == 'claude').single.closed, isTrue);
      expect(items.where((i) => i.recipient == 'cod').single.closed, isFalse);

      await t.runAsync(() => s.setAssignee('k', null));
      items = (await t.runAsync(() => _inboxOf(s)))!;
      expect(items.every((i) => i.closed), isTrue);
    });

    testWidgets('two open reminders for the new assignee: all but one go', (
      t,
    ) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          for (final uid in ['dup1', 'dup2'])
            buildInboxNote(
              uid: uid,
              title: 'Reminder',
              body: '',
              recipient: 'claude',
              from: 'tm',
              reason: InboxReason.assigned,
              targetUid: 'k',
              now: DateTime.now().toUtc(),
            ),
        ],
        tasks: [
          Task(
            uid: 'k',
            summary: 'Twice',
            extraLines: ['X-DAVDART-ASSIGNEE:tm'],
          ),
        ],
      );
      List<InboxItem> openClaude(List<InboxItem> l) => [
        for (final i in l)
          if (i.recipient == 'claude') i,
      ];
      expect(
        openClaude((await t.runAsync(() => _inboxOf(s, closed: false)))!),
        hasLength(2),
      );
      // Assigning to claude keeps one and closes the other.
      await t.runAsync(() => s.setAssignee('k', 'claude'));
      expect(
        openClaude((await t.runAsync(() => _inboxOf(s, closed: false)))!),
        hasLength(1),
      );
      // Unassigning closes that one too.
      await t.runAsync(() => s.setAssignee('k', null));
      expect(
        openClaude((await t.runAsync(() => _inboxOf(s, closed: false)))!),
        isEmpty,
      );
    });

    testWidgets('the same name again repairs a lost close', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          // Two reminders for claude and a stale one for cod: a failed close
          // and two writers leave these behind.
          for (final e in [
            ('keep', 'claude'),
            ('dup', 'claude'),
            ('stale', 'cod'),
          ])
            buildInboxNote(
              uid: e.$1,
              title: 'Reminder',
              body: '',
              recipient: e.$2,
              from: 'tm',
              reason: InboxReason.assigned,
              targetUid: 'k',
              now: DateTime.now().toUtc(),
            ),
        ],
        tasks: [
          Task(
            uid: 'k',
            summary: 'Twice',
            extraLines: ['X-DAVDART-ASSIGNEE:claude'],
          ),
        ],
      );
      expect((await t.runAsync(() => _inboxOf(s, closed: false)))!.length, 3);
      // Already claude: no assignment change, but the duplicate and the
      // stale item for cod go, and one for claude stays.
      await t.runAsync(() => s.setAssignee('k', 'claude'));
      final open = (await t.runAsync(() => _inboxOf(s, closed: false)))!;
      expect(open.map((i) => i.uid), ['keep']);
      // Nothing left to repair: a repeat adds and closes nothing.
      final all = (await t.runAsync(() => _inboxOf(s)))!;
      await t.runAsync(() => s.setAssignee('k', 'claude'));
      expect((await t.runAsync(() => _inboxOf(s)))!.length, all.length);
      expect(s.assigneeOfItem(s.taskById('k')!), 'claude');
    });

    testWidgets('the repair on a repeat assignee writes no trail line', (
      t,
    ) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          // A close that was lost leaves this open for another name.
          buildInboxNote(
            uid: 'stale',
            title: 'Stale',
            body: '',
            recipient: 'cod',
            from: 'tm',
            reason: InboxReason.assigned,
            targetUid: 'k',
            now: DateTime.now().toUtc(),
          ),
        ],
        tasks: [mkTask('k', summary: 'Fix')],
      );
      List<String> trailOf(AppState s) => [
        for (final l in s.taskById('k')!.extraLines)
          if (l.startsWith(activityProperty)) l,
      ];
      Future<List<Note>> inboxNotes() async => [
        for (final n in await s.source.load())
          if (isInboxNote(n)) n,
      ];

      await t.runAsync(() => s.setAssignee('k', 'claude'));
      final trail = trailOf(s);
      expect(trail, hasLength(1));
      expect(
        ((await t.runAsync(inboxNotes))!).where((n) => n.status != 'FINAL'),
        hasLength(2),
      );

      // The same name again: no assignment changed, so the item is not
      // written, and the plan that closes the lost item leaves the item's
      // trail exactly as it was.
      await t.runAsync(() => s.setAssignee('k', 'claude'));
      expect(trailOf(s), trail);
      expect(s.activityFor('k'), hasLength(1));
      final after = (await t.runAsync(inboxNotes))!;
      expect(after.where((n) => n.status == 'FINAL').map((n) => n.uid), [
        'stale',
      ]);
      // A closed reminder is a thread note, not an item: it gets no trail of
      // its own, so the repair adds no line anywhere.
      for (final n in after) {
        expect(
          n.extraLines.where((l) => l.startsWith(activityProperty)),
          isEmpty,
          reason: n.uid,
        );
      }
    });

    testWidgets('the inbox item is filed in the item\'s project', (t) async {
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
      // A different app user: the item goes to its project's inbox item
      // for whoever it is assigned to.
      s.actorName = 'claude';
      await t.runAsync(() => s.setAssignee('k', 'tm'));
      final mine = (await t.runAsync(() => _inboxOf(s)))!;
      expect(mine, hasLength(1));
      expect(mine.single.recipient, 'tm');
      expect(mine.single.from, 'claude');
      expect(mine.single.reason, InboxReason.assigned);
      expect(mine.single.projectUid, 'p1');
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

    testWidgets('the field refuses all: it means everyone', (t) async {
      final s = await pumpTasksApp(t, tasks: [mkTask('k')]);
      s.select('k');
      await t.pumpAndSettle();
      await t.tap(_k('property-assignee'));
      await t.pumpAndSettle();
      await t.enterText(_k('property-assignee-assignee-field'), 'all');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(s.assigneeOfItem(s.taskById('k')!), isNull);
      expect(
        find.textContaining('everyone in an inbox listing'),
        findsOneWidget,
      );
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

  group('others stay findable and listed', () {
    testWidgets('search ignores the assignee', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          Note(
            uid: 'n1',
            summary: 'Findable',
            extraLines: ['X-DAVDART-ASSIGNEE:claude'],
          ),
        ],
      );
      s.setQuery('findable');
      expect(s.filteredPersonal.map((n) => n.uid), ['n1']);
      expect(s.isMine(s.tree.find('n1')!.note), isFalse);
    });

    testWidgets('Tasks panel: a folded group for others; Home tiles do not '
        'count them', (t) async {
      final s = await pumpTasksApp(
        t,
        tasks: [
          mkTask('a', days: 1),
          Task(
            uid: 'o',
            summary: 'Theirs',
            extraLines: ['X-DAVDART-ASSIGNEE:claude'],
          ),
        ],
      );
      await s.activateTab(null);
      await t.pumpAndSettle();
      expect(_value(t, 'open'), '1');
      s.openPanel(Section.tasks);
      await t.pumpAndSettle();
      expect(_k('tasks-group-others'), findsOneWidget);
      expect(s.taskGroupCollapsed('others'), isTrue);
      expect(s.taskGroupCollapsed('no-date'), isFalse);
      expect(find.text('Assigned to others'), findsOneWidget);
      expect(_k('task-row-o'), findsNothing);
      s.setTaskGroupCollapsed('others', false);
      await t.pumpAndSettle();
      expect(_k('task-row-o'), findsOneWidget);
      expect(_k('assignee-o'), findsOneWidget);
      s.setTaskGroupCollapsed('others', true);
      await t.pumpAndSettle();
      expect(_k('task-row-o'), findsNothing);
    });
  });

  group('a user who is not tm', () {
    testWidgets('one name drives me, the inbox and mine', (t) async {
      final s = await pumpTasksApp(
        t,
        tasks: [
          mkTask('k', summary: 'Job'),
          mkTask('j', summary: 'Other'),
        ],
      );
      s.actorName = 'claude';
      expect(s.inboxActor, 'claude');
      // An agent assigns to me: the item is mine, its inbox item lands.
      await t.runAsync(() async {
        final it = s.taskById('k')!.copyWith();
        setAssigneeLine(it.extraLines, 'claude');
        await (s.source as dynamic).saveTask(it);
        await (s.source as dynamic).save(
          buildInboxNote(
            uid: 'ib',
            title: '@cod assigned you "Job"',
            body: '',
            recipient: 'claude',
            from: 'cod',
            reason: InboxReason.assigned,
            targetUid: 'k',
            now: DateTime.now().toUtc(),
          ),
        );
        await s.sync();
      });
      await t.runAsync(() => s.setAssignee('j', 'me'));
      expect(s.assigneeOfItem(s.taskById('j')!), 'claude');
      // Assigning to myself opens a reminder in my own inbox.
      expect(s.inboxOpen.map((i) => i.targetUid), contains('j'));
      expect(s.inboxOpen.firstWhere((i) => i.targetUid == 'j').from, 'claude');
      // I assign to tm (someone else): my own reminder closes, tm's opens.
      await t.runAsync(() => s.setAssignee('j', 'tm'));
      expect(s.isMine(s.taskById('j')!), isFalse);
      // Only the item set up above to k is left in my own inbox.
      expect(s.inboxOpen.map((i) => i.targetUid), ['k']);
      final all = (await t.runAsync(() => _inboxOf(s)))!;
      expect(all.where((i) => i.recipient == 'tm'), hasLength(1));
      expect(all.where((i) => i.recipient == 'tm').single.from, 'claude');
      await t.runAsync(() => s.captureInbox('note to self'));
      expect(s.inboxOpen.every((i) => i.recipient == 'claude'), isTrue);
    });
  });

  group('Undo', () {
    testWidgets('closes the reminder it kept for the new assignee', (t) async {
      final s = await pumpTasksApp(
        t,
        // An open reminder for me on claude's item, and claude's own: the
        // sort of pair a duplicate or a stale cache leaves behind.
        notes: [
          for (final e in [
            ('mine', 'tm', 'Assigned to yourself: Other'),
            ('theirs', 'claude', '@tm assigned you "Other"'),
          ])
            buildInboxNote(
              uid: e.$1,
              title: e.$3,
              body: '',
              recipient: e.$2,
              from: 'tm',
              reason: InboxReason.assigned,
              targetUid: 'j',
              now: DateTime.now().toUtc(),
            ),
        ],
        tasks: [
          Task(
            uid: 'j',
            summary: 'Other',
            extraLines: ['X-DAVDART-ASSIGNEE:claude'],
          ),
        ],
      );
      // Assigning to me keeps my reminder (no new one) and closes claude's.
      await t.runAsync(() => s.setAssignee('j', 'tm'));
      expect(s.assigneeOfItem(s.taskById('j')!), 'tm');
      expect(
        (await t.runAsync(() => _inboxOf(s, closed: false)))!.single.uid,
        'mine',
      );
      await t.runAsync(() => s.pendingUndo!.undo());
      expect(s.assigneeOfItem(s.taskById('j')!), 'claude');
      // Mine was kept, so it has to go too, or it outlives the undo as a
      // reminder for the wrong person; claude's comes back.
      final open = (await t.runAsync(() => _inboxOf(s, closed: false)))!;
      expect(open.single.uid, 'theirs');
    });

    testWidgets('restores the same inbox items', (t) async {
      final s = await pumpTasksApp(t, tasks: [mkTask('k', summary: 'Fix')]);
      await t.runAsync(() => s.setAssignee('k', 'claude'));
      final first = (await t.runAsync(() => _inboxOf(s)))!.single;
      await t.runAsync(() => s.setAssignee('k', 'cod'));
      await t.runAsync(() => s.pendingUndo!.undo());
      expect(s.assigneeOfItem(s.taskById('k')!), 'claude');
      final items = (await t.runAsync(() => _inboxOf(s)))!;
      expect(items, hasLength(1));
      expect(items.single.uid, first.uid);
      expect(items.single.closed, isFalse);
    });
  });
}
