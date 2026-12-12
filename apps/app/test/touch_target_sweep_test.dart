// Touch-target sweep: on a phone (360x780) every tappable control on the main
// pages and overlays has a hit box of at least the touch size
// (`SizeTokens.touchTarget`, 44). Known exception, a visual call by tm: the
// 40px Board column grip (see `_exempt`).
import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

const _phone = Size(360, 780);

/// Keys (or key prefixes) of tappables allowed under the touch size.
const _exempt = <String>['column-grip'];

List<Note> _notes() => [
  Note(
    uid: 'c',
    summary: 'Projects',
    categories: const [folderTag, projectsTag],
  ),
  Note(
    uid: 'p',
    summary: 'Alpha',
    parentUid: 'c',
    categories: const [folderTag],
  ),
  Note(uid: 'f1', summary: 'Folder', categories: const [folderTag]),
  Note(
    uid: 'f2',
    summary: 'Sub',
    parentUid: 'f1',
    categories: const [folderTag],
  ),
  Note(uid: 'n1', summary: 'Note one', parentUid: 'f2', description: 'Body'),
  Note(uid: 'n2', summary: 'Note two', parentUid: 'p', description: 'Body'),
];

Future<AppState> _app(WidgetTester t) => pumpTasksApp(
  t,
  size: _phone,
  notes: _notes(),
  tasks: [
    mkTask('t1', summary: 'Task one', days: 0, tags: const ['a']),
    mkTask('t2', summary: 'Task two', days: -2, priority: 1),
    mkTask('t3', summary: 'Task in project', days: 1, parent: 'p'),
  ],
  events: [
    mkEvent('e1', summary: 'Event one', days: 0),
    mkEvent('e2', summary: 'Event two', days: 2, hour: 15),
  ],
);

/// Descriptions of every tappable under 44x44 in the current frame.
List<String> _violations(WidgetTester t) {
  final min = tokensOf(t.element(find.byType(FScaffold).first))
      .sizes
      .touchTarget;
  final out = <String>{};
  void check(Element e, String kind) {
    final ro = e.renderObject;
    if (ro is! RenderBox || !ro.hasSize || !ro.attached) return;
    final s = ro.size;
    if (s.width >= min - 0.01 && s.height >= min - 0.01) return;
    final r = ro.localToGlobal(Offset.zero) & s;
    // Covered by something else (an overlay above, a sheet): not tappable.
    final hit = HitTestResult();
    t.binding.hitTestInView(hit, r.center, t.view.viewId);
    if (!hit.path.any((h) => h.target == ro)) return;
    // Inside a touch-sized wrapper of its own (a checkbox in its 44px box).
    var wrapped = false;
    e.visitAncestorElements((a) {
      final w = a.widget;
      final tappable =
          w is FTappable || (w is GestureDetector && w.onTap != null);
      final b = a.renderObject;
      if (tappable && b is RenderBox && b.hasSize) {
        final z = b.size;
        if (z.width >= min - 0.01 &&
            z.height >= min - 0.01 &&
            z.width <= 2 * min &&
            z.height <= 2 * min) {
          wrapped = true;
        }
        return false;
      }
      return true;
    });
    if (wrapped) return;
    // Off the visible screen: not tappable.
    if (!(Offset.zero & _phone).overlaps(r)) return;
    final keys = <String>[];
    String? near;
    e.visitAncestorElements((a) {
      final k = a.widget.key;
      if (k is ValueKey<String>) {
        keys.add(k.value);
        near ??= k.value;
      }
      return keys.length < 3;
    });
    final own = e.widget.key is ValueKey<String>
        ? (e.widget.key as ValueKey<String>).value
        : '';
    final id = '$own ${keys.join('<')}';
    if (_exempt.any(id.contains)) return;
    final txt = find.descendant(
      of: find.byElementPredicate((x) => x == e),
      matching: find.byType(Text),
    );
    final label = txt.evaluate().isEmpty
        ? ''
        : ' "${(txt.evaluate().first.widget as Text).data}"';
    out.add(
      '$kind ${s.width.toStringAsFixed(0)}x${s.height.toStringAsFixed(0)} '
      '@(${r.left.toStringAsFixed(0)},${r.top.toStringAsFixed(0)}) '
      '[$id]$label',
    );
  }

  void walk(Element root) {
    root.visitChildElements((e) {
      final w = e.widget;
      if (w is Offstage && w.offstage) return;
      if (w is FTappable) check(e, 'FTappable');
      if (w is FCheckbox) check(e, 'FCheckbox');
      if (const ['InkWell', 'InkResponse'].contains(w.runtimeType.toString())) {
        check(e, 'Ink');
      }
      if (w is GestureDetector &&
          (w.onTap != null || w.onTapDown != null) &&
          w.behavior != HitTestBehavior.translucent) {
        check(e, 'Gesture');
      }
      walk(e);
    });
  }

  walk(t.binding.rootElement!);
  return out.toList()..sort();
}

Future<void> _scene(
  WidgetTester t,
  String name,
  Future<void> Function() go,
  List<String> all,
) async {
  await go();
  await t.pumpAndSettle();
  final v = _violations(t);
  for (final x in v) {
    all.add('$name: $x');
  }
}

Future<void> _dismiss(WidgetTester t) async {
  await t.sendKeyEvent(LogicalKeyboardKey.escape);
  await t.pumpAndSettle();
  if (_k('bar-add').hitTestable().evaluate().isEmpty) {
    await t.tapAt(const Offset(180, 8));
    await t.pumpAndSettle();
  }
}

void main() {
  testWidgets('every tappable on the phone is at least 44x44', (t) async {
    final all = <String>[];
    final s = await _app(t);
    await _scene(t, 'home', () async {}, all);
    await _scene(t, 'top bar', () async {}, all);
    await _scene(t, 'menu strip', () async {
      await t.tap(_k('menu'));
    }, all);
    for (final sec in [Section.notes, Section.tasks, Section.events]) {
      await _scene(t, 'menu panel ${sec.name}', () async {
        s.setSection(sec);
      }, all);
    }
    await _scene(t, 'menu closed', () async {
      await t.tap(_k('menu'));
    }, all);
    for (final p in [
      WorkspacePage.notes,
      WorkspacePage.tasks,
      WorkspacePage.calendar,
      WorkspacePage.inbox,
      WorkspacePage.overview,
    ]) {
      await _scene(t, 'page ${p.name}', () async {
        s.showWorkspacePage(p);
      }, all);
      await _scene(t, 'add sheet on ${p.name}', () async {
        await t.tap(_k('bar-add'));
      }, all);
      await _dismiss(t);
      await t.pumpAndSettle();
    }
    await _scene(t, 'project tab', () async {
      s.openProjectTab('p');
    }, all);
    await _scene(t, 'project add', () async {
      await t.tap(_k('bar-add'));
    }, all);
    await _dismiss(t);
    await t.pumpAndSettle();
    for (final tab in [
      ProjectTab.board,
      ProjectTab.calendar,
      ProjectTab.notes,
    ]) {
      await _scene(t, 'project ${tab.name}', () async {
        s.setProjectTab('p', tab);
      }, all);
    }
    await _scene(t, 'bulk select', () async {
      s.showWorkspacePage(WorkspacePage.tasks);
      await t.pumpAndSettle();
      s.toggleSelected('t1');
    }, all);
    await _scene(t, 'bulk select notes', () async {
      s.showWorkspacePage(WorkspacePage.notes);
      await t.pumpAndSettle();
      s.toggleSelected('n1');
    }, all);
    for (final uid in ['n1', 't1', 'e1']) {
      await _scene(t, 'item $uid', () async {
        await s.openNote(uid);
      }, all);
      await _scene(t, 'item $uid editing', () async {
        s.startEdit(uid);
      }, all);
    }
    await _scene(t, 'tab grid', () async {
      await s.openNote('n1');
      s.openTaskTab('t1');
      await t.pumpAndSettle();
      await t.tap(_k('bar-count'));
    }, all);
    await _scene(t, 'projects list', () async {
      await t.tap(_k('bar-count'));
      await t.pumpAndSettle();
      s.showHome();
      await t.pumpAndSettle();
      await t.tap(_k('space-chip'));
    }, all);
    // ignore: avoid_print
    print('VIOLATIONS (${all.length}):\n${all.join('\n')}');
    expect(all, isEmpty, reason: all.join('\n'));
  });
}
