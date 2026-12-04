import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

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
    await t.tap(row, buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('menu-space-show-${other.id}')));
    await t.pumpAndSettle();
    expect(find.byKey(Key('rail-ws-${other.id}')), findsOneWidget);
    expect(
      find.ancestor(
        of: row,
        matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity < 1),
      ),
      findsNothing,
    );
    await t.tap(row, buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('menu-space-hide-${other.id}')));
    await t.pumpAndSettle();
    expect(find.byKey(Key('rail-ws-${other.id}')), findsNothing);
  });

  testWidgets('the user space has no hide, remove or server delete', (t) async {
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = await _state();
    final me = s.catalog!.userSpaceId!;
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('space-$me')), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    for (final key in [
      'menu-space-hide-$me',
      'menu-space-remove-$me',
      'menu-space-delete-server-$me',
    ]) {
      final item = find.byKey(Key(key));
      expect(item, findsOneWidget, reason: key);
      expect(t.widget<FItem>(item).enabled, isFalse, reason: key);
    }
    expect(find.text('Your own workspace stays on the rail.'), findsOneWidget);
    expect(find.text('Your own workspace cannot be removed.'), findsOneWidget);
    expect(
      find.text('Your own workspace cannot be deleted from the server.'),
      findsOneWidget,
    );
    await t.tap(find.byKey(Key('menu-space-hide-$me')));
    await t.pumpAndSettle();
    expect(s.catalog!.spaces.firstWhere((e) => e.id == me).hidden, isFalse);
  });

  testWidgets('the open workspace cannot be hidden', (t) async {
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final s = await _state();
    await s.switchSpace(s.catalog!.spaces.last.id); // not the user space
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pumpAndSettle();
    await t.tap(
      find.byKey(Key('space-${s.catalog!.current}')),
      buttons: kSecondaryButton,
    );
    await t.pumpAndSettle();
    final item = find.byKey(Key('menu-space-hide-${s.catalog!.current}'));
    expect(item, findsOneWidget);
    expect(t.widget<FItem>(item).enabled, isFalse);
    expect(find.text('The open workspace stays on the rail.'), findsOneWidget);
  });
}
