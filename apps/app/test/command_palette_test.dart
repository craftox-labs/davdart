import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/action_match.dart';
import 'package:davdart_app/state/app_action.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/palette_model.dart';
import 'package:davdart_app/ui/command_palette.dart'
    show paletteDetailSeparator;
import 'package:davdart_app/state/palette_recents.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/app_actions.dart';
import 'package:davdart_app/ui/surface.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

AppAction _a(AppState s, String id) =>
    buildActions(s).firstWhere((a) => a.id == id);

bool _on(AppState s, String id) => _a(s, id).enabled(s);

Future<void> _chord(WidgetTester t, LogicalKeyboardKey mod) async {
  await t.sendKeyDownEvent(mod);
  await t.sendKeyEvent(LogicalKeyboardKey.keyK);
  await t.sendKeyUpEvent(mod);
  await t.pump(const Duration(milliseconds: 50));
}

Future<void> _open(WidgetTester t) => _chord(t, LogicalKeyboardKey.controlLeft);

Future<void> _type(WidgetTester t, String q) async {
  await t.enterText(_k('palette-field'), q);
  await t.pump(const Duration(milliseconds: 50));
}

Future<void> _end(WidgetTester t) => t.pump(const Duration(seconds: 1));

AppState _twoSpaces() {
  final m = MemoryStorage()
    ..write('davdart.space.v1', '{"notes":{}}')
    ..write(
      'davdart.spaces.v1',
      '[{"id":"sp-1","name":"One"},{"id":"sp-2","name":"Two"}]',
    );
  final c = SpaceCatalog(m);
  return AppState(c.sourceFor(c.current!), prefs: m, catalog: c);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('matching', () {
    test('every word must match title or keywords', () {
      expect(matchScore('new task', 'New task', ['add']), isNotNull);
      expect(matchScore('add task', 'New task', ['add']), isNotNull);
      expect(matchScore('new zebra', 'New task', ['add']), isNull);
      expect(matchScore('', 'anything'), 0);
    });

    test('prefix beats word start beats inside beats keyword', () {
      final pre = matchScore('go', 'Go to Tasks')!;
      final word = matchScore('go', 'Please go')!;
      final inside = matchScore('go', 'Algorithm')!;
      final kw = matchScore('go', 'Tasks', ['golf'])!;
      expect(pre, greaterThan(word));
      expect(word, greaterThan(inside));
      expect(inside, greaterThan(kw));
    });

    test('ranking is stable for equal scores', () {
      final items = ['b task', 'a task', 'c task'];
      expect(rankBy('task', items, (s) => s), items);
      expect(rankBy('b', ['xb', 'b', 'xxb'], (s) => s).first, 'b');
    });
  });

  group('recents', () {
    test('keeps the last five, newest first, no duplicates', () {
      final r = PaletteRecents(MemoryStorage());
      for (final id in ['a', 'b', 'c', 'd', 'e', 'f', 'c']) {
        r.add(id);
      }
      expect(r.read(), ['c', 'f', 'e', 'd', 'b']);
    });

    test('a damaged value reads as empty', () {
      final m = MemoryStorage()..write(PaletteRecents.key, '{nope');
      expect(PaletteRecents(m).read(), isEmpty);
    });
  });

  group('registry', () {
    test('there is no Views or Workspaces go-to action', () {
      final ids = buildActions(_twoSpaces()).map((a) => a.id).toSet();
      expect(ids.contains('go.views'), isFalse);
      expect(ids.contains('go.spaces'), isFalse);
    });

    test('ids are unique and cover the required actions', () {
      final ids = buildActions(_twoSpaces()).map((a) => a.id).toList();
      expect(ids.toSet().length, ids.length);
      for (final id in [
        'go.home',
        'go.tasks',
        'go.events',
        'go.inbox',
        'go.project',
        'note.new',
        'folder.new',
        'task.new',
        'project.task.new',
        'event.new',
        'space.new',
        'peek.toggle',
        'peek.promote',
        'tab.close',
        'tab.next',
        'tab.previous',
        'setting.open-mode',
        'go.settings',
        'go.account',
        'sync.now',
        'spaces.refresh',
        'help.keyboard',
        'palette.open',
        'item.delete',
        'task.toggle',
        'item.move-space',
      ]) {
        expect(ids, contains(id));
      }
    });

    test('the Space submenu has one entry per Space; the open one is off', () {
      final s = _twoSpaces();
      final sw = buildActions(s).where((a) => a.id.startsWith('space.switch.'));
      expect(sw.map((a) => a.id), ['space.switch.sp-1', 'space.switch.sp-2']);
      expect(sw.first.enabled(s), isFalse);
      expect(sw.last.enabled(s), isTrue);
      expect(sw.last.title, contains('Two'));
    });

    test('shortcut hint picks the platform label', () {
      final a = _a(_twoSpaces(), 'palette.open');
      expect(a.shortcutHint(apple: false), 'Ctrl+K');
      expect(a.shortcutHint(apple: true), '⌘K');
    });

    test(
      'hint names the key the help lists, the chord when Vim keys are off',
      () {
        final home = _a(_twoSpaces(), 'go.home');
        expect(home.shortcuts, ['g h']);
        final withChord = home.withChords(['Alt+G']);
        expect(withChord.shortcutHint(apple: false), 'g h');
        expect(withChord.shortcutHint(apple: false, vim: false), 'Alt+G');
      },
    );

    test('a Vim-only key is never a hint while Vim keys are off', () {
      final edit = _a(_twoSpaces(), 'item.edit');
      expect(edit.shortcuts, ['e']);
      expect(edit.shortcutHint(apple: false), 'e');
      expect(edit.shortcutHint(apple: false, vim: false), isNull);
      expect(edit.shortcutHint(apple: true, vim: false), isNull);
      // The global chord still names the way in.
      final withChord = edit.withChords(['Alt+E']);
      expect(withChord.shortcutHint(apple: false, vim: false), 'Alt+E');
      expect(withChord.shortcutHint(apple: true, vim: false), 'Alt+E');
    });

    testWidgets('selection decides the item actions', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [Note(uid: 'n', summary: 'Note one')],
        tasks: [
          mkTask('a'),
          mkTask('d', status: 'COMPLETED'),
        ],
        events: [mkEvent('e')],
      );
      expect(_on(s, 'item.delete'), isFalse);
      expect(_on(s, 'task.toggle'), isFalse);
      expect(_on(s, 'peek.toggle'), isFalse);
      expect(_on(s, 'tab.close'), isFalse);
      s.select('n');
      expect(_on(s, 'item.delete'), isTrue);
      expect(_on(s, 'task.toggle'), isFalse);
      expect(_on(s, 'note.move-folder'), isTrue);
      expect(_on(s, 'peek.toggle'), isTrue);
      s.select('a');
      expect(_on(s, 'task.toggle'), isTrue);
      expect(_on(s, 'note.move-folder'), isFalse);
      expect(_a(s, 'task.toggle').title, 'Complete selected task');
      s.select('d');
      expect(_a(s, 'task.toggle').title, 'Reopen selected task');
      s.select('e');
      expect(_on(s, 'item.delete'), isTrue);
      expect(_on(s, 'task.toggle'), isFalse);
      s.select(null);
      s.openNoteTab('n');
      expect(_on(s, 'tab.close'), isTrue);
      expect(_on(s, 'item.delete'), isTrue);
      await _end(t);
    });

    testWidgets('actions call the existing state methods', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [Note(uid: 'n', summary: 'Note one')],
        tasks: [mkTask('a')],
      );
      final c = ActionContext(s, t.element(find.byType(Shell)));
      await _a(s, 'go.tasks').run(c);
      expect(s.workspacePage, WorkspacePage.tasks);
      await _a(s, 'setting.open-mode').run(c);
      expect(s.openMode, OpenMode.main);
      expect(_a(s, 'setting.open-mode').title, contains('Peek instead'));
      s.select('a');
      await _a(s, 'task.toggle').run(c);
      expect(s.taskById('a')!.isClosed, isTrue);
      await _a(s, 'peek.promote').run(c);
      expect(s.mainTaskUid, 'a');
      s.openNoteTab('n');
      await _a(s, 'tab.next').run(c);
      expect(s.activeTab, isNull); // wraps to Home
      await _a(s, 'tab.previous').run(c);
      expect(s.mainNoteUid, 'n');
      s.setMyWorkTab(MyWorkTab.calendar);
      await _a(s, 'go.home').run(c);
      expect(s.activeTab, isNull);
      // g h opens Home on Today, not on the tab it was last on.
      expect(s.myWorkTab, MyWorkTab.today);
      await _end(t);
    });
  });

  group('phone', () {
    for (final size in [const Size(320, 568), const Size(390, 844)]) {
      testWidgets('tapping the bar Search opens the palette at $size', (
        t,
      ) async {
        final s = await pumpTasksApp(t, size: size);
        final before = s.section;
        expect(_k('palette'), findsNothing);
        await t.tap(_k('bar-search'));
        await t.pumpAndSettle();
        expect(_k('palette'), findsOneWidget);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
        expect(_k('palette'), findsNothing);
        expect(s.section, before);
        await _end(t);
      });
    }
  });

  group('rows', () {
    final notes = [
      Note(uid: 'c', summary: 'Projects', categories: [folderTag, projectsTag]),
      Note(
        uid: 'p1',
        summary: 'Alpha',
        parentUid: 'c',
        categories: [folderTag],
      ),
    ];

    testWidgets('a hit shows its kind icon, project and due day', (t) async {
      await pumpTasksApp(
        t,
        notes: notes,
        tasks: [mkTask('k1', summary: 'Pay rent', parent: 'p1', days: 0)],
      );
      await _open(t);
      await _type(t, 'rent');
      expect(_k('palette-kind-k1'), findsOneWidget);
      final detail = t.widget<Text>(_k('palette-space-k1')).data!;
      expect(detail, 'Alpha${paletteDetailSeparator}Today');
      await _end(t);
    });

    testWidgets('New task inside\u2026 adds a task to the open project', (
      t,
    ) async {
      final s = await pumpTasksApp(t, notes: notes);
      s.openProjectTab('p1');
      await t.pumpAndSettle();
      await _open(t);
      await _type(t, 'inside');
      await t.tap(_k('palette-row-project.task.new'));
      await t.pumpAndSettle();
      await t.enterText(_k('new-task-title'), 'From the palette');
      await t.tap(_k('new-task-add'));
      await t.pumpAndSettle();
      final task = s.tasks.firstWhere((k) => k.summary == 'From the palette');
      expect(task.parentUid, 'p1');
    });

    testWidgets('phone: no key hints or footer, a close button', (t) async {
      final s = await pumpTasksApp(t, size: const Size(390, 844));
      await t.tap(_k('bar-search'));
      await t.pumpAndSettle();
      final hints = [
        for (final e in paletteEntries(s, buildActions(s), ''))
          if (e.hint != null) e.hint!,
      ];
      expect(hints, isNotEmpty);
      for (final h in hints) {
        expect(find.text(h), findsNothing, reason: h);
      }
      expect(_k('palette-hint'), findsNothing);
      expect(_k('palette-close'), findsOneWidget);
      await t.tap(_k('palette-close'));
      await t.pumpAndSettle();
      expect(_k('palette'), findsNothing);
      await _end(t);
    });
  });

  group('go to project', () {
    Note folder(
      String uid,
      String name, {
      String? parent,
      bool container = false,
    }) => Note(
      uid: uid,
      summary: name,
      parentUid: parent,
      categories: [folderTag, if (container) projectsTag],
    );

    final notes = [
      folder('c', 'Projects', container: true),
      folder('p1', 'Alpha', parent: 'c'),
      folder('p2', 'Beta', parent: 'c'),
      Note(uid: 'n1', summary: 'Loose', description: 'x'),
    ];

    testWidgets('lists the projects; picking one scopes to it', (t) async {
      final s = await pumpTasksApp(t, notes: notes);
      await _open(t);
      await _type(t, 'go to project');
      expect(_k('palette-row-project.go.p1'), findsOneWidget);
      expect(_k('palette-row-project.go.p2'), findsOneWidget);
      // Nothing to go back to yet.
      expect(_k('palette-row-project.go.all'), findsNothing);
      await t.tap(_k('palette-row-project.go.p2'));
      await t.pump(const Duration(milliseconds: 50));
      expect(s.scopeUid, 'p2');
      // The open project drops out; the whole Space row appears.
      await _open(t);
      await _type(t, 'go to project');
      expect(_k('palette-row-project.go.p2'), findsNothing);
      await t.tap(_k('palette-row-project.go.all'));
      await t.pump(const Duration(milliseconds: 50));
      expect(s.scopeUid, isNull);
      await _end(t);
    });

    testWidgets('a dirty edit is asked about before the scope moves', (
      t,
    ) async {
      final s = await pumpTasksApp(t, notes: notes);
      await s.openNote('n1', mode: OpenMode.peek);
      await t.pumpAndSettle();
      s.startEdit('n1');
      await t.pumpAndSettle();
      s.draftFor('n1')!.titleController.text = 'Edited';
      await t.pumpAndSettle();
      expect(s.dirtyFor('n1'), isTrue);
      await _open(t);
      await _type(t, 'go to project');
      await t.tap(_k('palette-row-project.go.p1'));
      await t.pumpAndSettle();
      // Guarded like go.home: the leave dialog first, scope still unset.
      expect(find.text('Unsaved changes'), findsOneWidget);
      await t.tap(find.text('Keep editing'));
      await t.pumpAndSettle();
      expect(s.scopeUid, isNull);
      expect(s.dirtyFor('n1'), isTrue);
      await _end(t);
    });

    testWidgets('recent projects lead', (t) async {
      final s = await pumpTasksApp(t, notes: notes);
      s.openFolder('p1');
      s.openFolder('p2');
      s.openFolder(null);
      await t.pump(const Duration(milliseconds: 50));
      await _open(t);
      await _type(t, 'go to project');
      expect(
        t.getTopLeft(_k('palette-row-project.go.p2')).dy,
        lessThan(t.getTopLeft(_k('palette-row-project.go.p1')).dy),
      );
      await _end(t);
    });
  });

  group('palette', () {
    for (final (name, mod) in [
      ('Ctrl+K', LogicalKeyboardKey.controlLeft),
      ('Meta+K', LogicalKeyboardKey.metaLeft),
    ]) {
      testWidgets('$name opens it with the field focused; Esc closes', (
        t,
      ) async {
        await pumpTasksApp(t);
        expect(_k('palette'), findsNothing);
        await _chord(t, mod);
        expect(_k('palette'), findsOneWidget);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump(const Duration(milliseconds: 50));
        expect(_k('palette'), findsNothing);
        await _end(t);
      });
    }

    testWidgets('type, arrows and Enter run an action', (t) async {
      final s = await pumpTasksApp(t);
      await _open(t);
      await _type(t, 'go to');
      // Go to Home, Tasks, Calendar, ... in registry order: two downs from
      // Home and one up leave Tasks.
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump(const Duration(milliseconds: 50));
      expect(_k('palette'), findsNothing);
      expect(s.workspacePage, WorkspacePage.tasks);
      await _end(t);
    });

    testWidgets('a click runs the row; recents persist and lead', (t) async {
      final prefs = MemoryStorage();
      final s = await pumpTasksApp(t, prefs: prefs);
      await _open(t);
      await _type(t, 'events');
      await t.tap(_k('palette-row-go.events'));
      await t.pump(const Duration(milliseconds: 50));
      expect(s.workspacePage, WorkspacePage.calendar);
      expect(PaletteRecents(prefs).read(), ['go.events']);
      await _open(t);
      expect(find.text(paletteRecentCommands.toUpperCase()), findsOneWidget);
      final recent = t.getTopLeft(_k('palette-row-go.events')).dy;
      final other = t.getTopLeft(_k('palette-row-palette.open')).dy;
      expect(recent, lessThan(other));
      await _end(t);
    });

    testWidgets('shows shortcut hints and "No matches"', (t) async {
      await pumpTasksApp(t);
      await _open(t);
      expect(find.text('Ctrl+K'), findsWidgets);
      await _type(t, 'zzzzqqq');
      expect(_k('palette-empty'), findsOneWidget);
      expect(find.text('No matches'), findsOneWidget);
      await _end(t);
    });

    testWidgets('item hits open through openMode', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [Note(uid: 'n', summary: 'Milk notes')],
        tasks: [mkTask('a', summary: 'Buy milk')],
        events: [mkEvent('e', summary: 'Milk run')],
      );
      await _open(t);
      await _type(t, 'milk');
      expect(find.text('NOTES'), findsOneWidget);
      expect(find.text('TASKS'), findsWidgets); // also Home's header
      expect(find.text('EVENTS'), findsWidgets);
      await t.tap(_k('palette-row-a'));
      await t.pump(const Duration(milliseconds: 50));
      expect(s.peekUid, 'a');
      expect(s.mainTaskUid, isNull);
      s.setOpenMode(OpenMode.main);
      await _open(t);
      await _type(t, 'milk');
      await t.tap(_k('palette-row-e'));
      await t.pump(const Duration(milliseconds: 50));
      expect(s.mainEventUid, 'e');
      await _end(t);
    });

    testWidgets('Enter on an item opens it', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [Note(uid: 'n', summary: 'Zebra plan')],
      );
      await _open(t);
      await _type(t, 'zebra');
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump(const Duration(milliseconds: 50));
      expect(s.peekUid, 'n');
      await _end(t);
    });

    testWidgets('a phone-width screen has no overflow', (t) async {
      await pumpTasksApp(
        t,
        size: const Size(360, 640),
        notes: [Note(uid: 'n', summary: 'A very long note title ' * 8)],
      );
      await _open(t);
      expect(_k('palette'), findsOneWidget);
      expect(t.getSize(_k('palette')).width, lessThanOrEqualTo(360));
      await _type(t, 'long note');
      await t.pump(const Duration(milliseconds: 50));
      expect(t.takeException(), isNull);
      await _end(t);
    });

    testWidgets('wide screen: centred, at most 560 wide', (t) async {
      await pumpTasksApp(t);
      await _open(t);
      final r = t.getRect(_k('palette'));
      expect(r.width, lessThanOrEqualTo(560));
      expect(r.center.dx, closeTo(640, 1));
      await _end(t);
    });

    testWidgets('the chord opens it from a text field, other keys stay', (
      t,
    ) async {
      final s = await pumpTasksApp(t);
      s.showWorkspacePage(WorkspacePage.tasks);
      await t.pumpAndSettle();
      final f = find.byType(FTextField).first;
      await t.tap(f);
      await t.pump();
      await t.enterText(f, 'kk w s');
      await t.sendKeyEvent(LogicalKeyboardKey.keyK);
      await t.sendKeyEvent(LogicalKeyboardKey.keyW);
      await t.pump(const Duration(milliseconds: 50));
      expect(_k('palette'), findsNothing);
      expect(
        t
            .widget<EditableText>(
              find.descendant(of: f, matching: find.byType(EditableText)),
            )
            .controller
            .text,
        'kk w s',
      );
      await _open(t);
      expect(_k('palette'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pump(const Duration(milliseconds: 50));
      // Focus returned to the search field.
      expect(
        t
            .widget<EditableText>(
              find.descendant(of: f, matching: find.byType(EditableText)),
            )
            .focusNode
            .hasFocus,
        isTrue,
      );
      await _end(t);
    });

    testWidgets('arrows move the highlight down the list before it scrolls', (
      t,
    ) async {
      await pumpTasksApp(t);
      await _open(t);
      await _type(t, 'e');
      final list = _k('palette-list');
      final scroll = t.widget<ListView>(list).controller!;
      final hits = find.descendant(
        of: list,
        matching: find.byWidgetPredicate((w) => w is Surface && w.selected),
      );
      Finder rows = find.descendant(of: list, matching: find.byType(Surface));
      double top() => t.getTopLeft(hits).dy;
      double rowTop(int i) => t.getTopLeft(rows.at(i)).dy;

      Future<void> down() async {
        await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await t.pump();
        await t.pump();
      }

      Future<void> up() async {
        await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await t.pump();
        await t.pump();
      }

      // More rows than fit, and the cursor starts on the first.
      final row = t.getSize(hits).height;
      expect(scroll.position.maxScrollExtent, greaterThan(0));
      expect(scroll.offset, 0);
      expect(top(), closeTo(rowTop(0), 0.5));

      // Three rows down from the top: the highlight travels, the list stays.
      final first = top();
      for (var i = 0; i < 3; i++) {
        await down();
      }
      expect(scroll.offset, 0);
      expect(top(), closeTo(first + 3 * row, 0.5));

      // Past the last visible row the list follows, by one row at most, and
      // the highlight is never left half out of the window.
      final view = t.getRect(list);
      while (scroll.offset == 0) {
        await down();
        expect(t.getRect(hits).bottom, lessThanOrEqualTo(view.bottom + 0.5));
      }
      expect(scroll.offset, lessThanOrEqualTo(row + 0.5));

      // Up again: the same, mirrored. The cursor walks back up inside the
      // window and the list only moves once it reaches the top edge.
      final scrolled = scroll.offset;
      var steps = 0;
      var last = scrolled;
      while (scroll.offset > 0 && steps++ < 40) {
        await up();
        expect(last - scroll.offset, lessThanOrEqualTo(row + 0.5));
        expect(t.getRect(hits).top, greaterThanOrEqualTo(view.top - 0.5));
        last = scroll.offset;
      }
      await _end(t);
    });

    testWidgets('paletteEntries: empty query lists enabled actions only', (
      t,
    ) async {
      final s = await pumpTasksApp(t);
      final e = paletteEntries(s, buildActions(s), '');
      expect(e.any((x) => x.id == 'item.delete'), isFalse);
      expect(e.any((x) => x.id == 'go.tasks'), isTrue);
      await _end(t);
    });
  });
}
