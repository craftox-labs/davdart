import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

SpaceCatalog _catalog(MemoryStorage storage) => SpaceCatalog(storage);

void main() {
  test('userSpaceId is the default local Space and persists', () {
    final storage = MemoryStorage();
    final c = _catalog(storage);
    expect(
      c.userSpaceId,
      isNull,
    ); // first-run: the first Space becomes the user space
    final first = c.add('Mine');
    c.add('Work');
    expect(c.userSpaceId, first.id);
    expect(storage.read('davdart.me.v1'), first.id);
    expect(_catalog(storage).userSpaceId, first.id);
  });

  test('a stored user space that vanished is created again', () {
    final storage = MemoryStorage()
      ..write('davdart.spaces.v1', '[{"id":"p","name":"P"}]')
      ..write('davdart.currentspace.v1', 'p')
      ..write('davdart.me.v1', 'gone');
    final c = _catalog(storage);
    expect(c.spaces.map((s) => s.id), contains('p'));
    expect(c.userSpaceId, isNot('gone'));
    expect(c.userSpaceInfo!.name, 'My workspace');
    expect(c.userSpaceId, isNot('p'));
    expect(c.spaces.any((s) => s.id == c.userSpaceId), isTrue);
    expect(storage.read('davdart.me.v1'), c.userSpaceId);
  });

  test('a vanished user space is named from the stored account', () {
    final storage = MemoryStorage()
      ..write('davdart.spaces.v1', '[{"id":"p","name":"P"}]')
      ..write('davdart.currentspace.v1', 'p')
      ..write('davdart.me.v1', 'gone')
      ..write('davdart.account.v1', '{"user":"tm","password":"pw"}');
    final c = _catalog(storage);
    expect(c.userSpaceInfo!.name, 'tm');
  });

  test('The user space is never hidden, removed or deleted here', () async {
    final storage = MemoryStorage()
      ..write(
        'davdart.spaces.v1',
        '[{"id":"planning","name":"Planning","hidden":true}]',
      );
    final c = _catalog(storage);
    expect(c.userSpaceId, 'planning');
    expect(c.spaces.single.hidden, isFalse); // old hidden flag ignored
    c.setHidden('planning', hidden: true);
    expect(c.spaces.single.hidden, isFalse);
    expect(await c.remove('planning'), isFalse);
    expect(c.spaces.single.id, 'planning');
    expect(
      await c.deleteOnServer('planning', confirmName: 'Planning'),
      isNotNull,
    );
  });

  test(
    'User-space items mount the user space through the guarded switch',
    () async {
      final storage = MemoryStorage()
        ..write(
          'davdart.spaces.v1',
          '[{"id":"planning","name":"Planning"},{"id":"other","name":"Other"}]',
        );
      final c = _catalog(storage);
      final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
      expect(s.isUserSpaceMounted, isTrue);
      expect(await s.switchSpace('other'), isTrue);
      expect(s.isUserSpaceMounted, isFalse);
      expect(await s.mountUserSpace(), isTrue);
      expect(s.currentSpaceId, c.userSpaceId);
      expect(s.isUserSpaceMounted, isTrue);
      s.dispose();
    },
  );
}
