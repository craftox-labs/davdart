import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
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
  testWidgets('the chip opens the switcher: Home first, current checked', (
    t,
  ) async {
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
    // Home is named Home, and its settings entry says so; no delete.
    expect(find.text('Home'), findsWidgets);
    expect(_k('switch-delete'), findsOneWidget);
  });

  testWidgets('a tap switches the Space and closes the sheet', (t) async {
    final (s, other, third) = await _app(t);
    await t.tap(_k('space-chip'));
    await t.pumpAndSettle();
    await t.tap(_k('switch-space-$third'));
    await t.pumpAndSettle();
    expect(s.currentSpaceId, third);
    expect(_k('menu-sheet'), findsNothing);
    // Home: settings say Home settings, and there is no delete.
    await t.tap(_k('space-chip'));
    await t.pumpAndSettle();
    final home = s.catalog!.userSpaceId!;
    await t.tap(_k('switch-space-$home'));
    await t.pumpAndSettle();
    expect(s.currentSpaceId, home);
    await t.tap(_k('space-chip'));
    await t.pumpAndSettle();
    expect(find.text('Home settings…'), findsOneWidget);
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
}
