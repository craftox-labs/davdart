import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/tab_state.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

void main() {
  test('unsyncedIn counts local changes of a Space that is not open', () async {
    final storage = MemoryStorage();
    final c = catalogWithPlanning(storage);
    final other = c.add('Other');
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    await s.load();
    expect(await s.unsyncedIn(other.id), 0);
    await c.sourceFor(other.id).save(Note(uid: 'n1', summary: 'Mine'));
    await c.sourceFor(other.id).save(Note(uid: 'n2', summary: 'Mine 2'));
    expect(await s.unsyncedIn(other.id), 2);
  });

  test(
    'removing the last Space leaves none and clears its leftovers',
    () async {
      // No user-space pair on this device: the only Space is removable.
      final storage = MemoryStorage()..write('davdart.me.v1', '');
      final c = catalogWithPlanning(storage, legacy: true);
      final only = c.current!;
      final s = AppState(c.sourceFor(only), prefs: storage, catalog: c);
      await s.load();
      storage.write('davdart.tabs.v1.$only', '[]');
      storage.write('davdart.cal.scale.v1.$only.events', 'week');
      storage.write('davdart.activetab.v1.$only', 'x');
      await s.removeSpace(only);
      expect(c.spaces, isEmpty);
      expect(c.current, isNull);
      expect(storage.read('davdart.tabs.v1.$only'), isNull);
      expect(storage.read('davdart.cal.scale.v1.$only.events'), isNull);
      expect(storage.read('davdart.activetab.v1.$only'), isNull);
      expect(s.navHistory.isEmpty, isTrue);
    },
  );

  test(
    'removing the last open Space does not rewrite its strip or default scope',
    () async {
      // No user-space pair on this device: the only Space is removable.
      final storage = MemoryStorage()..write('davdart.me.v1', '');
      final c = catalogWithPlanning(
        storage,
        planningSeed: SeedNotes([Note(uid: 'a', summary: 'Alpha')]),
      );
      final only = c.current!;
      storage
        ..write('davdart.tabs.v1.$only', '["n:a"]')
        ..write('davdart.activetab.v1.$only', 'n:a')
        ..write('davdart.scope.v1', '{"default":"folder"}');
      final s = AppState(c.sourceFor(only), prefs: storage, catalog: c);
      await s.load();
      // An untagged tab of a kind that cannot be verified, and a non-null
      // scope, are what a stray prune would save back under the Space's dead
      // key and under 'default'.
      s.session.tabs.add(DocTab.task('untagged'));
      s.session.taskError = 'offline';
      s.scopeUid = 'folder';

      await s.removeSpace(only);

      expect(storage.read('davdart.tabs.v1.$only'), isNull);
      expect(storage.read('davdart.activetab.v1.$only'), isNull);
      expect(storage.read('davdart.scope.v1'), '{"default":"folder"}');
    },
  );

  test('removeSpace drops scope and recents of that Space only', () async {
    final storage = MemoryStorage();
    final c = catalogWithPlanning(storage);
    final other = c.add('Other');
    final open = c.current!;
    // Seed a scope and recents for both Spaces before loading.
    storage.write('davdart.scope.v1', '{"${other.id}":"x","$open":"y"}');
    storage.write(
      'davdart.recents.v1',
      '{"${other.id}":["r1"],"$open":["r2"]}',
    );
    final s = AppState(c.sourceFor(open), prefs: storage, catalog: c);
    await s.load();
    storage.write('davdart.tabs.v1.${other.id}', '[]');
    storage.write('davdart.tabs.v1.$open', '["keep"]');
    await s.removeSpace(other.id);
    expect(storage.read('davdart.tabs.v1.${other.id}'), isNull);
    expect(storage.read('davdart.tabs.v1.$open'), '["keep"]');
    final scope = storage.read('davdart.scope.v1')!;
    expect(scope, isNot(contains(other.id)));
    expect(scope, contains(open));
    final recents = storage.read('davdart.recents.v1')!;
    expect(recents, isNot(contains(other.id)));
    expect(recents, contains(open));
    // Open Space history and tabs are per open Space: untouched.
    expect(s.currentSpaceId, open);
  });

  test(
    'deleteSpace still removes the open non-gone Space only locally',
    () async {
      final storage = MemoryStorage();
      final c = catalogWithPlanning(storage);
      final other = c.add('Other');
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      await s.load();
      final keep = c.workspaces.firstWhere((e) => e.id != other.id).id;
      await s.switchSpace(other.id);
      await s.deleteSpace();
      expect(c.workspaces.map((e) => e.id), [keep]);
      expect(s.currentSpaceId, keep);
    },
  );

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

  dirtyWarning();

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
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pumpAndSettle();
    // Every non-active Space offers the action, gone or not.
    await t.tap(find.byKey(Key('space-${fine.id}')), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    expect(find.byKey(Key('ws-menu-remove-${fine.id}')), findsOneWidget);
    await t.tapAt(const Offset(1400, 10));
    await t.pumpAndSettle();
    await t.tap(
      find.byKey(Key('space-${other.id}')),
      buttons: kSecondaryButton,
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('ws-menu-remove-${other.id}')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('space-remove-text')), findsOneWidget);
    expect(
      t.widget<Text>(find.byKey(const Key('space-remove-text'))).data,
      isNot(contains('Warning')),
    );
    await t.tap(find.byKey(const Key('space-remove-confirm')));
    await t.pumpAndSettle();
    expect(c.spaces.any((e) => e.id == other.id), isFalse);
  });
}

void dirtyWarning() {
  testWidgets('the remove dialog warns only when changes are unsynced', (
    t,
  ) async {
    t.view.physicalSize = const Size(1500, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final storage = MemoryStorage();
    final c = catalogWithPlanning(storage);
    final other = c.add('Other');
    c.gone.add(other.id);
    await t.runAsync(
      () => c.sourceFor(other.id).save(Note(uid: 'n1', summary: 'Mine')),
    );
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    await t.runAsync(s.load);
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('rail-account')));
    await t.pumpAndSettle();
    await t.tap(
      find.byKey(Key('space-${other.id}')),
      buttons: kSecondaryButton,
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('ws-menu-remove-${other.id}')));
    await t.pumpAndSettle();
    expect(
      t.widget<Text>(find.byKey(const Key('space-remove-text'))).data,
      contains('1 note has changes that are not synced'),
    );
  });
}
