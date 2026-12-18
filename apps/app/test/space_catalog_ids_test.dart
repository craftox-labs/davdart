import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the first local workspace and the system Space get distinct ids', () {
    final storage = MemoryStorage();
    final c = SpaceCatalog(storage);
    final w = c.add('visual-test');
    final ids = c.spaces.map((s) => s.id).toList();
    expect(ids.toSet().length, ids.length);
    expect(c.isSystemSpace(w.id), isFalse);
    expect(c.workspaces.map((s) => s.name), ['visual-test']);
    expect(c.userSpaceInfo?.name, SpaceCatalog.systemSpaceName);
  });

  test('a saved list with a clashing id is repaired on load', () {
    final storage = MemoryStorage()
      ..write(
        'davdart.spaces.v1',
        '[{"id":"sp-1000","name":"visual-test","system":true},'
            '{"id":"sp-1000","name":"Inbox","system":true}]',
      )
      ..write('davdart.me.v1', 'sp-1000')
      ..write('davdart.currentspace.v1', 'sp-1000');
    final c = SpaceCatalog(storage);
    expect(c.workspaces.single.id, 'sp-1000');
    expect(c.workspaces.single.name, 'visual-test');
    final sys = c.userSpaceInfo!;
    expect(sys.name, SpaceCatalog.systemSpaceName);
    expect(sys.id, isNot('sp-1000'));
    expect(storage.read('davdart.me.v1'), sys.id);
    expect(c.current, 'sp-1000');
    // The repair is saved, so a reload sees no clash.
    final again = SpaceCatalog(storage);
    expect(again.spaces.map((s) => s.id).toSet().length, 2);
    expect(again.workspaces.single.id, 'sp-1000');
  });
}
