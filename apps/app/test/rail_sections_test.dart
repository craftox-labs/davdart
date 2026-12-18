import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/tab_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/ui/shell_frame.dart';
import 'package:davdart_app/ui/surface.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

/// Tears the app down and lets forui's tooltip hide timers run out.
Future<void> _end(WidgetTester t) async {
  await t.pump(const Duration(seconds: 1));
}

void main() {
  group('navigating away from Account or Settings', () {
    testWidgets('switching main tabs brings back the Projects panel', (
      t,
    ) async {
      final s = await pumpHomeApp(t);
      final project = DocTab.project(testProjectUid);
      // The project's tab is the active one to begin with.
      for (final from in [Section.account, Section.settings]) {
        s.setSection(from);
        await s.activateTab(null);
        await t.pumpAndSettle();
        expect(s.section, Section.projects, reason: '${from.name} to home');
        s.setSection(from);
        await s.activateTab(project);
        await t.pumpAndSettle();
        expect(s.section, Section.projects, reason: '${from.name} to tab');
      }
      await _end(t);
    });

    testWidgets('a reload opens the Projects panel, not Account or Settings', (
      t,
    ) async {
      final prefs = MemoryStorage();
      for (final from in [Section.account, Section.settings]) {
        prefs.write('davdart.section.v1', from.name);
        final s = await pumpTasksApp(t, prefs: prefs);
        expect(s.section, Section.projects, reason: from.name);
      }
      await _end(t);
    });

    testWidgets('a page restores the Projects panel, unfolded or not', (
      t,
    ) async {
      final s = await pumpTasksApp(t);
      for (final from in [Section.account, Section.settings]) {
        s.setSection(from);
        await t.pumpAndSettle();
        s.showWorkspacePage(WorkspacePage.tasks);
        await t.pumpAndSettle();
        expect(s.section, Section.projects, reason: from.name);
        s.setSection(from);
        s.showMyWork();
        expect(s.section, Section.projects, reason: from.name);
        s.setSection(from);
        s.showInbox();
        expect(s.section, Section.projects, reason: from.name);
      }
      await _end(t);
    });
  });

  group('Home on the rail', () {
    final home = _k('rail-home');
    final railTab = _k('rail-tab');

    /// The fill of a rail item's idle Surface: null while the item is not
    /// active (the highlight is the joined tab, not a plain fill).
    Color? fillOf(WidgetTester t, Finder item) {
      final box = t.widget<DecoratedBox>(
        find
            .descendant(
              of: find.descendant(of: item, matching: find.byType(Surface)),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      return (box.decoration as BoxDecoration).color;
    }

    testWidgets('a press shows Home, folds the panel and marks Home', (
      t,
    ) async {
      final prefs = MemoryStorage();
      final s = await pumpTasksApp(t, tasks: [mkTask('a')], prefs: prefs);
      s.openTaskTab('a');
      await t.pumpAndSettle();
      expect(s.atHome, isFalse);
      expect(s.sidebarCollapsed, isFalse);
      await t.tap(home);
      await t.pumpAndSettle();
      expect(s.activeTab, isNull);
      expect(s.atHome, isTrue);
      expect(_k('home-page'), findsOneWidget);
      expect(s.sidebarCollapsed, isTrue);
      expect(_k('side-header'), findsNothing);
      expect(prefs.read('davdart.sidebar.collapsed.v1'), 'true');
      // Marked as the current place, with the same joined tab as every other
      // rail item.
      expect(t.widget<SectionButton>(home).active, isTrue);
      expect(find.descendant(of: home, matching: railTab), findsOneWidget);
      // No other item paints one beside it.
      expect(railTab, findsOneWidget);
      // Already Home with the panel folded: a second press changes nothing.
      await t.tap(home);
      await t.pumpAndSettle();
      expect(s.atHome, isTrue);
      expect(s.sidebarCollapsed, isTrue);
      await _end(t);
    });

    testWidgets('the folded panel stays folded when an item opens', (t) async {
      final s = await pumpTasksApp(
        t,
        tasks: [mkTask('a')],
        size: const Size(1400, 900),
      );
      await t.tap(home);
      await t.pumpAndSettle();
      expect(s.sidebarCollapsed, isTrue);
      s.openTaskTab('a');
      await t.pumpAndSettle();
      expect(s.activeTab, isNotNull, reason: 'the item page opens');
      expect(s.sidebarCollapsed, isTrue, reason: 'the panel stays folded');
      expect(t.widget<SectionButton>(home).active, isFalse);
      await _end(t);
    });

    testWidgets('the folded state persists', (t) async {
      final prefs = MemoryStorage();
      await pumpTasksApp(t, prefs: prefs, size: const Size(1400, 900));
      await t.tap(home);
      await t.pumpAndSettle();
      final again = AppState(
        (await pumpTasksApp(
          t,
          prefs: prefs,
          size: const Size(1400, 900),
        )).source,
        prefs: prefs,
      );
      expect(again.sidebarCollapsed, isTrue);
      await _end(t);
    });

    testWidgets('folded at Home, only Home is lit', (t) async {
      final s = await pumpTasksApp(
        t,
        tasks: [mkTask('a')],
        size: const Size(1400, 900),
      );
      await t.tap(home);
      await t.pumpAndSettle();
      expect(s.atHome, isTrue);
      expect(s.sidebarCollapsed, isTrue);
      expect(t.widget<SectionButton>(home).active, isTrue);
      // The folded panel's section is not lit as well.
      expect(t.widget<SectionButton>(_k('rail-projects')).active, isFalse);
      expect(fillOf(t, _k('rail-projects')), isNull);
      await _end(t);
    });

    testWidgets('reaching Home another way leaves the panel alone', (t) async {
      final s = await pumpTasksApp(
        t,
        tasks: [mkTask('a')],
        size: const Size(1400, 900),
      );
      s.openTaskTab('a');
      await t.pumpAndSettle();
      // The tab strip's fixed Home tab.
      await t.tap(_k('tab-home'));
      await t.pumpAndSettle();
      expect(s.atHome, isTrue);
      expect(s.sidebarCollapsed, isFalse);
      expect(_k('projects-view'), findsOneWidget);
      // The palette and 'Go to' route: AppState.showHome.
      s.openTaskTab('a');
      await t.pumpAndSettle();
      s.showHome();
      await t.pumpAndSettle();
      expect(s.atHome, isTrue);
      expect(s.sidebarCollapsed, isFalse);
      // A panel folded earlier also stays folded.
      s.setSidebarCollapsed(true);
      await t.pumpAndSettle();
      s.openTaskTab('a');
      await t.pumpAndSettle();
      s.showHome();
      await t.pumpAndSettle();
      expect(s.sidebarCollapsed, isTrue);
      await _end(t);
    });

    testWidgets('narrow: a press closes the menu and shows Home', (t) async {
      final prefs = MemoryStorage();
      final s = await pumpTasksApp(
        t,
        tasks: [mkTask('a')],
        prefs: prefs,
        size: const Size(500, 900),
      );
      s.openTaskTab('a');
      await t.pumpAndSettle();
      await t.tap(_k('menu'));
      await t.pumpAndSettle();
      await t.tap(home);
      await t.pumpAndSettle();
      expect(s.atHome, isTrue);
      expect(_k('home-page'), findsOneWidget);
      expect(_k('side-menu'), findsNothing);
      // No docked panel: the phone writes no fold pref.
      expect(s.sidebarCollapsed, isFalse);
      expect(prefs.read('davdart.sidebar.collapsed.v1'), isNull);
      await _end(t);
    });
  });

  group('rail reaches every mounted workspace', () {
    test('a hidden mounted workspace keeps its avatar entry', () {
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage);
      c.spaces.add(
        SpaceInfo(
          'srv-cal',
          'Calendar',
          source: const Source(
            collection: 'tm/cal/',
            components: ComponentSet(notes: false, tasks: true, events: true),
          ),
        ),
      );
      c.select('srv-cal');
      // The panel refuses to hide the open Space; a hide set before it was
      // mounted is the state this entry still has to handle.
      final at = c.spaces.indexWhere((sp) => sp.id == 'srv-cal');
      c.spaces[at] = c.spaces[at].withHidden(true);
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);

      final projects = workspaceRailEntries(s)
          .where((d) => d.id == 'ws-srv-cal');

      expect(projects, hasLength(1));
      expect(projects.single.label, 'Calendar');
      expect(c.spaces.last.hidden, isTrue);
    });

    test('The user space is never an avatar, with no extra Projects entry', () {
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage);
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);

      final projects = railEntries(s)
          .where((d) => d.section == Section.projects && !d.workspaceAvatar);

      expect(projects, isEmpty);
      expect(
        railEntries(s).map((d) => d.workspaceId),
        isNot(contains(c.userSpaceId)),
      );
    });

    testWidgets('the phone strip has no Projects entry for the user space', (
      t,
    ) async {
      t.view.physicalSize = const Size(500, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage);
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      await s.load();
      s.setSection(Section.projects);
      s.setSidebarCollapsed(true);
      await t.pumpWidget(DavdartApp(state: s));
      await t.pumpAndSettle();
      await t.tap(_k('menu'));
      await t.pumpAndSettle();

      expect(_k('rail-projects'), findsNothing);
      await _end(t);
    });
  });

  group('Home with another workspace mounted', () {
    const ids = ['home'];

    testWidgets('Home stays and borrows no counts', (t) async {
      t.view.physicalSize = const Size(1400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage);
      c.spaces.add(
        SpaceInfo(
          'srv-cal',
          'Calendar',
          source: const Source(
            collection: 'tm/cal/',
            components: ComponentSet(notes: false, tasks: true, events: true),
          ),
        ),
      );
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      await s.load();
      expect(await s.switchSpace('srv-cal'), isTrue);
      expect(s.supportsNotes, isFalse);

      expect(railEntries(s).where(isHomeEntry).map((d) => d.id), ids);

      // The mounted workspace has an Inbox item and an unseen task; its
      // Inbox count is Home's, never a per-Space one. A calendar-only Space
      // cannot load notes, so its counts are placed in the loaded session.
      s.session.inboxNotes['i-agent'] = buildInboxNote(
        uid: 'i-agent',
        title: 'From cod',
        body: '',
        recipient: 'tm',
        from: 'cod',
        reason: InboxReason.mention,
        now: DateTime.now().toUtc(),
      );
      s.session.tasks = [
        Task(
          uid: 't-agent',
          summary: 'From cod',
          extraLines: const [
            'X-DAVDART-CREATOR:cod',
            'X-DAVDART-CREATOR-KIND:human',
          ],
          lastModified: DateTime.now().toUtc(),
        ),
      ];
      s.notifyListeners();
      expect(s.inboxCount, greaterThan(0));
      expect(s.sectionHasUnseen(Section.tasks), isTrue);

      await t.pumpWidget(DavdartApp(state: s));
      await t.pumpAndSettle();
      for (final id in ids) {
        expect(_k('rail-$id'), findsOneWidget, reason: id);
      }
      expect(t.widget<SectionButton>(_k('rail-home')).badge, 0);
      await _end(t);
    });
  });
}
