import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

// The phone's main pages at a larger text size: none may overflow. The test
// font is a full em wide, so this is stricter than a real font.
const _size = Size(360, 780);

// The overflow reports, with the widget that raised each.
final _reports = <String>[];

final _noise = RegExp(
  r'^(_|F?Inherited|Semantics|Focus|Actions|Shortcuts|Listener|MouseRegion|Gesture|RawGesture|Selection|Bounce|Padding|ConstrainedBox|DecoratedBox|Builder|IconTheme|DefaultTextStyle|Align|Anim|Content|FButtonData|FFocusedOutline|Mediator|Positioned|Transform|Opacity|Clip|Center|SizedBox|Directionality|Ticker|KeyedSubtree|Offstage|Visibility|Tapped)',
);

String _where(FlutterErrorDetails d) {
  final b = StringBuffer(d.exceptionAsString().split('\n').first);
  for (final n in d.informationCollector?.call() ?? <DiagnosticsNode>[]) {
    final v = n is DiagnosticsProperty ? n.value : null;
    if (v is DebugCreator) {
      final seen = <String>[];
      v.element.visitAncestorElements((e) {
        final k = e.widget.key;
        final n = '${e.widget.runtimeType}';
        if (k != null || !_noise.hasMatch(n)) {
          seen.add('$n${k == null ? '' : '[$k]'}');
        }
        return seen.length < 12;
      });
      b.write('\n  in ${seen.join(' < ')}');
    }
  }
  return b.toString();
}

void _watch() {
  _reports.clear();
  final prev = FlutterError.onError;
  FlutterError.onError = (d) {
    _reports.add(_where(d));
    prev?.call(d);
  };
  addTearDown(() => FlutterError.onError = prev);
}

void _noError(WidgetTester t, String what) {
  final ex = t.takeException();
  expect(ex, isNull, reason: '$what: ${_reports.join('\n')}');
}

Note _f(String uid, String name, {String? parent, bool container = false}) =>
    Note(
      uid: uid,
      summary: name,
      parentUid: parent,
      categories: [folderTag, if (container) projectsTag],
    );

List<Note> _notes() => [
  _f('c', 'Projects', container: true),
  _f('a', 'Alpha project with a long name', parent: 'c'),
  _f('b', 'Beta', parent: 'c'),
  Note(
    uid: 'n1',
    summary: 'A rather long note title to wrap',
    parentUid: 'a',
    description: 'Body text of the note',
    categories: const ['tagone', 'tagtwo'],
    lastModified: DateTime.now().toUtc(),
  ),
  Note(uid: 'n2', summary: 'Loose note', lastModified: DateTime.now().toUtc()),
  buildInboxNote(
    uid: 'i1',
    title: 'Look at Alpha, a rather long request title',
    body: 'Please look at this soon.',
    recipient: 'tm',
    from: 'claude',
    reason: InboxReason.notify,
    targetUid: 'a',
    now: DateTime.now().toUtc(),
  ),
];

Future<AppState> _app(WidgetTester t, double scale) async {
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.platformDispatcher.clearAllTestValues);
  return pumpTasksApp(
    t,
    size: _size,
    notes: _notes(),
    tasks: [
      mkTask(
        'a1',
        summary: 'Task with a long summary here',
        parent: 'a',
        days: 2,
        priority: 1,
        tags: ['x'],
      ),
      mkTask('a2', parent: 'a', days: -1),
      mkTask('loose', days: 0),
    ],
    events: [
      mkEvent(
        'ev',
        summary: 'Kickoff meeting with everyone',
        days: 0,
        parent: 'a',
        location: 'Room 1',
      ),
      mkEvent('ev2', summary: 'All day', days: 1, allDay: true),
    ],
  );
}

Future<AppState> _catalogApp(WidgetTester t, double scale) async {
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.platformDispatcher.clearAllTestValues);
  t.view.physicalSize = _size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final prefs = MemoryStorage();
  final c = catalogWithPlanning(prefs, planningSeed: SeedNotes(_notes()));
  final s = AppState(c.sourceFor(c.current!), prefs: prefs, catalog: c);
  await s.load();
  await t.runAsync(() => s.addTask('Loose task with a long title'));
  await t.pumpWidget(DavdartApp(state: s));
  await t.pumpAndSettle();
  return s;
}

Future<void> _settle(WidgetTester t) async {
  await t.pumpAndSettle();
  await t.pump(const Duration(seconds: 1));
}

void main() {
  for (final scale in [1.5, 2.0]) {
    group('text scale $scale', () {
      Future<void> page(
        String name,
        Future<void> Function(WidgetTester t, AppState s) go, {
        bool catalog = false,
      }) async {
        testWidgets(name, (t) async {
          _watch();
          final s = await (catalog ? _catalogApp(t, scale) : _app(t, scale));
          _noError(t, '$name (load)');
          await go(t, s);
          await _settle(t);
          _noError(t, name);
        });
      }

      page('home', (t, s) async => s.showHome());
      page('home, personal', (t, s) async {}, catalog: true);
      for (final p in WorkspacePage.values) {
        page('page ${p.name}', (t, s) async => s.showWorkspacePage(p));
        page(
          'personal page ${p.name}',
          (t, s) async => s.showWorkspacePage(p),
          catalog: true,
        );
      }
      for (final tab in ProjectTab.values) {
        page('project tab ${tab.name}', (t, s) async {
          s.openProjectTab('a');
          s.setProjectTab('a', tab);
        });
      }
      page('inbox detail', (t, s) async {
        s.showInbox();
        await t.pumpAndSettle();
        await t.tap(_k('inbox-item-i1'));
      });
      page('open note', (t, s) async => s.clickNote('n1'));
      page('open task', (t, s) async => s.openTask('a1'));
      page('open event', (t, s) async => s.clickEvent('ev'));
      page('space switcher', (t, s) async {
        await t.tap(_k('space-chip'));
      }, catalog: true);
      page('side menu', (t, s) async {
        await t.tap(_k('menu'));
      });
      page('projects list', (t, s) async {
        await t.tap(_k('menu'));
        await t.pumpAndSettle();
        s.setSection(Section.projects);
      });
      page('tab grid', (t, s) async {
        s.openProjectTab('a');
        await t.pumpAndSettle();
        await t.tap(_k('bar-count'));
      });
      page('add sheet', (t, s) async {
        await t.tap(_k('bar-add'));
      });
      for (final e in ['add-note', 'add-task', 'add-event', 'add-capture']) {
        page('add sheet -> $e', (t, s) async {
          await t.tap(_k('bar-add'));
          await t.pumpAndSettle();
          await t.tap(_k(e));
        });
      }
      page('notes add sheet', (t, s) async {
        s.openProjectTab('a');
        s.setProjectTab('a', ProjectTab.notes);
        await t.pumpAndSettle();
        await t.tap(_k('bar-add'));
      });
      page('new folder dialog', (t, s) async {
        s.openProjectTab('a');
        s.setProjectTab('a', ProjectTab.notes);
        await t.pumpAndSettle();
        await t.tap(_k('bar-add'));
        await t.pumpAndSettle();
        await t.tap(_k('add-folder'));
      });
    });
  }
}
