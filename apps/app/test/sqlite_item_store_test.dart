import 'dart:io';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/persistent_store.dart';
import 'package:davdart_app/data/sqlite_item_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'item_store_contract.dart';

void main() {
  runItemStoreContract('sqlite in memory', SqliteItemStore.inMemory);

  group('sqlite store specifics', () {
    late Directory dir;

    setUp(() async => dir = await Directory.systemTemp.createTemp('davdart_'));
    tearDown(() => dir.delete(recursive: true));

    test(
      'a file-backed store reads back what it wrote after a reopen',
      () async {
        final path = '${dir.path}/records.sqlite3';
        final first = SqliteItemStore(path);
        await first.writeMany({'item/n1': 'A', 'item/n2': 'B'});
        await first.write('item/n2', 'B2');
        await first.remove('item/n1');
        first.close();

        final again = SqliteItemStore(path);
        expect(await again.keys(), ['item/n2']);
        expect(await again.read('item/n2'), 'B2');
        expect(await again.read('item/n1'), isNull);
        again.close();
      },
    );

    test('a note saved through the store survives the app closing', () async {
      final path = '${dir.path}/records.sqlite3';
      // A session: an empty legacy blob storage, the records in the file.
      final items = SqliteItemStore(path);
      final session = PersistentNoteStore(MemoryStorage(), items: items);
      await session.put(
        'n1',
        StoredNote(
          local: Note(uid: 'n1', summary: 'A', description: 'b'),
          dirty: true,
        ),
      );
      items.close();

      // The next session: nothing in storage, everything in the file.
      final nextItems = SqliteItemStore(path);
      final next = PersistentNoteStore(MemoryStorage(), items: nextItems);
      final notes = await next.all();
      expect(notes.single.local.summary, 'A');
      nextItems.close();
    });

    test(
      'a located store resolves its file on first use, and only then',
      () async {
        var calls = 0;
        final items = SqliteItemStore.located(() async {
          calls++;
          return '${dir.path}/located.sqlite3';
        });
        expect(
          calls,
          0,
          reason: 'constructing a store must not touch the disk',
        );

        await items.write('a', '1');
        await items.write('b', '2');
        expect(calls, 1, reason: 'one file for the life of the store');
        items.close();

        final again = SqliteItemStore('${dir.path}/located.sqlite3');
        expect(await again.readMany(['a', 'b']), {'a': '1', 'b': '2'});
        again.close();
      },
    );

    test('a bulk write is one transaction: a refused entry stores none', () async {
      final db = sqlite3.openInMemory();
      final items = SqliteItemStore.database(db);
      await items.writeMany({'a': '1'});
      // One entry of the batch is refused halfway through, as a full disk or a
      // broken table would refuse it.
      db.execute('''
        CREATE TRIGGER refuse_b BEFORE INSERT ON records
        WHEN NEW.key = 'b' BEGIN SELECT RAISE(ABORT, 'refused'); END
      ''');

      await expectLater(
        items.writeMany({'b': '2', 'c': '3'}),
        throwsA(isA<StorageWriteException>()),
      );
      expect(await items.keys(), [
        'a',
      ], reason: 'the transaction rolled back, so no entry of it survives');
      items.close();
    });

    test('a failed single write is reported as a refused write', () async {
      final db = sqlite3.openInMemory();
      final items = SqliteItemStore.database(db);
      await items.write('first', '1');
      db.execute('''
        CREATE TRIGGER refuse BEFORE INSERT ON records
        BEGIN SELECT RAISE(ABORT, 'refused'); END
      ''');

      await expectLater(
        items.write('a', '1'),
        throwsA(isA<StorageWriteException>()),
      );
      items.close();
    });

    test(
      'a path that cannot be opened fails the first call, not the build',
      () async {
        final items = SqliteItemStore(
          '${dir.path}/no/such/dir/records.sqlite3',
        );

        await expectLater(items.read('a'), throwsA(isA<SqliteException>()));
      },
    );
  });
}
