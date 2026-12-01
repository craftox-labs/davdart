import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

import 'item_store_fakes.dart';

void main() {
  test('removing a Space finishes even when its records cannot be', () async {
    final storage = MemoryStorage();
    final c = SpaceCatalog(storage, items: BrokenItemStore());
    final one = c.add('One');
    final two = c.add('Two');
    // Legacy keys belong to the Space being removed.
    storage.write('sp.${one.id}.davdart.space.v1', 'legacy');
    storage.write('sp.${one.id}.tasks.v1', 'legacy');

    expect(await c.remove(one.id), isTrue);

    expect(c.spaces.map((s) => s.id), [two.id]);
    expect(c.current, isNot(one.id));
    expect(storage.read('sp.${one.id}.davdart.space.v1'), isNull);
    expect(storage.read('sp.${one.id}.tasks.v1'), isNull);
    // The removal is saved, so a reload does not bring the Space back.
    final again = SpaceCatalog(storage, items: BrokenItemStore());
    expect(again.spaces.map((s) => s.id), [two.id]);
  });

  test(
    'removing the open Space opens its neighbour, not the dead one',
    () async {
      final storage = MemoryStorage();
      final c = SpaceCatalog(storage, items: BrokenItemStore());
      final one = c.add('One');
      final two = c.add('Two');
      final three = c.add('Three');
      c.select(two.id);

      expect(await c.remove(two.id), isTrue);

      expect(c.current, three.id);
      expect(c.spaces.map((s) => s.id), [one.id, three.id]);
    },
  );
}
