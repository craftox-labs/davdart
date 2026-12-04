import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';

Future<AppState> _state() async {
  final storage = MemoryStorage();
  final c = catalogWithPlanning(storage);
  c.add('Other');
  final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
  await s.load();
  return s;
}

Future<AppState> _pump(WidgetTester t, Size size) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final s = await _state();
  await t.pumpWidget(DavdartApp(state: s));
  await t.pumpAndSettle();
  return s;
}

void main() {
  testWidgets('the rail ends in Account and Settings, no Views or Workspaces', (
    t,
  ) async {
    await _pump(t, const Size(1400, 900));
    expect(find.byKey(const Key('rail-account')), findsOneWidget);
    expect(find.byKey(const Key('rail-settings')), findsOneWidget);
    expect(find.byKey(const Key('rail-views')), findsNothing);
    expect(find.byKey(const Key('rail-spaces')), findsNothing);
  });

  testWidgets('Account holds the workspace management', (t) async {
    final s = await _pump(t, const Size(1400, 900));
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pumpAndSettle();
    expect(s.section, Section.account);
    expect(find.text('Account'), findsWidgets);
    expect(find.text('WORKSPACES'), findsOneWidget);
    expect(find.text('New Workspace…'), findsOneWidget);
    expect(find.text('Rename this workspace…'), findsOneWidget);
    expect(find.byKey(Key('space-${s.spaces.last.id}')), findsOneWidget);
  });

  testWidgets('Settings has no workspace or server items', (t) async {
    await _pump(t, const Size(1400, 900));
    await t.tap(find.byKey(const Key('rail-settings')));
    await t.pumpAndSettle();
    expect(find.text('APPEARANCE'), findsOneWidget);
    expect(find.text('WORKSPACES'), findsNothing);
    expect(find.text('SERVER'), findsNothing);
    expect(find.text('New Workspace…'), findsNothing);
  });

  testWidgets('phone menu: Account and Settings, no Views or Workspaces', (
    t,
  ) async {
    await _pump(t, const Size(390, 800));
    await t.tap(find.byKey(const Key('menu')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('rail-account')), findsOneWidget);
    expect(find.byKey(const Key('rail-settings')), findsOneWidget);
    expect(find.byKey(const Key('rail-views')), findsNothing);
    expect(find.byKey(const Key('rail-spaces')), findsNothing);
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pumpAndSettle();
    expect(find.text('New Workspace…'), findsOneWidget);
  });
}
