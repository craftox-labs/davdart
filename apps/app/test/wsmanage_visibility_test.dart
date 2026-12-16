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

void main() {
  testWidgets('a hidden workspace leaves the rail but stays in the panel', (
    t,
  ) async {
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = await _state();
    final c = s.catalog!;
    final other = c.spaces.firstWhere((e) => e.name == 'Other');
    c.setHidden(other.id, hidden: true);
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();
    expect(find.byKey(Key('rail-ws-${other.id}')), findsNothing);
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pumpAndSettle();
    final row = find.byKey(Key('space-${other.id}'));
    expect(row, findsOneWidget);
    expect(
      find.ancestor(
        of: row,
        matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity < 1),
      ),
      findsWidgets,
    );
    await t.tap(find.byKey(Key('space-toggle-${other.id}')));
    await t.pumpAndSettle();
    expect(find.byKey(Key('rail-ws-${other.id}')), findsOneWidget);
    expect(
      find.ancestor(
        of: row,
        matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity < 1),
      ),
      findsNothing,
    );
    await t.tap(find.byKey(Key('space-toggle-${other.id}')));
    await t.pumpAndSettle();
    expect(find.byKey(Key('rail-ws-${other.id}')), findsNothing);
    expect(s.currentSpaceId, s.catalog!.userSpaceId);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the ⋯ menu of a hidden workspace in Account opens it', (
    t,
  ) async {
    t.view.physicalSize = const Size(390, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = await _state();
    final c = s.catalog!;
    final other = c.spaces.firstWhere((e) => e.name == 'Other');
    c.setHidden(other.id, hidden: true);
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('menu')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('space-more-${other.id}')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('ws-menu-open-${other.id}')));
    await t.pumpAndSettle();
    expect(s.currentSpaceId, other.id);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets(
    'the user space is listed in Account Workspaces but cannot be hidden',
    (t) async {
      t.view.physicalSize = const Size(1400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final s = await _state();
      final me = s.catalog!.userSpaceId!;
      await t.pumpWidget(DavdartApp(state: s));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('rail-account')));
      await t.pumpAndSettle();
      // The user space is listed like any other, but cannot be hidden.
      expect(find.byKey(Key('space-$me')), findsOneWidget);
      expect(find.byKey(Key('space-toggle-$me')), findsNothing);
      expect(find.byKey(Key('space-more-$me')), findsOneWidget);
      expect(find.byKey(const Key('workspaces-label')), findsOneWidget);
      expect(s.currentSpaceId, me); // and the user space still works
    },
  );

  testWidgets('tapping a row does not switch or leave Account', (t) async {
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = await _state();
    final other = s.catalog!.spaces.firstWhere((e) => e.name == 'Other');
    final before = s.currentSpaceId;
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('space-${other.id}')));
    await t.pumpAndSettle();
    expect(s.currentSpaceId, before);
    expect(find.byKey(Key('space-${other.id}')), findsOneWidget);
  });

  testWidgets('hiding the open workspace falls back to the user space', (
    t,
  ) async {
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = await _state();
    final other = s.catalog!.spaces.firstWhere((e) => e.name == 'Other');
    await s.switchSpace(other.id);
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('space-toggle-${other.id}')));
    await t.pumpAndSettle();
    expect(s.currentSpaceId, s.catalog!.userSpaceId);
    expect(
      s.catalog!.spaces.firstWhere((e) => e.id == other.id).hidden,
      isTrue,
    );
    expect(find.byKey(Key('rail-ws-${other.id}')), findsNothing);
    expect(find.byKey(Key('space-${other.id}')), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a visible overflow button opens the row menu', (t) async {
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = await _state();
    final other = s.catalog!.spaces.firstWhere((e) => e.name == 'Other');
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('space-more-${other.id}')));
    await t.pumpAndSettle();
    expect(find.byKey(Key('ws-menu-settings-${other.id}')), findsOneWidget);
    expect(find.byKey(Key('ws-menu-remove-${other.id}')), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
  });
}
