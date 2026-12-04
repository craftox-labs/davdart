import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

SpaceCatalog _catalog(MemoryStorage storage) => SpaceCatalog(storage);

void main() {
  test('meId is the default local Space and persists', () {
    final storage = MemoryStorage();
    final c = _catalog(storage);
    expect(c.meId, isNull); // first-run: the first Space becomes Me
    final first = c.add('Mine');
    c.add('Work');
    expect(c.meId, first.id);
    expect(storage.read('davdart.me.v1'), first.id);
    expect(_catalog(storage).meId, first.id);
  });

  test('a stored Me that vanished is created again', () {
    final storage = MemoryStorage()
      ..write('davdart.spaces.v1', '[{"id":"p","name":"P"}]')
      ..write('davdart.currentspace.v1', 'p')
      ..write('davdart.me.v1', 'gone');
    final c = _catalog(storage);
    expect(c.spaces.map((s) => s.id), contains('p'));
    expect(c.meId, isNot('gone'));
    expect(c.meInfo!.name, 'Me');
    expect(c.meId, isNot('p'));
    expect(c.spaces.any((s) => s.id == c.meId), isTrue);
    expect(storage.read('davdart.me.v1'), c.meId);
  });

  test('Me is never hidden, removed or deleted here', () async {
    final storage = MemoryStorage()
      ..write(
        'davdart.spaces.v1',
        '[{"id":"planning","name":"Planning","hidden":true}]',
      );
    final c = _catalog(storage);
    expect(c.meId, 'planning');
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

  test('Me items mount the Me Space through the guarded switch', () async {
    final storage = MemoryStorage()
      ..write(
        'davdart.spaces.v1',
        '[{"id":"planning","name":"Planning"},{"id":"other","name":"Other"}]',
      );
    final c = _catalog(storage);
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    expect(s.isMeMounted, isTrue);
    expect(await s.switchSpace('other'), isTrue);
    expect(s.isMeMounted, isFalse);
    expect(await s.mountMe(), isTrue);
    expect(s.currentSpaceId, c.meId);
    expect(s.isMeMounted, isTrue);
    s.dispose();
  });
}
