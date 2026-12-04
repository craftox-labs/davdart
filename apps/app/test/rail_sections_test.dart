import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/ui/shell_frame.dart';
import 'package:davdart_app/ui/surface.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Finder _header(String text) =>
    find.descendant(of: _k('side-header'), matching: find.text(text));

/// Tears the app down and lets forui's tooltip hide timers run out.
Future<void> _end(WidgetTester t) async {
  await t.pump(const Duration(seconds: 1));
}

void main() {
  group('rail sections', () {
    testWidgets('Notes keeps the tree and its header actions', (t) async {
      final s = await pumpTasksApp(t, notes: const []);
      expect(s.section, Section.notes);
      expect(_header('Notes'), findsOneWidget);
      expect(find.text('Files'), findsNothing);
      expect(_k('new-note'), findsOneWidget);
      expect(_k('new-folder'), findsOneWidget);
      expect(_k('new-task'), findsNothing);
    });

    testWidgets('each section supplies its own header and actions', (t) async {
      await pumpTasksApp(t, tasks: [mkTask('a')]);
      await t.tap(_k('rail-tasks'));
      await t.pumpAndSettle();
      expect(_header('Tasks'), findsOneWidget);
      expect(_k('new-task'), findsOneWidget);
      expect(_k('new-note'), findsNothing);
      await t.tap(_k('rail-events'));
      await t.pumpAndSettle();
      expect(_header('Events'), findsOneWidget);
      expect(_k('new-event'), findsOneWidget);
      expect(_k('new-task'), findsNothing);
      expect(_k('new-note'), findsNothing);
      await _end(t);
    });

    testWidgets('Events shows an empty state without events', (t) async {
      await pumpTasksApp(t);
      await t.tap(_k('rail-events'));
      await t.pumpAndSettle();
      expect(_k('events-panel'), findsOneWidget);
      expect(find.text('No events yet'), findsOneWidget);
      await _end(t);
    });

    testWidgets('the selection survives collapse, expand and Space reset', (
      t,
    ) async {
      final s = await pumpTasksApp(t, tasks: [mkTask('a')]);
      await t.tap(_k('rail-tasks'));
      await t.pumpAndSettle();
      await t.tap(_k('rail-tasks')); // folds the panel
      await t.pumpAndSettle();
      expect(s.sidebarCollapsed, isTrue);
      expect(s.section, Section.tasks);
      await t.tap(_k('rail-tasks'));
      await t.pumpAndSettle();
      expect(s.sidebarCollapsed, isFalse);
      expect(_k('tasks-view'), findsOneWidget);
      s.setTaskFilter(TaskFilter.all);
      s.keepListSection();
      expect(s.section, Section.tasks);
      s.setSection(Section.settings);
      s.keepListSection();
      expect(s.section, Section.notes);
      await _end(t);
    });

    testWidgets('the section persists per viewer', (t) async {
      final prefs = MemoryStorage();
      await pumpTasksApp(t, prefs: prefs);
      await t.tap(_k('rail-events'));
      await t.pumpAndSettle();
      expect(prefs.read('davdart.section.v1'), 'events');
      final s2 = AppState(
        (await pumpTasksApp(t, prefs: prefs)).source,
        prefs: prefs,
      );
      expect(s2.section, Section.events);
      await _end(t);
    });

    for (final w in [320.0, 600.0, 1280.0]) {
      testWidgets('Tasks and Events panels do not overflow at $w', (t) async {
        final s = await pumpTasksApp(
          t,
          tasks: [
            mkTask('a', days: -1, tags: ['a-long-tag-name']),
          ],
          size: Size(w, 900),
        );
        for (final sec in ['tasks', 'events']) {
          if (w < 880) {
            await t.tap(_k('menu'));
            await t.pumpAndSettle();
            await t.tap(_k('rail-$sec'));
          } else {
            await t.tap(_k('rail-$sec'));
          }
          await t.pumpAndSettle();
          expect(t.takeException(), isNull, reason: '$sec at $w');
          if (w >= 880) continue;
          await t.tap(_k('menu'));
          await t.pumpAndSettle();
          s.setSection(Section.notes);
        }
        await _end(t);
      });
    }
  });

  group('Home on the rail', () {
    final home = _k('rail-home');
    final railTab = _k('rail-tab');

    /// The fill of a rail item marked without joining the panel: the shared
    /// Surface painted in [Tokens.activeItem], like a collapsed section.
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
      // Marked as the current place, never as a tab joined to the panel.
      expect(t.widget<SectionButton>(home).active, isTrue);
      expect(find.descendant(of: home, matching: railTab), findsNothing);
      expect(fillOf(t, home), Tokens.light.activeItem);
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
      expect(s.section, Section.notes);
      await t.tap(home);
      await t.pumpAndSettle();
      expect(s.atHome, isTrue);
      expect(s.sidebarCollapsed, isTrue);
      expect(t.widget<SectionButton>(home).active, isTrue);
      // The folded panel's section is not lit as well.
      expect(t.widget<SectionButton>(_k('rail-notes')).active, isFalse);
      expect(fillOf(t, _k('rail-notes')), isNull);
      await _end(t);
    });

    testWidgets('unfolding lights the reopened section again', (t) async {
      final s = await pumpTasksApp(
        t,
        tasks: [mkTask('a')],
        size: const Size(1400, 900),
      );
      await t.tap(home);
      await t.pumpAndSettle();
      expect(t.widget<SectionButton>(_k('rail-notes')).active, isFalse);
      await t.tap(_k('rail-notes'));
      await t.pumpAndSettle();
      expect(s.sidebarCollapsed, isFalse);
      expect(t.widget<SectionButton>(_k('rail-notes')).active, isTrue);
      expect(
        find.descendant(of: _k('rail-notes'), matching: railTab),
        findsOneWidget,
      );
      await _end(t);
    });

    testWidgets('another rail press reopens its section over Home', (t) async {
      final s = await pumpTasksApp(
        t,
        tasks: [mkTask('a')],
        size: const Size(1400, 900),
      );
      await t.tap(home);
      await t.pumpAndSettle();
      expect(s.sidebarCollapsed, isTrue);
      await t.tap(_k('rail-tasks'));
      await t.pumpAndSettle();
      expect(s.sidebarCollapsed, isFalse);
      expect(s.section, Section.tasks);
      expect(_header('Tasks'), findsOneWidget);
      // The panel is peek-only: the main area stays Home.
      expect(s.atHome, isTrue);
      // Home is not lit while another section's panel shows.
      expect(t.widget<SectionButton>(home).active, isFalse);
      expect(find.descendant(of: home, matching: railTab), findsNothing);
      expect(
        find.descendant(of: _k('rail-tasks'), matching: railTab),
        findsOneWidget,
      );
      // Home folds the panel; the same section's press reopens it.
      await t.tap(home);
      await t.pumpAndSettle();
      expect(s.sidebarCollapsed, isTrue);
      await t.tap(_k('rail-tasks'));
      await t.pumpAndSettle();
      expect(s.sidebarCollapsed, isFalse);
      expect(s.section, Section.tasks);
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
      expect(_header('Notes'), findsOneWidget);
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
    test('a hidden mounted workspace keeps its lit Projects entry', () {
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

      final projects = workspaceRailEntries(s).where((d) => d.id == 'projects');

      expect(projects, hasLength(1));
      expect(projects.single.label, 'Calendar');
      expect(c.spaces.last.hidden, isTrue);
    });

    test(
      'The user space mounted keeps a Projects entry with the folder icon',
      () {
        final storage = MemoryStorage();
        final c = catalogWithPlanning(storage);
        final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
        expect(s.isUserSpaceMounted, isTrue);

        final projects = railEntries(s)
            .where((d) => d.section == Section.projects);

        expect(projects, hasLength(1));
        expect(projects.single.workspaceAvatar, isFalse);
        expect(projects.single.id, 'projects');
      },
    );

    testWidgets(
      'the phone strip lights Projects for the user space even when folded',
      (t) async {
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

        expect(_k('rail-projects'), findsOneWidget);
        final button = t.widget<SectionButton>(_k('rail-projects'));
        expect(button.active, isTrue);
        expect(button.avatarName, isNull);
        await _end(t);
      },
    );
  });

  group('User-space rail with another workspace mounted', () {
    const ids = ['home', 'inbox', 'notes', 'tasks', 'events'];

    testWidgets('all five entries stay and borrow no counts', (t) async {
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
      expect(s.isUserSpaceMounted, isFalse);

      expect(railEntries(s).where(isUserSection).map((d) => d.id), ids);
      expect(phoneRailEntries(s).where(isUserSection).map((d) => d.id), ids);

      // The mounted workspace has an Inbox item and an unseen task, but
      // neither may mark the user-space group's rail buttons. A calendar-only Space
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
      expect(t.widget<SectionButton>(_k('rail-inbox')).badge, 0);
      expect(t.widget<SectionButton>(_k('rail-tasks')).dot, isFalse);
      await _end(t);
    });
  });
}
