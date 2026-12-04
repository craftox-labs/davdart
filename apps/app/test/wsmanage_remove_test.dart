import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'catalog_helper.dart';

void main() {
  testWidgets('a normal workspace can be removed from the row menu', (t) async {
    t.view.physicalSize = const Size(1400, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final storage = MemoryStorage();
    final c = catalogWithPlanning(storage);
    final other = c.add('Other');
    final active = c.current!;
    final s = AppState(c.sourceFor(active), prefs: storage, catalog: c);
    await t.runAsync(s.load);
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pumpAndSettle();
    // The open workspace is never removed from under the user.
    await t.tap(find.byKey(Key('space-$active')), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    // the user space keeps a disabled entry with a reason rather than hiding the row.
    expect(
      t.widget<FItem>(find.byKey(Key('menu-space-remove-$active'))).enabled,
      isFalse,
    );
    await t.tapAt(const Offset(1300, 10));
    await t.pumpAndSettle();
    await t.tap(
      find.byKey(Key('space-${other.id}')),
      buttons: kSecondaryButton,
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('menu-space-remove-${other.id}')));
    await t.pumpAndSettle();
    expect(
      t.widget<Text>(find.byKey(const Key('space-remove-text'))).data,
      contains('stay on the server'),
    );
    await t.tap(find.byKey(const Key('space-remove-confirm')));
    await t.pumpAndSettle();
    expect(c.spaces.map((e) => e.id), [active]);
    expect(c.gone, isNot(contains(other.id)));
    expect(s.currentSpaceId, active);
  });
}
