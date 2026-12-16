import 'dart:async';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/key_nav.dart';
import 'package:davdart_app/state/note_draft.dart';
import 'package:davdart_app/state/tab_state.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_action.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/app_actions.dart';
import 'package:davdart_app/ui/shell_frame.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

/// The app on a catalog: the user's own Space (Planning) is open, with one
/// other workspace beside it and one loose task of the user's own.
Future<(AppState, SpaceInfo)> _app(
  WidgetTester t, {
  Size size = const Size(1400, 900),
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final storage = MemoryStorage();
  final c = catalogWithPlanning(storage);
  final other = c.add('Other');
  final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
  await s.load();
  await t.runAsync(() => s.addTask('Loose task'));
  await t.pumpWidget(DavdartApp(state: s));
  await t.pumpAndSettle();
  return (s, other);
}

/// The one rail item lit right now.
String? _activeRail(WidgetTester t) {
  final active = t
      .widgetList<SectionButton>(find.byType(SectionButton))
      .where((b) => b.active)
      .toList();
  expect(active, hasLength(1), reason: 'exactly one item is the current place');
  return active.single.def.id;
}

void main() {
  setUp(() => personalSections = true);
  tearDown(() => personalSections = false);
  group('personal pages in the user space', () {
    testWidgets('each personal rail item shows its page, folded', (t) async {
      final (s, _) = await _app(t);
      expect(s.isUserSpaceMounted, isTrue);
      for (final (id, page, name) in [
        ('rail-tasks', 'ws-page-tasks', WorkspacePage.tasks),
        ('rail-notes', 'notes-list', WorkspacePage.notes),
        ('rail-events', 'ws-page-calendar', WorkspacePage.calendar),
        ('rail-inbox', 'ws-page-inbox', WorkspacePage.inbox),
      ]) {
        await t.tap(_k(id));
        await t.pumpAndSettle();
        expect(_k(page), findsOneWidget, reason: id);
        expect(s.workspacePage, name, reason: id);
        expect(s.sidebarCollapsed, isTrue, reason: id);
        expect(_k('home-page'), findsNothing, reason: id);
        expect(_activeRail(t), id.substring('rail-'.length), reason: id);
      }
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('Home takes the place back from a page', (t) async {
      final (s, _) = await _app(t);
      await t.tap(_k('rail-tasks'));
      await t.pumpAndSettle();
      expect(_k('ws-page-tasks'), findsOneWidget);
      await t.tap(_k('rail-home'));
      await t.pumpAndSettle();
      expect(_k('home-page'), findsOneWidget);
      expect(s.workspacePage, isNull);
      expect(s.sidebarCollapsed, isTrue);
      expect(_activeRail(t), 'home');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('the phone strip opens the page and closes the drawer', (
      t,
    ) async {
      final (s, _) = await _app(t, size: const Size(360, 800));
      await t.tap(_k('menu'));
      await t.pumpAndSettle();
      await t.tap(_k('rail-events'));
      await t.pumpAndSettle();
      expect(_k('side-menu'), findsNothing);
      expect(_k('ws-page-calendar'), findsOneWidget);
      expect(s.workspacePage, WorkspacePage.calendar);
      // No docked panel on the phone: no fold is written.
      expect(s.sidebarCollapsed, isFalse);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('the phone strip marks the page it closed the drawer on', (
      t,
    ) async {
      final (s, _) = await _app(t, size: const Size(360, 800));
      await t.tap(_k('menu'));
      await t.pumpAndSettle();
      await t.tap(_k('rail-events'));
      await t.pumpAndSettle();
      expect(_k('side-menu'), findsNothing);
      expect(s.workspacePage, WorkspacePage.calendar);
      // Reopened, the drawer marks the page showing, not the panel behind it.
      await t.tap(_k('menu'));
      await t.pumpAndSettle();
      expect(_activeRail(t), 'events');
      // The user Space has no Projects entry on the phone rail.
      expect(_k('rail-projects'), findsNothing);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a page from another workspace mounts the user space', (
      t,
    ) async {
      final (s, other) = await _app(t);
      await t.tap(_k('rail-ws-${other.id}'));
      await t.pumpAndSettle();
      expect(s.currentSpaceId, other.id);
      expect(_activeRail(t), 'ws-${other.id}');
      await t.tap(_k('rail-tasks'));
      await t.pumpAndSettle();
      expect(s.isUserSpaceMounted, isTrue);
      expect(_k('ws-page-tasks'), findsOneWidget);
      expect(s.sidebarCollapsed, isTrue);
      expect(_activeRail(t), 'tasks');
      // The other workspace's avatar goes dark with its workspace.
      expect(
        t.widget<SectionButton>(_k('rail-ws-${other.id}')).active,
        isFalse,
      );
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('Home press mounts the user space', (t) async {
      final (s, other) = await _app(t);
      await t.tap(_k('rail-ws-${other.id}'));
      await t.pumpAndSettle();
      expect(s.currentSpaceId, other.id);
      await t.tap(_k('rail-home'));
      await t.pumpAndSettle();
      // Home is the user space's place: the press mounts it first.
      expect(s.isUserSpaceMounted, isTrue);
      expect(_k('home-page'), findsOneWidget);
      expect(s.sidebarCollapsed, isTrue);
      expect(_activeRail(t), 'home');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a refused Home mount stays in the workspace', (t) async {
      final (s, other) = await _app(t);
      await t.tap(_k('rail-ws-${other.id}'));
      await t.pumpAndSettle();
      await t.runAsync(() => s.addNote('Other draft'));
      final uid = s.notes.firstWhere((n) => n.summary == 'Other draft').uid;
      s.openNoteTab(uid);
      s.startEdit(uid);
      s.draftFor(uid)!.titleController.text = 'Changed';
      s.leaveGuard = () async => DraftChoice.keep;
      await t.pumpAndSettle();
      await t.tap(_k('rail-home'));
      await t.pumpAndSettle();
      // The user kept editing: the mount is refused and nothing moves.
      expect(s.currentSpaceId, other.id);
      expect(s.isUserSpaceMounted, isFalse);
      expect(s.activeTab, DocTab.note(uid));
      expect(_k('home-page'), findsNothing);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a calendar page clears the previous page\'s keyboard rows', (
      t,
    ) async {
      final (s, _) = await _app(t);
      // Home leaves stacked rows and wide columns behind for the keyboard.
      expect(s.nav.homeStacked, isTrue);
      expect(s.nav.rowsOf(KeyNav.homeList), isNotEmpty);
      await t.tap(_k('rail-tasks'));
      await t.pumpAndSettle();
      expect(s.nav.homeStacked, isFalse);
      expect(s.nav.rowsOf(KeyNav.homeList), isNotEmpty);
      await t.tap(_k('rail-events'));
      await t.pumpAndSettle();
      expect(_k('ws-page-calendar'), findsOneWidget);
      // The calendar publishes no rows, so the previous page's are not left
      // for j/k/Enter to move over.
      expect(s.nav.rowsOf(KeyNav.homeList), isEmpty);
      expect(s.nav.cursorEntry(KeyNav.homeList), isNull);
      expect(s.nav.homeColumns, isEmpty);
      expect(s.nav.homeStacked, isFalse);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a docked panel is lit, not the page behind it', (t) async {
      final (s, _) = await _app(t);
      await t.tap(_k('rail-tasks'));
      await t.pumpAndSettle();
      expect(s.sidebarCollapsed, isTrue);
      expect(_activeRail(t), 'tasks');
      // Docking the panel makes its item the one current place; the page is
      // still behind it but no longer the tab.
      await t.tap(_k('rail-settings'));
      await t.pumpAndSettle();
      expect(s.sidebarCollapsed, isFalse);
      expect(_activeRail(t), 'settings');
      expect(t.widget<SectionButton>(_k('rail-tasks')).active, isFalse);
      // Fold it again and the page's own item is marked.
      s.setSidebarCollapsed(true);
      await t.pumpAndSettle();
      expect(_activeRail(t), 'tasks');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('pressing the open panel item folds the panel again', (
      t,
    ) async {
      final (s, _) = await _app(t);
      await t.tap(_k('rail-tasks'));
      await t.pumpAndSettle();
      await t.tap(_k('rail-settings'));
      await t.pumpAndSettle();
      expect(s.section, Section.settings);
      expect(s.sidebarCollapsed, isFalse);
      expect(_activeRail(t), 'settings');
      // As on main: the open section's own icon folds it, leaving the page.
      await t.tap(_k('rail-settings'));
      await t.pumpAndSettle();
      expect(s.sidebarCollapsed, isTrue);
      expect(s.section, Section.settings);
      expect(_activeRail(t), 'tasks');
      // The other panel-only sections toggle the same way.
      await t.tap(_k('rail-settings'));
      await t.pumpAndSettle();
      expect(s.sidebarCollapsed, isFalse);
      await t.tap(_k('rail-settings'));
      await t.pumpAndSettle();
      expect(s.sidebarCollapsed, isTrue);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a workspace avatar is active only in its own workspace', (
      t,
    ) async {
      final (s, other) = await _app(t);
      final avatar = _k('rail-ws-${other.id}');
      expect(avatar, findsOneWidget);
      expect(t.widget<SectionButton>(avatar).active, isFalse);
      await t.tap(avatar);
      await t.pumpAndSettle();
      expect(s.currentSpaceId, other.id);
      expect(t.widget<SectionButton>(avatar).active, isTrue);
      expect(t.widget<SectionButton>(_k('rail-home')).active, isFalse);
      expect(t.widget<SectionButton>(_k('rail-tasks')).active, isFalse);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('the Inbox page keeps the workspace panel behind it', (
      t,
    ) async {
      final (s, _) = await _app(t);
      await t.tap(_k('rail-inbox'));
      await t.pumpAndSettle();
      expect(_k('ws-page-inbox'), findsOneWidget);
      expect(s.sidebarCollapsed, isTrue);
      // A personal section is a page, so the panel stays the workspace's;
      // the rail still marks the Inbox.
      s.setSidebarCollapsed(false);
      await t.pumpAndSettle();
      expect(s.section, Section.projects);
      expect(_k('ws-page-inbox'), findsOneWidget);
      expect(
        find.descendant(of: _k('side-header'), matching: find.text('Planning')),
        findsOneWidget,
      );
      expect(_activeRail(t), 'inbox');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('the palette Go to My Tasks opens the page', (t) async {
      final (s, other) = await _app(t);
      // From the other workspace: the action mounts the user space first.
      await t.tap(_k('rail-ws-${other.id}'));
      await t.pumpAndSettle();
      final c = ActionContext(s, t.element(find.byType(Shell)));
      await buildActions(s).firstWhere((a) => a.id == 'go.my.tasks').run(c);
      await t.pumpAndSettle();
      expect(s.isUserSpaceMounted, isTrue);
      expect(s.workspacePage, WorkspacePage.tasks);
      expect(_k('ws-page-tasks'), findsOneWidget);
      expect(s.sidebarCollapsed, isTrue);
      await t.pump(const Duration(seconds: 1));
    });
  });

  test('a second page press waits for the open in flight', () async {
    final storage = MemoryStorage();
    final c = catalogWithPlanning(storage);
    c.add('Other');
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    await s.load();
    final other = s.spaces.firstWhere((x) => x.id != c.userSpaceId).id;
    await s.switchSpace(other);
    await s.addNote('Other draft');
    final uid = s.notes.firstWhere((n) => n.summary == 'Other draft').uid;
    s.openNoteTab(uid);
    s.startEdit(uid);
    s.draftFor(uid)!.titleController.text = 'Changed';
    var asked = 0;
    final gate = Completer<DraftChoice>();
    s.leaveGuard = () {
      asked++;
      return gate.future;
    };
    // Two presses land while the switch is still asking about the draft.
    final first = s.openPersonalPage(Section.tasks);
    final second = s.openPersonalPage(Section.events);
    await Future<void>.delayed(Duration.zero);
    // One open runs at a time: the second waits for the first rather than
    // entering a switch of its own (and asking a second time).
    expect(asked, 1);
    gate.complete(DraftChoice.discard);
    expect(await first, isTrue);
    expect(await second, isTrue);
    expect(s.isUserSpaceMounted, isTrue);
    // The last press wins.
    expect(s.workspacePage, WorkspacePage.calendar);
  });

  group('the user space has no projects', () {
    testWidgets('Tasks: no Project column or filter', (t) async {
      final (_, _) = await _app(t);
      await t.tap(_k('rail-tasks'));
      await t.pumpAndSettle();
      expect(_k('ws-page-tasks'), findsOneWidget);
      expect(_k('wt-head'), findsOneWidget);
      // The column header is gone (the cell would be empty on every row).
      expect(find.text('Project'), findsNothing);
      // So is the filter section that would list only "No project".
      await t.tap(_k('wt-filter'));
      await t.pumpAndSettle();
      expect(find.text('Project'), findsNothing);
      expect(find.text('No project'), findsNothing);
      expect(find.text('Status'), findsWidgets);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('Calendar renders for the user space', (t) async {
      final (_, _) = await _app(t);
      await t.tap(_k('rail-events'));
      await t.pumpAndSettle();
      expect(_k('ws-page-calendar'), findsOneWidget);
      // Nothing project-shaped on the calendar either.
      expect(find.text('Project'), findsNothing);
      // Its Filter has no Project section holding only "No project".
      await t.tap(_k('cal-filter'));
      await t.pumpAndSettle();
      expect(_k('cal-filter-kind-events'), findsOneWidget);
      // No Project section, whose only choice here would be "No project".
      expect(_k('cal-filter-project-none'), findsNothing);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await t.pump(const Duration(seconds: 1));
    });
  });

  group('the personal calendar is mine only', () {
    testWidgets(
      'another person\'s items stay off my Calendar, not a workspace\'s',
      (t) async {
        final (s, other) = await _app(t);
        final now = DateTime.now();
        final due = ICalDate.date(now.year, now.month, now.day);
        final mine = (await t.runAsync(() => s.addTask('Mine', due: due)))!;
        final theirs = (await t.runAsync(() => s.addTask('Theirs', due: due)))!;
        await t.runAsync(() => s.setAssignee(theirs, 'claude'));
        final myEvent = (await t.runAsync(
          () => s.addEvent('My event', start: now),
        ))!;
        final theirEvent = (await t.runAsync(
          () => s.addEvent('Their event', start: now),
        ))!;
        await t.runAsync(() => s.setAssignee(theirEvent, 'claude'));
        Finder inAgenda(String x) =>
            find.descendant(of: _k('calendar-agenda'), matching: find.text(x));
        s.showPersonalPage(Section.events);
        await t.pumpAndSettle();
        expect(_k('ws-page-calendar'), findsOneWidget);
        // The user space's Calendar is the user's: another person's task and
        // event are not on it.
        expect(_k('agenda-task-$mine'), findsOneWidget);
        expect(_k('agenda-event-row-$myEvent'), findsOneWidget);
        expect(inAgenda('Mine'), findsOneWidget);
        expect(inAgenda('My event'), findsOneWidget);
        expect(inAgenda('Theirs'), findsNothing);
        expect(inAgenda('Their event'), findsNothing);
        expect(_k('calendar-task-$theirs'), findsNothing);
        expect(_k('calendar-event-$theirEvent'), findsNothing);
        // A workspace's Calendar is the whole workspace, mine or not.
        await t.runAsync(() => s.switchSpace(other.id));
        final otherTheirs = (await t.runAsync(
          () => s.addTask('Their chore', due: due),
        ))!;
        await t.runAsync(() => s.setAssignee(otherTheirs, 'claude'));
        s.showWorkspacePage(WorkspacePage.calendar);
        await t.pumpAndSettle();
        expect(_k('ws-page-calendar'), findsOneWidget);
        expect(inAgenda('Their chore'), findsOneWidget);
        await t.pump(const Duration(seconds: 1));
      },
    );
  });

  group('the Inbox page', () {
    testWidgets('shows the open items and captures', (t) async {
      final (s, _) = await _app(t);
      await t.tap(_k('rail-inbox'));
      await t.pumpAndSettle();
      expect(_k('ws-page-inbox'), findsOneWidget);
      expect(_k('inbox-page-capture'), findsOneWidget);
      expect(_k('inbox-page-item-'), findsNothing);
      await t.enterText(_k('inbox-page-capture'), 'Call the printer');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(s.inboxOpen.single.title, 'Call the printer');
      expect(find.text('Call the printer'), findsWidgets);
      await t.pump(const Duration(seconds: 1));
    });
  });
}
