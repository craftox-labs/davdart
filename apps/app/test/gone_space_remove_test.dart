import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';

void main() {
  test('removing a gone Space is local and keeps the open Space', () async {
    final storage = MemoryStorage();
    final c = catalogWithPlanning(storage);
    final other = c.add('Other');
    c.select(c.spaces.first.id);
    final open = c.current!;
    c.gone.add(other.id);
    storage.write('davdart.tabs.v1.${other.id}', '[]');
    storage.write('davdart.views.v1.${other.id}', '[]');
    final s = AppState(c.sourceFor(open), prefs: storage, catalog: c);
    await s.load();
    await s.removeSpace(other.id);
    expect(c.spaces.any((e) => e.id == other.id), isFalse);
    expect(c.gone, isNot(contains(other.id)));
    expect(c.current, open);
    expect(storage.read('davdart.tabs.v1.${other.id}'), isNull);
    expect(storage.read('davdart.views.v1.${other.id}'), isNull);
  });

  test('removing the open gone Space switches to its neighbour', () async {
    final storage = MemoryStorage();
    final c = catalogWithPlanning(storage);
    final other = c.add('Other');
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    await s.load();
    await s.switchSpace(other.id);
    c.gone.add(other.id);
    await s.removeSpace(other.id);
    expect(c.spaces.any((e) => e.id == other.id), isFalse);
    expect(c.current, isNot(other.id));
    expect(s.currentSpaceId, c.current);
  });

  testWidgets('a gone Space row menu removes it after confirming', (t) async {
    t.view.physicalSize = const Size(1500, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final storage = MemoryStorage();
    final c = catalogWithPlanning(storage);
    final other = c.add('Other');
    final fine = c.add('Fine');
    c.gone.add(other.id);
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    await t.runAsync(s.load);
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('rail-spaces')));
    await t.pumpAndSettle();
    // Only a gone Space offers the action.
    await t.tap(find.byKey(Key('space-${fine.id}')), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.byKey(Key('menu-space-remove-${fine.id}')), findsNothing);
    await t.tapAt(const Offset(1400, 10));
    await t.pumpAndSettle();
    await t.tap(
      find.byKey(Key('space-${other.id}')),
      buttons: kSecondaryButton,
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('menu-space-remove-${other.id}')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('space-remove-text')), findsOneWidget);
    await t.tap(find.byKey(const Key('space-remove-confirm')));
    await t.pumpAndSettle();
    expect(c.spaces.any((e) => e.id == other.id), isFalse);
  });
}
