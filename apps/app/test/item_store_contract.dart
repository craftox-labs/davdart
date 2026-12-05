import 'package:davdart_app/data/item_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// The behaviour every durable [ItemStore] backend has to share, so a new
/// backend (SQLite on native) is held to the same contract as the ones that
/// already ship. Backends add their own tests for what only they can do.
void runItemStoreContract(String backend, ItemStore Function() create) {
  group('$backend: ItemStore contract', () {
    late ItemStore items;

    setUp(() => items = create());

    test('a key that was never written reads as null', () async {
      expect(await items.read('davdart.space.v1/item/nope'), isNull);
    });

    test('a record written is read back unchanged', () async {
      const key = 'davdart.space.v1/item/n1';
      const value =
          '{"local":{"ics":"BEGIN:VJOURNAL\\nUID:n1\\nEND:VJOURNAL\\n"},'
          '"dirty":true}';
      await items.write(key, value);

      expect(await items.read(key), value);
    });

    test('an empty value is a record, not a missing one', () async {
      await items.write('empty', '');

      expect(await items.read('empty'), '');
      expect(await items.keys(), contains('empty'));
      expect(await items.readMany(['empty']), {'empty': ''});
    });

    test('a second write replaces the record', () async {
      await items.write('k', 'first');
      await items.write('k', 'second');

      expect(await items.read('k'), 'second');
      expect(await items.keys(), ['k']);
    });

    test('remove drops the record and its key', () async {
      await items.writeMany({'a': '1', 'b': '2'});
      await items.remove('a');

      expect(await items.read('a'), isNull);
      expect(await items.keys(), ['b']);
    });

    test('keys lists exactly what is stored, in write order', () async {
      await items.writeMany({'one': '1', 'two': '2', 'three': '3'});

      expect(await items.keys(), ['one', 'two', 'three']);
    });

    test('a bulk write stores every entry, in order', () async {
      await items.writeMany({'b': '2', 'a': '1', 'c': ''});

      expect(await items.keys(), ['b', 'a', 'c']);
      expect(await items.readMany(['b', 'a', 'c']), {
        'b': '2',
        'a': '1',
        'c': '',
      });
    });

    test(
      'a bulk write replaces the records it names and keeps the rest',
      () async {
        await items.writeMany({'a': '1', 'b': '2'});
        await items.writeMany({'b': '22', 'c': '3'});

        expect(await items.readMany(['a', 'b', 'c']), {
          'a': '1',
          'b': '22',
          'c': '3',
        });
      },
    );

    test('a bulk read returns the keys asked for, in that order', () async {
      await items.writeMany({'a': '1', 'b': '2', 'c': '3'});

      expect(await items.readMany(['c', 'missing', 'a']), {'c': '3', 'a': '1'});
    });

    test('a bulk read of nothing reads nothing', () async {
      await items.writeMany({'a': '1'});

      expect(await items.readMany([]), isEmpty);
    });

    test('a bulk read of many keys finds them all', () async {
      final many = {for (var i = 0; i < 1200; i++) 'key$i': 'value$i'};
      await items.writeMany(many);

      final read = await items.readMany(many.keys);
      expect(read, hasLength(many.length));
      expect(read['key1199'], 'value1199');
    });

    test('what it stores outlives the session', () async {
      expect(items.isDurable, isTrue);
    });
  });
}
