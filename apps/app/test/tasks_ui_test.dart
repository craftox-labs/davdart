import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/note_draft.dart';
import 'package:davdart_app/state/tab_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

/// A widget inside the Tasks page (Home shows tasks too).
Finder _p(String k) =>
    find.descendant(of: _k('ws-page-tasks'), matching: _k(k));

List<Note> _notes() => [
  Note(uid: 'f', summary: 'Plans', categories: ['kind-folder']),
  Note(uid: 'a', summary: 'Alpha', parentUid: 'f', description: 'body'),
];

List<Task> _tasks() => [
  mkTask('late', summary: 'Late one', days: -2, tags: ['home']),
  mkTask('today', summary: 'Today one', days: 0, parent: 'f'),
  mkTask('soon', summary: 'Soon one', days: 3),
  mkTask('nodate', summary: 'Whenever'),
  mkTask('done', summary: 'Finished', status: 'COMPLETED', days: -1),
];

/// The Tasks page in the app shell (the rail's Tasks item), at [size].
Future<AppState> _page(
  WidgetTester t, {
  Size size = const Size(1280, 900),
}) async {
  final s = await pumpTasksApp(t, notes: _notes(), tasks: _tasks(), size: size);
  await s.activateTab(null);
  s.showWorkspacePage(WorkspacePage.tasks);
  await t.pumpAndSettle();
  return s;
}

void main() {
  group('Tasks page', () {
    testWidgets('the rail Tasks item shows the tasks page', (t) async {
      final s = await pumpTasksApp(t, notes: _notes(), tasks: _tasks());
      expect(_k('ws-page-tasks'), findsNothing);
      await t.tap(_k('rail-tasks'));
      await t.pumpAndSettle();
      expect(s.workspacePage, WorkspacePage.tasks);
      expect(s.tabs, isEmpty);
      // The shared page fills the main area; the docked panel is folded away.
      expect(_k('ws-page-tasks'), findsOneWidget);
      expect(_k('wt-row-late'), findsOneWidget);
      expect(s.sidebarCollapsed, isTrue);
      expect(_k('home-page'), findsNothing);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a row opens per the open setting; double click promotes', (
      t,
    ) async {
      final s = await _page(t);
      // Fake time: a slow machine cannot stretch the gap between clicks.
      s.clickClock = t.binding.clock.now;
      await t.tap(_p('wt-row-soon'));
      await t.pumpAndSettle();
      expect(s.peekUid, 'soon');
      expect(_k('task-detail'), findsOneWidget);
      s.setOpenMode(OpenMode.main);
      await t.tap(_p('wt-row-nodate'));
      await t.pumpAndSettle();
      expect(s.mainTaskUid, 'nodate');
      expect(_k('tab-t:nodate'), findsOneWidget);
      s.setOpenMode(OpenMode.peek);
      await s.activateTab(null);
      s.showWorkspacePage(WorkspacePage.tasks);
      await t.pumpAndSettle();
      final late = _p('wt-row-late');
      await t.tap(late);
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(late);
      await t.pumpAndSettle();
      expect(s.mainTaskUid, 'late');
      expect(s.peekUid, isNot('late'));
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('the row menu completes, sets a due date and deletes', (
      t,
    ) async {
      final s = await _page(t);
      await t.tap(_k('wt-more-soon'));
      await t.pumpAndSettle();
      // A page row has no open rows in its menu: the row itself opens it.
      expect(_k('menu-open-peek'), findsNothing);
      expect(_k('menu-task-toggle'), findsOneWidget);
      expect(_k('menu-move-space'), findsNothing); // one Space only
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
      // Complete.
      await t.tap(_k('wt-more-today'));
      await t.pumpAndSettle();
      await t.tap(_k('menu-task-toggle'));
      await t.pumpAndSettle();
      expect(s.taskById('today')!.isCompleted, isTrue);
      // Set due tomorrow, then clear it.
      await t.tap(_k('wt-more-nodate'));
      await t.pumpAndSettle();
      await t.tap(_k('menu-task-due'));
      await t.pumpAndSettle();
      // The test font is wider than the real one: the calendar header may
      // overflow, which says nothing about the app.
      t.takeException();
      await t.tap(_k('property-date-due-tomorrow'));
      await t.pumpAndSettle();
      expect(s.taskById('nodate')!.due, dueIn(1));
      await t.tap(_k('wt-more-nodate'));
      await t.pumpAndSettle();
      await t.tap(_k('menu-task-due'));
      await t.pumpAndSettle();
      t.takeException();
      await t.ensureVisible(_k('property-date-due-clear'));
      await t.pumpAndSettle();
      await t.tap(_k('property-date-due-clear'));
      await t.pumpAndSettle();
      expect(s.taskById('nodate')!.due, isNull);
      // Delete asks first.
      await t.tap(_k('wt-more-nodate'));
      await t.pumpAndSettle();
      await t.tap(_k('menu-delete'));
      await t.pumpAndSettle();
      expect(find.text('Delete task?'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(s.taskById('nodate'), isNotNull);
      await t.tap(_k('wt-more-nodate'));
      await t.pumpAndSettle();
      await t.tap(_k('menu-delete'));
      await t.pumpAndSettle();
      await t.tap(_k('delete-confirm'));
      await t.pumpAndSettle();
      expect(s.taskById('nodate'), isNull);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a pick-a-date dialog sets the due date', (t) async {
      final s = await _page(t);
      await t.tap(_k('wt-more-nodate'));
      await t.pumpAndSettle();
      await t.tap(_k('menu-task-due'));
      await t.pumpAndSettle();
      // The test font is wider than the real one: the calendar header may
      // overflow here, which says nothing about the app.
      t.takeException();
      expect(_k('property-date-due-calendar'), findsOneWidget);
      final n = DateTime.now();
      // A day of this month that is not today.
      final day = n.day == 15 ? 16 : 15;
      await t.tap(find.text('$day').last);
      await t.pumpAndSettle();
      expect(s.taskById('nodate')!.due, ICalDate.date(n.year, n.month, day));
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a repeating task row has a disabled checkbox', (t) async {
      final s = await pumpTasksApp(
        t,
        tasks: [mkTask('r', rrule: 'FREQ=DAILY', days: 0)],
      );
      await s.activateTab(null);
      s.showWorkspacePage(WorkspacePage.tasks);
      await t.pumpAndSettle();
      expect(t.widget<FCheckbox>(_p('task-check-r')).enabled, isFalse);
      await t.tap(_k('wt-more-r'));
      await t.pumpAndSettle();
      expect(_k('menu-task-toggle'), findsNothing);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a task tab persists per Space and survives a reload', (
      t,
    ) async {
      final prefs = MemoryStorage();
      final space = Space(SpaceConfig(id: 's', name: 'S'), MemoryNoteStore());
      final s = await pumpTasksApp(
        t,
        notes: _notes(),
        tasks: _tasks(),
        prefs: prefs,
        into: space,
      );
      s.openTaskTab('soon');
      await t.pumpAndSettle();
      await pumpTasksApp(
        t,
        notes: _notes(),
        tasks: _tasks(),
        prefs: prefs,
        into: space,
      );
      await t.pumpAndSettle();
      expect(_k('tab-t:soon'), findsOneWidget);
    });

    testWidgets('a dropped task tab is pruned when the task is deleted', (
      t,
    ) async {
      final s = await _page(t);
      s.openTaskTab('soon');
      await t.pumpAndSettle();
      expect(s.mainTaskUid, 'soon');
      await t.runAsync(() => s.deleteTask('soon'));
      await t.pumpAndSettle();
      expect(s.tabs, isEmpty);
      expect(s.mainTaskUid, isNull);
    });
  });

  group('task detail', () {
    testWidgets(
      'read view: status, due, priority, tags, description, repeats',
      (t) async {
        final s = await pumpTasksApp(
          t,
          notes: _notes(),
          tasks: [
            mkTask(
              'k',
              summary: 'Detail me',
              days: -1,
              priority: 1,
              tags: ['x'],
              parent: 'a',
              description: 'Some text',
              rrule: 'FREQ=WEEKLY;BYDAY=MO',
            ),
          ],
        );
        s.select('k');
        await t.pumpAndSettle();
        expect(_k('task-detail'), findsOneWidget);
        Finder inDetail(Finder f) =>
            find.descendant(of: _k('task-detail'), matching: f);
        expect(
          find.descendant(
            of: _k('peek-toolbar'),
            matching: find.text('Detail me'),
          ),
          findsOneWidget,
        );
        expect(inDetail(find.text('Detail me')), findsNothing);
        expect(inDetail(find.text('Some text')), findsOneWidget);
        expect(inDetail(find.text('x')), findsOneWidget);
        expect(_k('task-due'), findsOneWidget);
        expect(find.text('high'), findsOneWidget);
        expect(find.textContaining('FREQ=WEEKLY;BYDAY=MO'), findsOneWidget);
        // The parent trail is no longer a header breadcrumb; the parent row stays.
        expect(find.text('Alpha'), findsWidgets);
      },
    );

    testWidgets('status menu changes the status', (t) async {
      final s = await pumpTasksApp(t, tasks: [mkTask('k', summary: 'S')]);
      s.select('k');
      await t.pumpAndSettle();
      await t.tap(_k('property-status'));
      await t.pumpAndSettle();
      await t.tap(_k('property-option-status-doing'));
      await t.pumpAndSettle();
      expect(s.taskById('k')!.status, 'IN-PROCESS');
    });

    testWidgets('no pencil: the title opens the field and saves itself', (
      t,
    ) async {
      final s = await pumpTasksApp(
        t,
        notes: _notes(),
        tasks: [mkTask('k', summary: 'Edit me')],
      );
      s.select('k');
      await t.pumpAndSettle();
      // No pencil and no Save or Cancel on a task.
      for (final k in [
        'edit-note',
        'edit-save-action',
        'edit-cancel-action',
        'dirty-indicator',
      ]) {
        expect(_k(k), findsNothing, reason: k);
      }
      expect(_k('pane-title'), findsOneWidget);
      await t.tap(_k('pane-title'));
      await t.pumpAndSettle();
      expect(s.taskDraftFor('k'), isNotNull);
      await t.enterText(_k('edit-title'), 'Edited');
      await t.pump(const Duration(milliseconds: 900));
      await t.pumpAndSettle();
      expect(s.taskById('k')!.summary, 'Edited');
      // The text buffer stays open (there is no mode to leave); Enter closes
      // the field itself.
      expect(_k('inline-text-editing'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(_k('inline-text-editing'), findsNothing);
      expect(_k('pane-title'), findsOneWidget);
    });

    testWidgets('the due, start and priority rows save at once', (t) async {
      final s = await pumpTasksApp(
        t,
        tasks: [mkTask('k', summary: 'Fields', days: 1)],
      );
      s.select('k');
      await t.pumpAndSettle();
      await t.tap(_k('property-due'));
      await t.pumpAndSettle();
      t.takeException(); // the test font overflows the calendar header
      await t.tap(_k('property-date-due-tomorrow'));
      await t.pumpAndSettle();
      expect(s.taskById('k')!.due, dueIn(1));
      await t.tap(_k('property-start'));
      await t.pumpAndSettle();
      t.takeException(); // the test font overflows the calendar header
      await t.tap(_k('property-date-start-today'));
      await t.pumpAndSettle();
      expect(s.taskById('k')!.dtstart, dueIn(0));
      await t.tap(_k('property-priority'));
      await t.pumpAndSettle();
      await t.tap(_k('property-option-priority-1'));
      await t.pumpAndSettle();
      expect(s.taskById('k')!.priority, 1);
      // Each pick left an Undo toast; the last one restores the priority.
      await t.tap(_k('board-undo'));
      await t.pumpAndSettle();
      expect(s.taskById('k')!.priority, isNull);
    });

    testWidgets('an empty title is not saved and says so', (t) async {
      final s = await pumpTasksApp(t, tasks: [mkTask('k')]);
      s.select('k');
      await t.pumpAndSettle();
      await t.tap(_k('pane-title'));
      await t.pumpAndSettle();
      await t.enterText(_k('edit-title'), '  ');
      await t.pump(const Duration(milliseconds: 900));
      await t.pumpAndSettle();
      // The text goes back to what the task holds, with the reason.
      expect(s.taskById('k')!.summary, 'k');
      expect(s.taskDraftFor('k')!.titleController.text, 'k');
      expect(find.textContaining('Not saved'), findsOneWidget);
    });

    testWidgets('leaving a task saves its typed text without asking', (
      t,
    ) async {
      final s = await pumpTasksApp(
        t,
        tasks: [
          mkTask('k', summary: 'Guard'),
          mkTask('m', summary: 'Other'),
        ],
      );
      s.select('k');
      await t.pumpAndSettle();
      s.startTaskEdit('k');
      s.taskDraftFor('k')!.titleController.text = 'Changed';
      // A task's text has no edit mode to ask about: it commits.
      s.leaveGuard = () async => DraftChoice.keep;
      await t.runAsync(() => s.openNote('m'));
      await t.pumpAndSettle();
      expect(s.peekUid, 'm');
      expect(s.taskById('k')!.summary, 'Changed');
      expect(s.taskDraftFor('k'), isNull);
    });

    testWidgets('the draft survives promoting to the main area', (t) async {
      final s = await pumpTasksApp(t, tasks: [mkTask('k', summary: 'Moves')]);
      s.select('k');
      await t.pumpAndSettle();
      s.startTaskEdit('k');
      s.taskDraftFor('k')!.titleController.text = 'Typed';
      s.promote();
      await t.pumpAndSettle();
      expect(s.mainTaskUid, 'k');
      expect(s.taskDraftFor('k')!.titleController.text, 'Typed');
      expect(s.tabDirty(const DocTab.task('k')), isTrue);
      // Closing the tab commits the text and closes it.
      s.leaveGuard = () async => DraftChoice.keep;
      await t.runAsync(() => s.closeTab(const DocTab.task('k')));
      await t.pumpAndSettle();
      expect(s.tabs, isEmpty);
      expect(s.taskById('k')!.summary, 'Typed');
    });

    testWidgets('the project picker lists projects and searches for a task', (
      t,
    ) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          ..._notes(),
          Note(
            uid: 'container',
            summary: 'Projects',
            categories: [folderTag, projectsTag],
          ),
          Note(
            uid: 'proj',
            summary: 'Alpha',
            parentUid: 'container',
            categories: [folderTag],
          ),
        ],
        tasks: [
          mkTask('k', summary: 'Kid'),
          mkTask('p', summary: 'Parent'),
        ],
      );
      s.select('k');
      await t.pumpAndSettle();
      await t.tap(_k('property-parent'));
      await t.pumpAndSettle();
      // Personal first, then the Space's projects (recent first).
      expect(_k('property-parent-parent-top'), findsOneWidget);
      expect(
        find.descendant(
          of: _k('property-parent-parent-proj'),
          matching: find.text('Alpha'),
        ),
        findsOneWidget,
      );
      // Another task is only listed once a term matches.
      expect(_k('property-parent-parent-p'), findsNothing);
      await t.enterText(_k('property-parent-parent-search'), 'Parent');
      await t.pumpAndSettle();
      await t.tap(_k('property-parent-parent-p'));
      await t.pumpAndSettle();
      expect(s.taskById('k')!.parentUid, 'p');
    });

    testWidgets('child tasks list with add, also on the parent note', (
      t,
    ) async {
      final s = await pumpTasksApp(
        t,
        notes: _notes(),
        tasks: [
          mkTask('p', summary: 'Parent', parent: 'a'),
          mkTask('c1', summary: 'Child one', parent: 'p'),
        ],
      );
      s.select('p');
      await t.pumpAndSettle();
      expect(_k('child-task-c1'), findsOneWidget);
      await t.enterText(_k('task-quick-add-p'), 'Child two');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(s.tasksByParent('p'), hasLength(2));
      // The parent note shows the task that sits under it.
      s.select('a');
      await t.pumpAndSettle();
      expect(_k('child-task-p'), findsOneWidget);
    });

    testWidgets('read-only Space shows the task non-editable', (t) async {
      final s = await pumpTasksApp(
        t,
        tasks: [mkTask('k', summary: 'Look', days: 1)],
        readOnly: true,
      );
      s.select('k');
      await t.pumpAndSettle();
      expect(_k('task-detail'), findsOneWidget);
      expect(_k('edit-note'), findsNothing);
      expect(_k('delete-note'), findsNothing);
      expect(_k('task-status-menu'), findsNothing);
      expect(_k('task-status-text'), findsOneWidget);
      for (final c in t.widgetList<FCheckbox>(_k('task-check-k'))) {
        expect(c.enabled, isFalse);
      }
      expect(_k('task-quick-add-k'), findsNothing);
      s.startTaskEdit('k');
      expect(s.taskDraftFor('k'), isNull);
    });

    testWidgets('delete from the toolbar asks first', (t) async {
      final s = await pumpTasksApp(t, tasks: [mkTask('k', summary: 'Bye')]);
      s.select('k');
      await t.pumpAndSettle();
      await t.tap(_k('delete-note'));
      await t.pumpAndSettle();
      expect(find.text('Delete task?'), findsOneWidget);
      await t.tap(_k('delete-confirm'));
      await t.pumpAndSettle();
      expect(s.taskById('k'), isNull);
      expect(s.peekUid, isNull);
    });

    testWidgets('as a main tab the title and header tab show', (t) async {
      final s = await pumpTasksApp(t, tasks: [mkTask('k', summary: 'Full')]);
      s.openTaskTab('k');
      await t.pumpAndSettle();
      expect(_k('main-note'), findsOneWidget);
      expect(_k('task-detail'), findsOneWidget);
      expect(_k('tab-t:k'), findsOneWidget);
    });

    for (final w in [320.0, 880.0, 1280.0, 1911.0]) {
      testWidgets('no overflow at $w', (t) async {
        final s = await pumpTasksApp(
          t,
          notes: _notes(),
          tasks: [
            mkTask(
              'k',
              summary: 'A fairly long task title that must wrap nicely',
              days: -1,
              tags: ['one', 'two'],
              parent: 'a',
              description: 'text',
              rrule: 'FREQ=WEEKLY',
            ),
            mkTask('c', summary: 'Kid', parent: 'k'),
          ],
          size: Size(w, 900),
        );
        s.select('k');
        await t.pumpAndSettle();
        s.startTaskEdit('k');
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });
    }
  });

  group('overflow with long content', () {
    final long =
        'An exceedingly long task title that goes on and on '
        'without any sensible place to stop at all, really';
    for (final w in [880.0, 1280.0, 1911.0]) {
      testWidgets('home strip, tasks view, menu and detail at $w', (t) async {
        final s = await pumpTasksApp(
          t,
          notes: _notes(),
          tasks: [
            for (var i = 0; i < 6; i++)
              mkTask(
                'l$i',
                summary: '$long $i',
                days: i - 2,
                tags: ['alpha-tag', 'beta-tag-longer', 'gamma'],
                priority: 1,
                description: long * 3,
              ),
          ],
          size: Size(w, 900),
        );
        expect(t.takeException(), isNull);
        await s.activateTab(null);
        s.showWorkspacePage(WorkspacePage.tasks);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        await t.tap(_k('wt-more-l1'));
        await t.pumpAndSettle();
        expect(_k('menu-task-toggle'), findsOneWidget);
        expect(t.takeException(), isNull);
        await t.tapAt(const Offset(2, 2));
        await t.pumpAndSettle();
        s.openTaskTab('l1');
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
        s.startTaskEdit('l1');
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });
    }
  });

  group('search, tree and moves', () {
    Future<AppState> catalogApp(WidgetTester t) async {
      t.view.physicalSize = const Size(1500, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage, planningSeed: SeedNotes(_notes()));
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      await t.pumpWidget(DavdartApp(state: s));
      await t.pumpAndSettle();
      return s;
    }

    testWidgets('a task hit shows an icon and opens the task', (t) async {
      final s = await catalogApp(t);
      await t.runAsync(() => s.addTask('Zebra errand'));
      final uid = s.tasks.single.uid;
      await t.tap(_k('rail-search'));
      await t.pumpAndSettle();
      await t.enterText(_k('search-all-field'), 'zebra');
      await t.pumpAndSettle();
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
      expect(_k('hit-$uid'), findsOneWidget);
      expect(
        find.descendant(
          of: _k('hit-$uid'),
          matching: find.byIcon(FLucideIcons.listChecks),
        ),
        findsOneWidget,
      );
      await t.tap(_k('hit-$uid'));
      await t.pumpAndSettle();
      expect(s.peekUid, uid);
      expect(s.selectedTaskUid, uid);
    });

    testWidgets('a task hit follows the open-in-main setting', (t) async {
      final s = await catalogApp(t);
      await t.runAsync(() => s.addTask('Quokka'));
      final uid = s.tasks.single.uid;
      s.setOpenMode(OpenMode.main);
      final hits = await t.runAsync(() => s.searchAllSpaces('quokka'));
      expect(hits!.single.isTask, isTrue);
      await t.runAsync(() => s.openHit(hits.single));
      await t.pumpAndSettle();
      expect(s.mainTaskUid, uid);
    });

    testWidgets('tasks are not in the file tree; a note menu adds one', (
      t,
    ) async {
      final s = await pumpTasksApp(
        t,
        notes: _notes(),
        tasks: [mkTask('k', summary: 'Hidden task', parent: 'f')],
      );
      // The Notes page's tree: tasks are not rows there either.
      await s.activateTab(null);
      s.showWorkspacePage(WorkspacePage.notes);
      await t.pumpAndSettle();
      await t.tap(_k('wn-group'));
      await t.pumpAndSettle();
      await t.tap(_k('wn-group-by-tree'));
      await t.pumpAndSettle();
      expect(
        find.descendant(of: _k('wn-tree'), matching: find.text('Hidden task')),
        findsNothing,
      );
      await t.tap(
        find.descendant(of: _k('wn-tree'), matching: find.text('Plans')),
        buttons: kSecondaryButton,
      );
      await t.pumpAndSettle();
      await t.tap(_k('menu-new-task-inside'));
      await t.pumpAndSettle();
      await t.enterText(_k('new-task-title'), 'Inside Plans');
      await t.tap(_k('new-task-add'));
      await t.pumpAndSettle();
      final made = s.tasks.firstWhere((k) => k.summary == 'Inside Plans');
      expect(made.parentUid, 'f');
    });

    testWidgets('Move to space dialog lists the other Spaces', (t) async {
      t.view.physicalSize = const Size(1500, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage, planningSeed: SeedNotes(_notes()));
      final other = c.add('Other');
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      await t.pumpWidget(DavdartApp(state: s));
      await t.pumpAndSettle();
      await t.runAsync(() => s.addTask('Mover'));
      await s.activateTab(null);
      s.showWorkspacePage(WorkspacePage.tasks);
      await t.pumpAndSettle();
      await t.tap(_k('wt-more-${s.tasks.single.uid}'));
      await t.pumpAndSettle();
      await t.tap(_k('menu-move-space'));
      await t.pumpAndSettle();
      expect(_k('move-to-${other.id}'), findsOneWidget);
    });
  });

  group('boot matrix with tasks', () {
    for (final size in const [
      Size(320, 700),
      Size(880, 900),
      Size(1280, 900),
      Size(1911, 1000),
    ]) {
      for (final variant in ['home', 'tasks-tab', 'task-peek', 'task-tab']) {
        testWidgets('boots: $size $variant', (t) async {
          final s = await pumpTasksApp(
            t,
            notes: _notes(),
            tasks: _tasks(),
            size: size,
          );
          switch (variant) {
            case 'tasks-tab':
              await s.activateTab(null);
              s.showWorkspacePage(WorkspacePage.tasks);
            case 'task-peek':
              s.select('soon');
            case 'task-tab':
              s.openTaskTab('late');
          }
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
        });
      }
    }
  });
}
