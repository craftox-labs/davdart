import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_action.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/palette_model.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/app_actions.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'palette_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

const _ms = Duration(milliseconds: 50);

Future<void> _press(WidgetTester t, LogicalKeyboardKey k) async {
  await t.sendKeyEvent(k);
  await t.pump(_ms);
}

/// A prefix typed alone, then the rest (a paste of both is plain text).
Future<void> _typePrefixed(WidgetTester t, String prefix, String rest) async {
  await t.enterText(_k('palette-field'), prefix);
  await t.pump(_ms);
  await t.enterText(_k('palette-field'), rest);
  await t.pump(_ms);
}

Future<void> _openPalette(WidgetTester t) async {
  await t.tap(_k('rail-search'));
  await t.pumpAndSettle();
}

String _chip(WidgetTester t) => t
    .widgetList<Text>(
      find.descendant(of: _k('palette-mode'), matching: find.byType(Text)),
    )
    .single
    .data!;

Note _folder(String uid, String name, {String? parent, bool box = false}) =>
    Note(
      uid: uid,
      summary: name,
      parentUid: parent,
      categories: [folderTag, if (box) projectsTag],
    );

/// The user's own Space (Planning) is open, with workspace "Other" beside it.
Future<(AppState, SpaceInfo)> _catalogApp(WidgetTester t) async {
  t.view.physicalSize = const Size(1400, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final storage = MemoryStorage();
  final c = catalogWithPlanning(storage);
  final other = c.add('Other');
  final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
  await s.load();
  await t.runAsync(() => s.addTask('Zebra errand'));
  await t.pumpWidget(DavdartApp(state: s));
  await t.pumpAndSettle();
  return (s, other);
}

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
  group('modes', () {
    test('prefixes pick a mode and Tab cycles three of them', () {
      expect(PaletteMode.forPrefix('/'), PaletteMode.all);
      expect(PaletteMode.forPrefix('>'), PaletteMode.commands);
      expect(PaletteMode.forPrefix('a'), isNull);
      expect(PaletteMode.scope.next, PaletteMode.all);
      expect(PaletteMode.all.next, PaletteMode.commands);
      expect(PaletteMode.commands.next, PaletteMode.scope);
      // The picker is not in the cycle: Tab leaves it.
      expect(PaletteMode.projects.next, PaletteMode.scope);
    });

    testWidgets('Tab cycles the mode chip and the hint names the prefixes', (
      t,
    ) async {
      await pumpTasksApp(t);
      await _openPalette(t);
      expect(_chip(t), 'Space');
      expect(find.textContaining('/ all Spaces'), findsOneWidget);
      expect(find.textContaining('> commands'), findsOneWidget);
      // The mode pill is as tall as the input beside it.
      expect(
        t
            .getSize(
              find.descendant(
                of: _k('palette-mode'),
                matching: find.byType(FBadge),
              ),
            )
            .height,
        closeTo(t.getSize(_k('palette-field')).height, .5),
      );
      // ... and has the card radius, not forui's pill.
      final deco =
          t
                  .widget<DecoratedBox>(
                    find
                        .descendant(
                          of: _k('palette-mode'),
                          matching: find.byType(DecoratedBox),
                        )
                        .first,
                  )
                  .decoration
              as ShapeDecoration;
      expect(
        (deco.shape as RoundedSuperellipseBorder).borderRadius,
        BorderRadius.circular(Tokens.light.radii.card),
      );
      await _press(t, LogicalKeyboardKey.tab);
      expect(_chip(t), 'All Spaces');
      await _press(t, LogicalKeyboardKey.tab);
      expect(_chip(t), 'Commands');
      await _press(t, LogicalKeyboardKey.tab);
      expect(_chip(t), 'Space');
      // Tapping the chip steps too (the phone has no Tab).
      await t.tap(_k('palette-mode'));
      await t.pump(_ms);
      expect(_chip(t), 'All Spaces');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a typed / or > becomes the mode and leaves the field', (
      t,
    ) async {
      await pumpTasksApp(t);
      await _openPalette(t);
      await _typePrefixed(t, '/', 'zeb');
      expect(_chip(t), 'All Spaces');
      expect(
        t
            .widget<EditableText>(
              find.descendant(
                of: _k('palette-field'),
                matching: find.byType(EditableText),
              ),
            )
            .controller
            .text,
        'zeb',
      );
      await t.enterText(_k('palette-field'), '');
      await t.pump(_ms);
      await _typePrefixed(t, '>', 'zeb');
      expect(_chip(t), 'Commands');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a pasted or later / is text, not a prefix', (t) async {
      await pumpTasksApp(t);
      await _openPalette(t);
      // Pasted with more text: plain text in the Space mode.
      await t.enterText(_k('palette-field'), '/zeb');
      await t.pump(_ms);
      expect(_chip(t), 'Space');
      // Typed after other text: still text.
      await t.enterText(_k('palette-field'), 'a');
      await t.pump(_ms);
      await t.enterText(_k('palette-field'), 'a>');
      await t.pump(_ms);
      expect(_chip(t), 'Space');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a plain query finds items; > lists commands only', (t) async {
      await pumpTasksApp(t, tasks: [mkTask('z', summary: 'Zebra task')]);
      await _openPalette(t);
      await t.enterText(_k('palette-field'), 'zebra');
      await t.pump(_ms);
      expect(_k('palette-row-z'), findsOneWidget);
      await t.enterText(_k('palette-field'), '');
      await _typePrefixed(t, '>', 'task');
      expect(_k('palette-row-z'), findsNothing);
      expect(_k('palette-row-task.new'), findsOneWidget);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('empty: suggestions are offered', (t) async {
      await pumpTasksApp(t);
      await _openPalette(t);
      for (final id in suggestedActionIds) {
        expect(_k('palette-row-$id'), findsOneWidget, reason: id);
      }
      await t.pump(const Duration(seconds: 1));
    });
  });

  group('all Spaces', () {
    testWidgets('waits for a pause in typing, then shows the Space', (t) async {
      final (s, other) = await _catalogApp(t);
      await t.runAsync(() => s.switchSpace(other.id));
      await t.pumpAndSettle();
      await _openPalette(t);
      await _typePrefixed(t, '/', 'zebra');
      // No search yet: the pause has not passed.
      expect(find.text('Searching...'), findsOneWidget);
      await t.pump(const Duration(milliseconds: 400));
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
      expect(find.text('Searching...'), findsNothing);
      // The task lives in the user Space, not the open one.
      final task = s.catalog!.spaces.firstWhere((x) => x.id != other.id);
      expect(find.text(task.name), findsWidgets);
      expect(find.text('Zebra errand'), findsOneWidget);
      // The same text in the Space mode (Tab twice) does not find it.
      await _press(t, LogicalKeyboardKey.tab);
      await _press(t, LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
      expect(_chip(t), 'Space');
      expect(find.text('Zebra errand'), findsNothing);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('old hits go as soon as the query changes', (t) async {
      final (s, other) = await _catalogApp(t);
      await t.runAsync(() => s.switchSpace(other.id));
      await t.pumpAndSettle();
      await searchAllSpacesInPalette(t, 'zebra');
      expect(find.text('Zebra errand'), findsOneWidget);
      await t.enterText(_k('palette-field'), 'zebr');
      await t.pump(_ms);
      expect(find.text('Zebra errand'), findsNothing);
      expect(find.text('Searching...'), findsOneWidget);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a hit opens in its Space', (t) async {
      final (s, other) = await _catalogApp(t);
      await t.runAsync(() => s.switchSpace(other.id));
      await t.pumpAndSettle();
      await searchAllSpacesInPalette(t, 'zebra');
      await t.tap(find.text('Zebra errand'));
      await t.pumpAndSettle();
      expect(s.currentSpaceId, isNot(other.id));
      expect(s.peekUid ?? s.activeTab?.id, isNotNull);
      await t.pump(const Duration(seconds: 1));
    });
  });

  group('go to keys', () {
    testWidgets('g p opens the project picker', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          _folder('c', 'Projects', box: true),
          _folder('p1', 'Alpha', parent: 'c'),
          _folder('p2', 'Beta', parent: 'c'),
        ],
      );
      await _press(t, LogicalKeyboardKey.keyG);
      await _press(t, LogicalKeyboardKey.keyP);
      await t.pumpAndSettle();
      expect(_k('palette'), findsOneWidget);
      expect(_chip(t), 'Projects');
      expect(_k('palette-row-project.go.p1'), findsOneWidget);
      expect(_k('palette-row-project.go.p2'), findsOneWidget);
      // Typing narrows it; Enter goes there.
      await t.enterText(_k('palette-field'), 'bet');
      await t.pump(_ms);
      expect(_k('palette-row-project.go.p1'), findsNothing);
      await _press(t, LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(s.scopeUid, 'p2');
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('g t is scoped to the Space you are in; My Tasks is not', (
      t,
    ) async {
      final (s, other) = await _catalogApp(t);
      await t.runAsync(() => s.switchSpace(other.id));
      await t.pumpAndSettle();
      expect(s.inWorkspace, isTrue);
      await _press(t, LogicalKeyboardKey.keyG);
      await _press(t, LogicalKeyboardKey.keyT);
      await t.pumpAndSettle();
      expect(s.inWorkspace, isTrue, reason: 'still in the workspace');
      expect(s.workspacePage, WorkspacePage.tasks);
      // The personal page is a palette action away.
      final mine = buildActions(s).firstWhere((a) => a.id == 'go.my.tasks');
      expect(mine.enabled(s), isTrue);
      await _openPalette(t);
      await t.enterText(_k('palette-field'), 'my tasks');
      await t.pump(_ms);
      await t.tap(_k('palette-row-go.my.tasks'));
      await t.pumpAndSettle();
      expect(s.isUserSpaceMounted, isTrue);
      expect(s.workspacePage, WorkspacePage.tasks);
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('g h and g i are global', (t) async {
      final (s, other) = await _catalogApp(t);
      await t.runAsync(() => s.switchSpace(other.id));
      await t.pumpAndSettle();
      await _press(t, LogicalKeyboardKey.keyG);
      await _press(t, LogicalKeyboardKey.keyI);
      await t.pumpAndSettle();
      // The Inbox is Home's tab: global, no Space is switched.
      expect(s.currentSpaceId, other.id);
      expect(s.onInboxTab, isTrue);
      await t.runAsync(() => s.switchSpace(other.id));
      await t.pumpAndSettle();
      await _press(t, LogicalKeyboardKey.keyG);
      await _press(t, LogicalKeyboardKey.keyH);
      await t.pumpAndSettle();
      // My work is global: it shows over the open workspace, no switch.
      expect(s.currentSpaceId, other.id);
      expect(s.workspacePage, WorkspacePage.myWork);
      expect(s.atHome, isTrue);
      await t.pump(const Duration(seconds: 1));
    });

    test('the legacy Projects and Search actions are gone', () {
      final ids = buildActions(
        AppState(
          SpaceNoteSource(
            Space(SpaceConfig(id: 's', name: 'S'), MemoryNoteStore()),
          ),
        ),
      ).map((a) => a.id);
      expect(ids, isNot(contains('go.projects')));
      expect(ids, isNot(contains('go.search')));
    });
  });
}
