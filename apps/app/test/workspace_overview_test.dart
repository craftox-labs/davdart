import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/surface.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:davdart_app/ui/count_badge.dart' show CountBadge;
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Note _f(String uid, String name, {String? parent, bool container = false}) =>
    Note(
      uid: uid,
      summary: name,
      parentUid: parent,
      categories: [folderTag, if (container) projectsTag],
    );

final _notes = [
  _f('c', 'Projects', container: true),
  _f('a', 'Alpha', parent: 'c'),
  _f('b', 'Beta', parent: 'c'),
  _f('e', 'Empty', parent: 'c'),
];

Future<AppState> _app(
  WidgetTester t, {
  Size size = const Size(1700, 900),
  bool viaPanel = true,
}) async {
  final s = await pumpTasksApp(
    t,
    notes: _notes,
    size: size,
    tasks: [
      mkTask('a1', parent: 'a', days: 2),
      mkTask('a2', parent: 'a', days: -1),
      mkTask('b1', parent: 'b', status: 'COMPLETED'),
      mkTask('loose', days: 4),
    ],
    events: [mkEvent('ev', summary: 'Kickoff', days: 1, parent: 'a')],
  );
  await s.activateTab(null);
  if (viaPanel) {
    s.setSection(Section.projects);
    await t.pumpAndSettle();
    await t.tap(_k('projects-all'));
  } else {
    s.showWorkspacePage(WorkspacePage.overview);
  }
  await t.pumpAndSettle();
  return s;
}

String _text(WidgetTester t, String key) {
  final w = t.widget(_k(key));
  return w is CountBadge ? '${w.count}' : (w as Text).data!;
}

bool _lit(WidgetTester t, String key) => t
    .widget<Surface>(
      find.descendant(of: _k(key), matching: find.byType(Surface)),
    )
    .selected;

void main() {
  setUp(() {
    workspaceListPages = true;
    projectCalendarTab = true;
  });
  tearDown(() {
    workspaceListPages = false;
    projectCalendarTab = false;
  });

  figures();
  homeTab();
  userSpaceAndRecurring();
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() => LocalZone.use(null));

  group('workspace overview', () {
    testWidgets('stat tiles open their page', (t) async {
      final s = await _app(t);
      await t.tap(_k('ws-tile-tasks-go'));
      await t.pumpAndSettle();
      expect(s.workspacePage, WorkspacePage.tasks);
      s.showWorkspacePage(WorkspacePage.overview);
      await t.pumpAndSettle();
      await t.tap(_k('ws-tile-rate-go'));
      await t.pumpAndSettle();
      expect(s.workspacePage, WorkspacePage.tasks);
      s.showWorkspacePage(WorkspacePage.overview);
      await t.pumpAndSettle();
      await t.tap(_k('ws-tile-events-go'));
      await t.pumpAndSettle();
      expect(s.workspacePage, WorkspacePage.calendar);
      s.showWorkspacePage(WorkspacePage.overview);
      await t.pumpAndSettle();
      // Projects stays on the page (scrolls to Portfolio).
      await t.tap(_k('ws-tile-projects-go'));
      await t.pumpAndSettle();
      expect(s.workspacePage, WorkspacePage.overview);
    });

    testWidgets('header, stat strip and portfolio rows', (t) async {
      final s = await _app(t);
      expect(s.workspacePage, WorkspacePage.overview);
      expect(_k('ws-overview'), findsOneWidget);
      // The shared page header names the workspace once.
      expect(_k('ws-title'), findsNothing);
      expect(_k('ws-subtitle'), findsNothing);
      expect(_k('ws-new-project'), findsNothing);
      expect(_text(t, 'page-title'), 'Overview');
      expect(_text(t, 'ws-tile-projects-value'), '3');
      expect(_text(t, 'ws-tile-projects-caption'), '1 completed');
      expect(_text(t, 'ws-tile-tasks-value'), '4');
      expect(_text(t, 'ws-tile-tasks-caption'), '3 open');
      expect(_text(t, 'ws-tile-rate-value'), '25%');
      expect(_text(t, 'ws-tile-events-value'), '1');
      expect(_text(t, 'ws-open-a'), '2');
      expect(_text(t, 'ws-overdue-a'), '1');
      expect(_text(t, 'ws-due-e'), '—');
      expect(_text(t, 'ws-percent-b'), '100%');
      expect(
        find.descendant(
          of: _k('ws-health-a'),
          matching: find.text('Not started'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _k('ws-health-b'), matching: find.text('Done')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _k('ws-health-e'),
          matching: find.text('No tasks yet'),
        ),
        findsOneWidget,
      );
      expect(_text(t, 'ws-count-done'), '1');
      expect(_text(t, 'ws-share-done'), '25%');
      expect(
        find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith(
                'ws-upcoming-e-ev-',
              ),
        ),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('wide: tiles, About and Portfolio on two thirds, the rest '
        'beside', (t) async {
      await _app(t);
      final tiles = t.getRect(_k('ws-tile-projects'));
      final about = t.getRect(_k('ws-about'));
      final folio = t.getRect(_k('ws-portfolio'));
      final status = t.getRect(_k('ws-by-status'));
      final next = t.getRect(_k('ws-upcoming'));
      expect(tiles.left, folio.left);
      expect(tiles.bottom, lessThan(about.top));
      expect(about.left, folio.left);
      expect(about.bottom, lessThan(folio.top));
      expect(folio.width / status.width, closeTo(7 / 5, 0.1));
      expect(status.left, greaterThan(folio.right));
      expect(status.left, next.left);
      expect(next.top, greaterThan(status.bottom));
      expect(status.top, closeTo(tiles.top, 0.5));
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('the four tiles fill the left column; title lines up', (
      t,
    ) async {
      await _app(t);
      final folio = t.getRect(_k('ws-portfolio'));
      final ids = ['projects', 'tasks', 'rate', 'events'];
      final rects = [for (final i in ids) t.getRect(_k('ws-tile-$i'))];
      expect(rects.first.left, folio.left);
      expect(rects.last.right, closeTo(folio.right, 0.5));
      expect({for (final r in rects) r.width.round()}.length, 1);
      expect({for (final r in rects) r.height.round()}.length, 1);
      expect(
        t.getRect(find.byKey(const Key('page-title'))).left,
        closeTo(folio.left, 0.5),
      );
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a card title sits about the side inset below the top edge', (
      t,
    ) async {
      await _app(t);
      final inset = Tokens.light.space.cardInset;
      for (final (card, title) in [
        ('ws-about', 'ABOUT'),
        ('ws-by-status', 'TASKS BY STATUS'),
        ('ws-portfolio', 'PORTFOLIO'),
        ('ws-upcoming', 'UPCOMING'),
      ]) {
        final top =
            t.getTopLeft(find.text(title)).dy - t.getTopLeft(_k(card)).dy;
        expect(top, closeTo(inset, 4), reason: title);
      }
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('wide: the tiles\' titles sit on the cards\' title line', (
      t,
    ) async {
      await _app(t);
      final card = t.getTopLeft(find.text('TASKS BY STATUS')).dy;
      const titles = {
        'ws-tile-projects': 'PROJECTS',
        'ws-tile-tasks': 'TASKS',
        'ws-tile-rate': 'COMPLETION RATE',
        'ws-tile-events': 'EVENTS THIS WEEK',
      };
      for (final MapEntry(key: tile, value: title) in titles.entries) {
        expect(
          t
              .getTopLeft(
                find.descendant(of: _k(tile), matching: find.text(title)),
              )
              .dy,
          closeTo(card, 1),
          reason: title,
        );
      }
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('phone: one gap between tiles, cards and columns', (t) async {
      await _app(t, size: const Size(390, 900), viaPanel: false);
      expect(t.takeException(), isNull);
      final gap = Tokens.light.phone.space.cardGap;
      Rect r(String k) => t.getRect(_k(k));
      final tiles = [
        for (final i in ['projects', 'tasks', 'rate', 'events'])
          r('ws-tile-$i'),
      ];
      // 2 x 2 tiles: the horizontal and the vertical gap are the card gap.
      expect(tiles[1].left - tiles[0].right, closeTo(gap, 0.5));
      expect(tiles[3].left - tiles[2].right, closeTo(gap, 0.5));
      expect(tiles[2].top - tiles[0].bottom, closeTo(gap, 0.5));
      // Down the page: tiles, About, Portfolio, then the stacked second
      // column, every neighbouring pair one gap apart.
      final stack = [
        tiles[2],
        if (t.any(find.byKey(const Key('ws-loose')))) r('ws-loose'),
        r('ws-about'),
        r('ws-portfolio'),
        r('ws-by-status'),
        r('ws-upcoming'),
      ];
      for (var i = 1; i < stack.length; i++) {
        expect(
          stack[i].top - stack[i - 1].bottom,
          closeTo(gap, 0.5),
          reason: 'between item ${i - 1} and $i',
        );
      }
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a long project name is cut and the columns never overlap', (
      t,
    ) async {
      final long = 'L' * 60;
      final s = await pumpTasksApp(
        t,
        size: const Size(1700, 900),
        notes: [
          _f('c', 'Projects', container: true),
          _f('x', long, parent: 'c'),
        ],
        tasks: [mkTask('x1', parent: 'x', days: 2)],
      );
      await s.activateTab(null);
      s.showWorkspacePage(WorkspacePage.overview);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      final name = t.getRect(find.byKey(const Key('ws-project-x')));
      final open = t.getRect(_k('ws-open-x'));
      final overdue = t.getRect(_k('ws-overdue-x'));
      final due = t.getRect(_k('ws-due-x'));
      final pill = t.getRect(_k('ws-health-x'));
      final pct = t.getRect(_k('ws-percent-x'));
      expect(pill.right, lessThan(pct.left));
      expect(pct.right + 24, lessThanOrEqualTo(open.left + 0.5));
      expect(open.right, lessThan(overdue.left));
      expect(overdue.right, lessThan(due.left));
      expect(due.right, lessThanOrEqualTo(name.right));
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('around the breakpoint nothing overflows and the side column '
        'keeps its minimum', (t) async {
      for (final w in [1500.0, 1280.0, 1100.0, 1000.0, 960.0, 900.0, 800.0]) {
        await _app(t, size: Size(w, 900), viaPanel: false);
        expect(t.takeException(), isNull, reason: 'width $w');
        final status = t.getRect(_k('ws-by-status'));
        final folio = t.getRect(_k('ws-portfolio'));
        if (status.left > folio.right) {
          expect(status.width, greaterThanOrEqualTo(320), reason: 'width $w');
        }
        expect(folio.width, greaterThan(0));
      }
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('pressable rows and buttons show the click cursor', (t) async {
      await _app(t);
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      Future<MouseCursor?> over(Finder f) async {
        await mouse.moveTo(t.getCenter(f));
        await t.pump();
        return RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1);
      }

      expect(await over(_k('ws-project-a')), SystemMouseCursors.click);
      expect(await over(_k('rail-projects')), SystemMouseCursors.click);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a project row opens its tab', (t) async {
      final s = await _app(t);
      await t.tap(_k('ws-project-b'));
      await t.pumpAndSettle();
      expect(s.mainProjectUid, 'b');
      expect(s.workspacePage, isNull);
      expect(_k('ws-overview'), findsNothing);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('narrow width does not overflow', (t) async {
      await _app(t, size: const Size(360, 800), viaPanel: false);
      expect(t.takeException(), isNull);
      expect(_k('ws-summary-a'), findsOneWidget);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('no projects shows the empty state', (t) async {
      final s = await pumpTasksApp(t);
      await s.activateTab(null);
      s.showWorkspacePage(WorkspacePage.overview);
      await t.pumpAndSettle();
      expect(_k('ws-portfolio-empty'), findsOneWidget);
      expect(_k('ws-by-status-empty'), findsOneWidget);
      await t.pump(const Duration(seconds: 1));
    });
  });

  group('workspace pages', () {
    testWidgets('the header switcher moves between the pages', (t) async {
      final s = await _app(t);
      expect(_lit(t, 'projects-all'), isTrue);
      // The panel keeps only the Overview row and the projects.
      expect(_k('ws-nav-tasks'), findsNothing);
      expect(_k('ws-tab-overview'), findsOneWidget);
      await t.tap(_k('ws-tab-tasks'));
      await t.pumpAndSettle();
      expect(s.workspacePage, WorkspacePage.tasks);
      expect(_k('ws-tab-tasks'), findsOneWidget);
      expect(_lit(t, 'projects-all'), isFalse);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('Calendar and Notes are pages, not tabs', (t) async {
      final s = await _app(t);
      final tabs = s.tabs.length;
      for (final p in ['calendar', 'notes']) {
        await t.tap(_k('ws-tab-$p'));
        await t.pumpAndSettle();
        expect(_k('ws-page-$p'), findsOneWidget);
        expect(_k('placeholder-ws-$p'), findsNothing);
        expect(find.text('Coming soon'), findsNothing);
        expect(s.tabs.length, tabs);
      }
      expect(find.text('Every note across 3 projects'), findsNothing);
      await t.tap(_k('projects-all'));
      await t.pumpAndSettle();
      expect(_k('ws-overview'), findsOneWidget);
      expect(s.tabs.length, tabs);
      await t.pump(const Duration(seconds: 1));
    });
  });
}

void _figuresMatchWorkspace(WidgetTester t) {
  // 7 live tasks (the canceled one is left out) plus 3 status notes; 2 done.
  // The Tasks tile counts the tasks alone (it opens the tasks-only page).
  expect(_text(t, 'ws-tile-tasks-value'), '7');
  expect(_text(t, 'ws-tile-tasks-caption'), '5 open');
  expect(_text(t, 'ws-tile-rate-value'), '20%');
  expect(_text(t, 'ws-tile-projects-value'), '3');
  expect(_text(t, 'ws-open-a'), '3');
  expect(_text(t, 'ws-open-b'), '2');
}

Note _item(String uid, String? parent, String status) => Note(
  uid: uid,
  summary: uid,
  parentUid: parent,
  description: 'status: $status\n\nx',
);

void figures() {
  group('workspace figures', () {
    Future<AppState> seeded(WidgetTester t) async {
      final s = await pumpTasksApp(
        t,
        size: const Size(1700, 900),
        notes: [
          ..._notes,
          _item('n1', 'a', 'doing'),
          _item('n2', 'b', 'review'),
          _item('n3', null, 'todo'),
        ],
        tasks: [
          mkTask('a1', parent: 'a', days: 2),
          mkTask('a2', parent: 'a', days: -1),
          mkTask('a3', parent: 'a', status: 'COMPLETED'),
          mkTask('b1', parent: 'b', status: 'COMPLETED'),
          mkTask('b2', parent: 'b', days: 3),
          mkTask('loose1', days: 4),
          mkTask('loose2'),
          mkTask('gone', parent: 'b', status: 'CANCELLED'),
        ],
      );
      await s.activateTab(null);
      s.showWorkspacePage(WorkspacePage.overview);
      await t.pumpAndSettle();
      return s;
    }

    testWidgets('equal the whole workspace whatever the scope or tab', (
      t,
    ) async {
      final s = await seeded(t);
      _figuresMatchWorkspace(t);
      s.openProjectTab('b');
      await t.pumpAndSettle();
      s.showWorkspacePage(WorkspacePage.overview);
      await t.pumpAndSettle();
      _figuresMatchWorkspace(t);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('the Projects panel rows carry no figures', (t) async {
      final s = await seeded(t);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      for (final id in ['a', 'b']) {
        expect(_k('ws-open-$id'), findsOneWidget);
        expect(_k('project-counts-$id'), findsNothing);
        expect(_k('proj-percent-$id'), findsNothing);
      }
      // Project a: three tasks and one status note, one task done.
      expect(_text(t, 'ws-open-a'), '3');
      expect(_text(t, 'ws-percent-a'), '25%');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('update when items change', (t) async {
      final s = await seeded(t);
      await t.runAsync(() => s.setTaskStatus('a1', 'done'));
      await t.pumpAndSettle();
      expect(_text(t, 'ws-tile-tasks-caption'), '4 open');
      await t.pump(const Duration(seconds: 1));
    });
  });
}

void homeTab() {
  group('the Home tab remembers the workspace page', () {
    Future<AppState> shared() async {
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage);
      final other = c.add('Other');
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      await s.load();
      expect(await s.switchSpace(other.id), isTrue);
      expect(s.isUserSpaceMounted, isFalse);
      return s;
    }

    test('a shared workspace opens its Home tab on the Overview', () async {
      final s = await shared();
      expect(s.activeTab, isNull);
      expect(s.workspacePage, WorkspacePage.overview);
    });

    for (final page in [WorkspacePage.overview, WorkspacePage.tasks]) {
      test('${page.name} comes back after a project tab', () async {
        final s = await shared();
        s.showWorkspacePage(page);
        await s.addProject('Alpha');
        final uid = s.projectIndex.projects().single.uid;
        s.openProjectTab(uid);
        expect(s.workspacePage, isNull);
        await s.activateTab(null);
        expect(s.workspacePage, page);
        s.openProjectTab(uid);
        await s.activateTab(null);
        expect(s.workspacePage, page);
      });
    }

    test('a page does not follow the user to another workspace', () async {
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage);
      final a = c.add('A');
      final b = c.add('B');
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      await s.load();
      await s.switchSpace(a.id);
      s.showWorkspacePage(WorkspacePage.tasks);
      await s.switchSpace(b.id);
      expect(s.workspacePage, WorkspacePage.overview);
      await s.switchSpace(c.userSpaceId!);
      expect(s.isUserSpaceMounted, isTrue);
      expect(s.workspacePage, WorkspacePage.myWork);
    });

    test('Home actions leave a workspace page', () async {
      final s = await shared();
      s.showWorkspacePage(WorkspacePage.tasks);
      s.showHome();
      expect(s.workspacePage, WorkspacePage.overview);
    });

    test('the user space lands on My work', () async {
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage);
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      await s.load();
      expect(s.isUserSpaceMounted, isTrue);
      expect(s.workspacePage, WorkspacePage.myWork);
    });
  });
}

void userSpaceAndRecurring() {
  group('user space and recurring events', () {
    testWidgets('the user space workspace page has the header switcher', (
      t,
    ) async {
      t.view.physicalSize = const Size(1280, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage);
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      await t.pumpWidget(DavdartApp(state: s));
      await t.pumpAndSettle();
      expect(s.isUserSpaceMounted, isTrue);
      s.setSection(Section.projects);
      await t.pumpAndSettle();
      expect(_k('ws-nav-tasks'), findsNothing);
      expect(_k('projects-all'), findsOneWidget);
      await t.tap(_k('projects-all'));
      await t.pumpAndSettle();
      expect(s.workspacePage, WorkspacePage.overview);
      expect(_k('ws-tab-tasks'), findsOneWidget);
      expect(_k('ws-tab-calendar'), findsOneWidget);
      expect(_k('ws-tab-notes'), findsOneWidget);
      expect(_k('ws-overview'), findsOneWidget);
      expect(_lit(t, 'projects-all'), isTrue);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a daily event lists one row per occurrence, keys unique', (
      t,
    ) async {
      final s = await pumpTasksApp(
        t,
        notes: _notes,
        events: [mkEvent('daily', summary: 'Standup', rrule: 'FREQ=DAILY')],
      );
      await s.activateTab(null);
      s.showWorkspacePage(WorkspacePage.overview);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Standup'), findsWidgets);
      await t.pump(const Duration(seconds: 1));
    });
  });
}
