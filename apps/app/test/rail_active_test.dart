import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/shell_frame.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

/// The app on a catalog: the user's own Space open, one other workspace beside
/// it, laid out with the rail on [side].
Future<(AppState, String)> _app(WidgetTester t, LayoutSide side) async {
  t.view.physicalSize = const Size(1400, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final storage = MemoryStorage();
  final c = catalogWithPlanning(storage);
  final other = c.add('Other');
  final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
  await s.load();
  s.setLayoutSide(side);
  await t.pumpWidget(DavdartApp(state: s));
  await t.pumpAndSettle();
  return (s, other.id);
}

/// [id] is the one current place on the rail, drawn as the shared joined tab,
/// whose body sweeps across the rail margin and the panel's border to the
/// content panel's edge: the side panel's edge while one is docked, the
/// content's while it is folded. Its flare stays on the panel, below its top.
void _expectJoinedTab(WidgetTester t, String id, LayoutSide side) {
  final active = t
      .widgetList<SectionButton>(find.byType(SectionButton))
      .where((b) => b.active)
      .map((b) => b.def.id)
      .toList();
  expect(active, [id], reason: 'one item is the current place');
  final tab = find.descendant(of: _k('rail-$id'), matching: _k('rail-tab'));
  expect(tab, findsOneWidget, reason: '$id is drawn as the joined tab');
  // No other item paints a tab beside it.
  expect(_k('rail-tab'), findsOneWidget, reason: id);

  final painter = t.widget<CustomPaint>(tab).painter! as RailTabPainter;
  final z = Tokens.light;
  expect(painter.fill, z.activeItem, reason: id);
  expect(painter.border, z.panelBorder, reason: id);
  expect(painter.borderWidth, z.borders.hairline, reason: id);
  expect(painter.radius, z.radii.tab, reason: id);
  expect(painter.flip, side == LayoutSide.end, reason: id);

  final box = t.getRect(tab);
  final body = painter.body(box.size).shift(box.topLeft);
  final panel = t.getRect(_k('shell-panel'));
  final edge = side == LayoutSide.end ? panel.right : panel.left;
  if (side == LayoutSide.end) {
    expect(body.left, closeTo(edge - z.borders.hairline, 1), reason: id);
  } else {
    expect(body.right, closeTo(edge + z.borders.hairline, 1), reason: id);
  }
  // The tab spans the rail margin: the item's edge facing the panel, plus the
  // margin, is the panel's edge.
  final outer = side == LayoutSide.end ? box.left : box.right;
  expect(painter.margin, closeTo((edge - outer).abs(), 1), reason: id);
  // Its concave corner lands on the panel, not over the header row above it.
  expect(
    body.top - painter.radius,
    greaterThanOrEqualTo(panel.top),
    reason: id,
  );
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
  for (final side in LayoutSide.values) {
    testWidgets('every active rail item joins the content, ${side.name}', (
      t,
    ) async {
      final (state, other) = await _app(t, side);

      // The personal group starts so that its first item is level with the
      // page's title row. No personal page is open yet.
      expect(t.getRect(_k('rail-home')).top, Tokens.light.railGroupTop);
      expect(_k('ws-page-tasks'), findsNothing);
      expect(_k('ws-page-calendar'), findsNothing);

      // Home: reached by the rail's own press, the side panel folded; at
      // startup, with the panel docked.
      await t.tap(_k('rail-home'));
      await t.pumpAndSettle();
      expect(state.sidebarCollapsed, isTrue);
      _expectJoinedTab(t, 'home', side);
      // The Home icon is level with the Home title row.
      expect(
        t.getCenter(_k('rail-home')).dy,
        closeTo(t.getCenter(_k('page-header')).dy, 1),
      );

      // The second item's tab flares up onto the rule under the page's title
      // row, so no gap is left between the curve and the rule.
      await t.tap(_k('rail-notes'));
      await t.pumpAndSettle();
      final z = Tokens.light;
      expect(
        t.getRect(_k('rail-tab')).top - z.radii.tab,
        closeTo(
          t.getRect(_k('shell-panel')).top +
              z.borders.hairline +
              z.sizes.paneHeader,
          1,
        ),
      );

      // A personal page: its own page in the main area, panel folded.
      await t.tap(_k('rail-notes'));
      await t.pumpAndSettle();
      expect(state.workspacePage, WorkspacePage.notes);
      expect(state.sidebarCollapsed, isTrue);
      _expectJoinedTab(t, 'notes', side);

      // Tasks and Events take the main area too, with empty tabs and the
      // docked panel (and its header) folded away.
      await t.tap(_k('rail-tasks'));
      await t.pumpAndSettle();
      expect(_k('ws-page-tasks'), findsOneWidget);
      expect(state.workspacePage, WorkspacePage.tasks);
      expect(state.tabs, isEmpty);
      expect(state.sidebarCollapsed, isTrue);
      expect(_k('home-page'), findsNothing);
      expect(_k('side-header'), findsNothing);
      _expectJoinedTab(t, 'tasks', side);
      await t.tap(_k('rail-events'));
      await t.pumpAndSettle();
      expect(_k('ws-page-calendar'), findsOneWidget);
      expect(state.workspacePage, WorkspacePage.calendar);
      expect(state.sidebarCollapsed, isTrue);
      expect(_k('side-header'), findsNothing);
      _expectJoinedTab(t, 'events', side);

      // A workspace avatar, with that workspace's side panel docked.
      await t.tap(_k('rail-ws-$other'));
      await t.pumpAndSettle();
      expect(state.sidebarCollapsed, isFalse);
      expect(state.currentSpaceId, other);
      _expectJoinedTab(t, 'ws-$other', side);

      // A panel section at the bottom of the rail.
      await t.tap(_k('rail-settings'));
      await t.pumpAndSettle();
      expect(state.section, Section.settings);
      _expectJoinedTab(t, 'settings', side);
    });
  }

  testWidgets('a folded personal page keeps the same tab as a docked panel', (
    t,
  ) async {
    final (state, _) = await _app(t, LayoutSide.start);
    // The panel starts docked, but My work is showing: it alone is lit.
    expect(state.sidebarCollapsed, isFalse);
    _expectJoinedTab(t, 'home', LayoutSide.start);
    final docked = t.getRect(_k('rail-tab'));
    // Folding the panel keeps My work lit, drawn as the same tab shape.
    state.setSidebarCollapsed(true);
    await t.pumpAndSettle();
    _expectJoinedTab(t, 'home', LayoutSide.start);
    expect(t.getRect(_k('rail-tab')).size, docked.size);
  });
}
