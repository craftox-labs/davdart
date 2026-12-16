// Accessibility semantics sweep: the main pages and overlays at phone and
// desktop widths, with semantics on. Every tappable or button node must carry
// a non-empty label (or tooltip), and no label may be a bare icon glyph
// (decorative icons stay out of the tree).
import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

const _sizes = {'phone': Size(360, 780), 'desktop': Size(1280, 800)};

Finder _k(String k) => find.byKey(Key(k));

List<Note> _notes() => [
  Note(
    uid: 'pc',
    summary: 'Projects',
    categories: const [folderTag, projectsTag],
  ),
  Note(
    uid: 'p1',
    summary: 'Project one',
    parentUid: 'pc',
    categories: const [folderTag],
  ),
  Note(
    uid: 'f1',
    summary: 'Folder one',
    categories: const ['kind-folder'],
    created: DateTime.utc(2026, 1, 1),
    lastModified: DateTime.utc(2026, 1, 1),
  ),
  Note(
    uid: 'n1',
    summary: 'Note one',
    parentUid: 'f1',
    description: 'Body of note one.',
    categories: const ['alpha'],
    created: DateTime.utc(2026, 1, 3),
    lastModified: DateTime.utc(2026, 1, 3),
  ),
];

bool _glyph(String s) => s.runes.any((r) => r >= 0xE000 && r <= 0xF8FF);

/// Problems found in the current semantics tree, one line each.
List<String> _violations(WidgetTester t) {
  final out = <String>[];
  void walk(SemanticsNode n) {
    final d = n.getSemanticsData();
    final hidden = d.flagsCollection.isHidden;
    if (!hidden) {
      final label = d.label.trim();
      final tip = d.tooltip.trim();
      final tappable =
          d.hasAction(SemanticsAction.tap) || d.flagsCollection.isButton;
      if (tappable && label.isEmpty && tip.isEmpty) {
        out.add('unlabelled control at ${n.rect} (${n.id})');
      }
      if (_glyph(label) || _glyph(tip)) {
        out.add('icon glyph read as text: "$label" "$tip"');
      }
    }
    n.visitChildren((c) {
      walk(c);
      return true;
    });
  }

  // ignore: deprecated_member_use
  walk(t.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
  return out;
}

void _sweep(WidgetTester t, String what) {
  final v = _violations(t);
  expect(v, isEmpty, reason: '$what:\n${v.join('\n')}');
}

Future<AppState> _pump(WidgetTester t, Size size) => pumpTasksApp(
  t,
  notes: _notes(),
  tasks: [
    mkTask('t1', summary: 'Task one', days: -1, tags: const ['alpha']),
    mkTask('t2', summary: 'Task two', days: 0),
  ],
  events: [mkEvent('e1', summary: 'Event one', days: 0)],
  size: size,
);

Future<AppState> _pumpCatalog(WidgetTester t, Size size) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final storage = MemoryStorage();
  final c = catalogWithPlanning(storage, planningSeed: SeedNotes(_notes()));
  final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
  await t.pumpWidget(DavdartApp(state: s));
  await t.pumpAndSettle();
  return s;
}

Future<void> _settle(WidgetTester t) => t.pumpAndSettle();

void main() {
  for (final e in _sizes.entries) {
    final at = e.key;
    final size = e.value;
    final phone = size.width < 600;

    void page(String name, Future<void> Function(WidgetTester, AppState) go) {
      testWidgets('$name @$at', (t) async {
        final h = t.ensureSemantics();
        final s = await _pump(t, size);
        await go(t, s);
        await _settle(t);
        _sweep(t, '$name @$at');
        h.dispose();
      });
    }

    page('home', (t, s) async {});
    page('notes', (t, s) async => s.showPersonalPage(Section.notes));
    page('tasks', (t, s) async => s.showPersonalPage(Section.tasks));
    page('calendar', (t, s) async => s.showPersonalPage(Section.events));
    page('inbox', (t, s) async => s.showInbox());
    page('overview', (t, s) async {
      s.showWorkspacePage(WorkspacePage.overview);
    });
    page('projects', (t, s) async => s.setSection(Section.projects));
    page('settings', (t, s) async => s.setSection(Section.settings));
    page('note item', (t, s) async => s.openNote('n1'));
    page('task item', (t, s) async => s.openNote('t1'));
    page('event item', (t, s) async => s.openNote('e1'));

    testWidgets('account and search with a catalog @$at', (t) async {
      final h = t.ensureSemantics();
      final s = await _pumpCatalog(t, size);
      _sweep(t, 'catalog home @$at');
      s.setSection(Section.account);
      await _settle(t);
      _sweep(t, 'account @$at');
      h.dispose();
    });

    testWidgets('dialogs @$at', (t) async {
      final h = t.ensureSemantics();
      await _pump(t, size);
      if (phone) {
        for (final entry in ['add-note', 'add-task', 'add-event']) {
          await t.tap(_k('bar-add'));
          await _settle(t);
          _sweep(t, 'add sheet @$at');
          await t.tap(_k(entry));
          await _settle(t);
          _sweep(t, '$entry dialog @$at');
          await t.tapAt(const Offset(2, 2));
          await _settle(t);
        }
        // On Notes the sheet also offers a folder.
        final s = await _pump(t, size);
        s.openProjectTab('p1');
        s.setProjectTab('p1', ProjectTab.notes);
        await _settle(t);
        await t.tap(_k('bar-add'));
        await _settle(t);
        await t.tap(_k('add-folder'));
        await _settle(t);
        _sweep(t, 'new folder dialog @$at');
      }
      h.dispose();
    });

    // Each key is tapped on a fresh page; whatever opens (a sheet, a menu, a
    // dialog) is swept, then dismissed.
    Future<void> overlay(
      WidgetTester t,
      AppState s,
      String name,
      String key,
    ) async {
      final f = _k(key);
      expect(f, findsWidgets, reason: '$name: $key is not on screen @$at');
      await t.tap(f.first);
      await _settle(t);
      _sweep(t, '$name ($key) @$at');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await _settle(t);
    }

    testWidgets('row menus and sheets @$at', (t) async {
      final h = t.ensureSemantics();
      final s = await _pump(t, size);
      s.showWorkspacePage(WorkspacePage.tasks);
      await _settle(t);
      await overlay(t, s, 'task row more', 'wt-more-t1');
      s.openProjectTab('p1');
      s.setProjectTab('p1', ProjectTab.notes);
      await _settle(t);
      await s.openNote('n1');
      await _settle(t);
      if (phone) {
        await overlay(t, s, 'item more', 'item-more');
        await overlay(t, s, 'item mode', 'item-mode');
      }
      h.dispose();
    });

    if (phone) {
      testWidgets('phone chrome: menu, grid, search, sheets @$at', (t) async {
        final h = t.ensureSemantics();
        final s = await _pumpCatalog(t, size);
        await s.openNote('n1');
        await _settle(t);
        _sweep(t, 'bars');
        await t.tap(_k('menu'));
        await _settle(t);
        _sweep(t, 'side menu');
        await t.tap(_k('menu'));
        await _settle(t);
        await t.tap(_k('bar-count'));
        await _settle(t);
        _sweep(t, 'tab grid');
        await t.tap(_k('grid-done'));
        await _settle(t);
        await t.tap(_k('bar-search'));
        await _settle(t);
        _sweep(t, 'search');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await _settle(t);
        await overlay(t, s, 'space switcher', 'space-chip');
        h.dispose();
      });
    }
  }
}
