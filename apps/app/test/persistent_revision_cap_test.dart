import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/item_store.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/persistent_store.dart';
import 'package:flutter_test/flutter_test.dart';

Revision _rev(String uid, int i) => Revision(
  uid: uid,
  at: DateTime.utc(2026, 1, 1, 0, 0, i),
  reason: 'r$i',
  summary: '',
  body: '',
);

void main() {
  test(
    'revisions are capped per item at kRevisionCap, oldest dropped',
    () async {
      final store = PersistentNoteStore(MemoryStorage());
      for (var i = 0; i < kRevisionCap + 5; i++) {
        await store.addRevision(_rev('n1', i));
      }
      final kept = await store.revisions('n1');
      expect(kept, hasLength(kRevisionCap));
      // Oldest dropped first: the first kept is revision index 5.
      expect(kept.first.reason, 'r5');
      expect(kept.last.reason, 'r${kRevisionCap + 4}');
    },
  );

  test('each item keeps its own cap; other items are untouched', () async {
    final store = PersistentNoteStore(MemoryStorage());
    await store.addRevision(_rev('a', 0));
    for (var i = 0; i < kRevisionCap + 3; i++) {
      await store.addRevision(_rev('b', i));
    }
    expect(await store.revisions('a'), hasLength(1));
    expect(await store.revisions('b'), hasLength(kRevisionCap));
  });

  test('the cap survives a reload (the stored meta is capped)', () async {
    final storage = MemoryStorage();
    final store = PersistentNoteStore(storage);
    for (var i = 0; i < kRevisionCap + 2; i++) {
      await store.addRevision(_rev('n1', i));
    }
    final again = PersistentNoteStore(storage);
    expect(await again.revisions('n1'), hasLength(kRevisionCap));
  });
}
