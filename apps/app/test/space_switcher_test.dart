import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart' show WorkspacePage;
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Future<(AppState, String, String)> _app(WidgetTester t) async {
  t.view.physicalSize = const Size(400, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final prefs = MemoryStorage();
  final c = catalogWithPlanning(
    prefs,
    planningSeed: SeedNotes([Note(uid: 'a', summary: 'Alpha')]),
  );
  final other = c.add('Other');
  final third = c.add('Third');
  final s = AppState(c.sourceFor(c.current!), prefs: prefs, catalog: c);
  await s.load();
  await s.switchSpace(other.id);
  await t.pumpWidget(DavdartApp(state: s));
  await t.pumpAndSettle();
  return (s, other.id, third.id);
}

void main() {
  testWidgets(
    'the chip opens the switcher: user space first, current checked',
    (t) async {
      final (s, other, third) = await _app(t);
      await t.tap(_k('space-chip'));
      await t.pumpAndSettle();
      expect(_k('menu-sheet'), findsOneWidget);
      expect(_k('projects-view'), findsNothing);
      final home = s.catalog!.userSpaceId!;
      final ys = [
        for (final id in [home, other, third])
          t.getRect(_k('switch-space-$id')).top,
      ];
      expect(ys, [...ys]..sort());
      expect(
        t.getRect(_k('switch-space-$other')).height,
        greaterThanOrEqualTo(44),
      );
      expect(_k('switch-space-on-$other'), findsOneWidget);
      expect(_k('switch-space-on-$home'), findsNothing);
      expect(_k('switch-space-on-$third'), findsNothing);
      // The user space is named like any workspace.
      expect(find.text('Planning'), findsWidgets);
      expect(_k('switch-delete'), findsOneWidget);
    },
  );

  testWidgets('a tap switches the Space and closes the sheet', (t) async {
    final (s, other, third) = await _app(t);
    await t.tap(_k('space-chip'));
    await t.pumpAndSettle();
    await t.tap(_k('switch-space-$third'));
    await t.pumpAndSettle();
    expect(s.currentSpaceId, third);
    expect(_k('menu-sheet'), findsNothing);
    // The user space: ordinary settings, and there is no delete.
    await t.tap(_k('space-chip'));
    await t.pumpAndSettle();
    final home = s.catalog!.userSpaceId!;
    await t.tap(_k('switch-space-$home'));
    await t.pumpAndSettle();
    expect(s.currentSpaceId, home);
    await t.tap(_k('space-chip'));
    await t.pumpAndSettle();
    expect(find.text('Workspace settings…'), findsOneWidget);
    expect(_k('switch-delete'), findsNothing);
    expect(_k('switch-space-on-$home'), findsOneWidget);
    expect(_k('switch-space-on-$other'), findsNothing);
  });

  testWidgets('Back closes the sheet before anything else', (t) async {
    final (s, other, _) = await _app(t);
    await t.tap(_k('space-chip'));
    await t.pumpAndSettle();
    expect(await t.binding.handlePopRoute(), isTrue);
    await t.pumpAndSettle();
    expect(_k('menu-sheet'), findsNothing);
    expect(s.currentSpaceId, other);
  });

  testWidgets('the Projects row reaches the Projects panel', (t) async {
    await _app(t);
    await t.tap(_k('space-chip'));
    await t.pumpAndSettle();
    await t.tap(_k('switch-projects'));
    await t.pumpAndSettle();
    expect(_k('menu-sheet'), findsNothing);
    expect(_k('projects-view'), findsOneWidget);
  });

  testWidgets('New Workspace… opens its dialog after the sheet closes', (
    t,
  ) async {
    await _app(t);
    await t.tap(_k('space-chip'));
    await t.pumpAndSettle();
    await t.tap(_k('switch-new'));
    await t.pumpAndSettle();
    expect(_k('menu-sheet'), findsNothing);
    expect(find.text('New Workspace'), findsWidgets);
  });

  testWidgets('the bottom Home shows My work over another Space', (t) async {
    final (s, other, _) = await _app(t);
    expect(s.currentSpaceId, other);
    await t.tap(_k('bar-home'));
    await t.pumpAndSettle();
    // My work is global: no switch.
    expect(s.currentSpaceId, other);
    expect(s.workspacePage, WorkspacePage.myWork);
    expect(s.activeTab, isNull);
  });

  testWidgets('the bottom Home leaves an open grid for Home', (t) async {
    final (s, _, _) = await _app(t);
    s.openNoteTab('a');
    await t.pumpAndSettle();
    await t.tap(_k('bar-count'));
    await t.pumpAndSettle();
    expect(_k('open-grid'), findsOneWidget);
    await t.tap(_k('bar-home'));
    await t.pumpAndSettle();
    expect(_k('open-grid'), findsNothing);
    expect(s.workspacePage, WorkspacePage.myWork);
  });

  testWidgets('the grid lists every Space with its tabs; a row jumps', (
    t,
  ) async {
    final (s, other, third) = await _app(t);
    // The seeded note lives in the user's own Space: open it there, then
    // leave.
    final plan = SpaceCatalog.planningId;
    expect(plan, s.catalog!.userSpaceId);
    await s.switchSpace(plan);
    s.openNoteTab('a');
    await s.switchSpace(other);
    await t.pumpAndSettle();
    await t.tap(_k('bar-count'));
    await t.pumpAndSettle();
    for (final id in [plan, other, third]) {
      expect(_k('grid-card-ws-$id'), findsOneWidget);
    }
    expect(_k('grid-card-n:a'), findsOneWidget);
    // The tab sits under its own Space's row, before the next Space's.
    final y = t.getRect(_k('grid-card-n:a')).top;
    expect(y, greaterThan(t.getRect(_k('grid-card-ws-$plan')).top));
    expect(y, lessThan(t.getRect(_k('grid-card-ws-$other')).top));
    // Another Space's row opens that Space's Home and closes the grid.
    await t.tap(_k('grid-card-ws-$third'));
    await t.pumpAndSettle();
    expect(_k('open-grid'), findsNothing);
    expect(s.currentSpaceId, third);
    expect(s.activeTab, isNull);
    // A tab of another Space switches to it.
    await t.tap(_k('bar-count'));
    await t.pumpAndSettle();
    await t.tap(_k('grid-card-n:a'));
    await t.pumpAndSettle();
    expect(s.currentSpaceId, plan);
    expect(s.activeTab?.id, 'a');
  });

  testWidgets('the grid closes a tab of another Space without leaving', (
    t,
  ) async {
    final (s, other, _) = await _app(t);
    final home = s.catalog!.userSpaceId!;
    await s.switchSpace(home);
    s.openNoteTab('a');
    await s.switchSpace(other);
    await t.pumpAndSettle();
    expect(s.openTabsOf(home), hasLength(1));
    await t.tap(_k('bar-count'));
    await t.pumpAndSettle();
    expect(find.text('Alpha'), findsOneWidget);
    await t.tap(_k('grid-close-n:a'));
    await t.pumpAndSettle();
    expect(_k('grid-card-n:a'), findsNothing);
    expect(s.openTabsOf(home), isEmpty);
    expect(s.currentSpaceId, other);
  });
}
