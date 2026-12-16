import 'package:davdart_app/state/nav_history.dart';
import 'package:davdart_app/state/app_state.dart' show AppState, Section;
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/tab_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:flutter/widgets.dart';
import 'package:davdart/davdart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/ui/sidebar.dart' show phoneMenuHasPanel;

import 'catalog_helper.dart';
import 'tasks_helper.dart';

const _a = DocTab.task('a');
const _b = DocTab.task('b');
const _c = DocTab.note('c');
const _pa = NavPlace.tab(_a);
const _pb = NavPlace.tab(_b);
const _pc = NavPlace.tab(_c);

Finder _k(String k) => find.byKey(Key(k));

void main() {
  setUp(() {
    personalSections = true;
    workspaceListPages = true;
    projectCalendarTab = true;
  });
  tearDown(() {
    personalSections = false;
    workspaceListPages = false;
    projectCalendarTab = false;
  });
  group('NavHistory', () {
    test('push and pop come back newest first', () {
      final h = NavHistory()..push(_pa);
      h.push(_pb);
      expect(h.pop((_) => true), _pb);
      expect(h.pop((_) => true), _pa);
      expect(h.pop((_) => true), isNull);
    });

    test('the same page twice in a row is kept once', () {
      final h = NavHistory()
        ..push(_pa)
        ..push(_pa);
      expect(h.entries, [_pa]);
    });

    test('pop skips pages that are gone', () {
      final h = NavHistory()
        ..push(_pa)
        ..push(_pb)
        ..push(_pc);
      expect(h.pop((p) => p.tab == _a), _pa);
      expect(h.isEmpty, isTrue);
    });

    test('prune, remove and clear', () {
      final h = NavHistory()
        ..push(_pa)
        ..push(_pb)
        ..push(_pc);
      h.prune((p) => p.tab != _b);
      expect(h.entries, [_pa, _pc]);
      h.remove(_a);
      expect(h.entries, [_pc]);
      h.clear();
      expect(h.isEmpty, isTrue);
    });

    test('the limit drops the oldest', () {
      final h = NavHistory(limit: 2)
        ..push(_pa)
        ..push(_pb)
        ..push(_pc);
      expect(h.entries, [_pb, _pc]);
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
      expect(s.canNavBack, isFalse);
      await s.openParentOf('kid');
      await t.pumpAndSettle();
      expect(s.activeTab, const DocTab.note('plans'));
      expect(s.canNavBack, isTrue);
      await t.tap(_k('bar-back'));
      await t.pumpAndSettle();
      expect(s.activeTab, const DocTab.task('kid'));
      expect(s.canNavBack, isFalse);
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
      expect(s.canNavBack, isFalse);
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

    testWidgets('a project opened from the menu stacks the item', (t) async {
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
      s.openProjectTab('proj');
      await t.pumpAndSettle();
      expect(s.activeTab, const DocTab.project('proj'));
      await t.tap(_k('bar-back'));
      await t.pumpAndSettle();
      expect(s.activeTab, const DocTab.task('kid'));
    });

    testWidgets('item to list to Home: Back retraces the places', (t) async {
      final s = await pumpTasksApp(t, notes: notes, tasks: tasks, size: size);
      s.showPersonalPage(Section.tasks);
      await t.pumpAndSettle();
      expect(s.workspacePage, WorkspacePage.tasks);
      // Home is the fallback and is never stacked.
      expect(s.canNavBack, isFalse);
      await s.openTask('other');
      await t.pumpAndSettle();
      expect(s.activeTab, const DocTab.task('other'));
      expect(s.canNavBack, isTrue);
      // Back: the item to the list it was opened from.
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(s.activeTab, isNull);
      expect(s.workspacePage, WorkspacePage.tasks);
      // Back: the list to Home.
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(s.activeTab, isNull);
      expect(s.workspacePage, isNull);
      expect(s.atHomePlace, isTrue);
      expect(s.canNavBack, isFalse);
    });

    testWidgets('a page remembers its folder scope across an item', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          Note(uid: 'f', summary: 'Folder', categories: [folderTag]),
          ...notes,
        ],
        tasks: tasks,
        size: size,
      );
      s.showPersonalPage(Section.notes);
      s.openFolder('f');
      await s.openNote('plans');
      await t.pumpAndSettle();
      expect(s.navBack(), isTrue);
      await t.pumpAndSettle();
      expect(s.workspacePage, WorkspacePage.notes);
      expect(s.scopeUid, 'f');
    });

    testWidgets('Inbox detail: Back goes to the list, then Home', (t) async {
      final s = await pumpTasksApp(t, notes: notes, tasks: tasks, size: size);
      s.showPersonalPage(Section.inbox);
      // Stand in for an open detail: the stack and the stale uid both count.
      s.navHistory.push(s.currentPlace);
      s.inboxDetailUid = 'gone';
      // The detail's item does not exist: it is not a place to return to,
      // and the detail is not shown.
      expect(s.shownInboxDetail, 'gone');
      expect(s.navBack(), isTrue);
      expect(s.inboxDetailUid, isNull);
      expect(s.workspacePage, WorkspacePage.inbox);
    });

    testWidgets('a deleted folder scope is not a place to return to', (
      t,
    ) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          Note(uid: 'f', summary: 'Folder', categories: [folderTag]),
          ...notes,
        ],
        tasks: tasks,
        size: size,
      );
      s.showPersonalPage(Section.notes);
      s.openFolder('f');
      s.navHistory.push(s.currentPlace);
      // Same page, scope gone: restoring would change nothing.
      await t.runAsync(() => s.deleteNote('f'));
      await t.pumpAndSettle();
      expect(s.canNavBack, isFalse);
    });

    testWidgets('showing Home starts a fresh stack', (t) async {
      final s = await pumpTasksApp(t, notes: notes, tasks: tasks, size: size);
      s.showPersonalPage(Section.tasks);
      await s.openTask('other');
      expect(s.canNavBack, isTrue);
      s.showHome();
      expect(s.navHistory.isEmpty, isTrue);
      expect(s.canNavBack, isFalse);
    });

    testWidgets('wide never stacks places', (t) async {
      final s = await pumpTasksApp(t, notes: notes, tasks: tasks);
      s.showPersonalPage(Section.tasks);
      await s.openTask('other');
      await t.pumpAndSettle();
      expect(s.navHistory.isEmpty, isTrue);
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
      // The top bar never shows a back arrow (the bottom bar owns Back).
      expect(find.byKey(const Key('nav-back')), findsNothing);
    });
  });

  test('a Space switch starts a fresh stack', () async {
    final storage = MemoryStorage();
    final c = catalogWithPlanning(storage);
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    await s.load();
    s.narrow = true;
    await s.createSpace('Other');
    await s.switchSpace('planning');
    await s.addNote('Ship');
    final uid = s.notes.firstWhere((n) => n.summary == 'Ship').uid;
    s.showWorkspacePage(WorkspacePage.tasks);
    await s.openNote(uid);
    expect(s.canNavBack, isTrue);
    await s.switchSpace(s.spaces.firstWhere((x) => x.name == 'Other').id);
    expect(s.navHistory.isEmpty, isTrue);
    expect(s.canNavBack, isFalse);
  });

  test(
    'the phone strip lists the wide rail destinations, from one source',
    () async {
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage);
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      await s.load();
      final wide = [for (final d in railEntries(s)) d.id];
      final phone = [for (final d in phoneRailEntries(s)) d.id];
      // The same list: no personal Projects entry.
      expect(phone, wide);
      // The user space has a Projects panel like any workspace.
      expect(phoneMenuHasPanel(s), isTrue);
    },
  );
}
