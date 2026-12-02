import 'dart:async';

import 'package:davdart_app/data/import_lock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('two callers on one name never hold the lock together', () async {
    final lock = MemoryImportLock();
    final held = <String>[];
    final first = Completer<void>();

    final a = lock.runExclusive('s', () async {
      held.add('a');
      await first.future;
      held.add('-a');
    });
    final b = lock.runExclusive('s', () async => held.add('b'));

    await pumpEventQueue();
    expect(held, ['a'], reason: 'the second caller waits for the first');
    first.complete();
    await a;
    await b;
    expect(held, ['a', '-a', 'b']);
  });

  test('different names are independent', () async {
    final lock = MemoryImportLock();
    final held = <String>[];
    final first = Completer<void>();
    final a = lock.runExclusive('s1', () async {
      await first.future;
      held.add('a');
    });
    final b = lock.runExclusive('s2', () async => held.add('b'));
    await b;
    expect(held, ['b'], reason: 'another store is not behind this one');
    first.complete();
    await a;
  });

  test('a body that throws still releases the lock', () async {
    final lock = MemoryImportLock();
    await expectLater(
      lock.runExclusive('s', () async => throw StateError('import failed')),
      throwsA(isA<StateError>()),
    );
    // The next caller must not wait for a lock nobody holds any more.
    var ran = false;
    await lock.runExclusive('s', () async => ran = true);
    expect(ran, isTrue);
  });

  test('an unavailable lock refuses before running the body', () async {
    final lock = MemoryImportLock(available: false);
    var ran = false;
    await expectLater(
      lock.runExclusive('s', () async => ran = true),
      throwsA(isA<ImportLockUnavailable>()),
    );
    expect(ran, isFalse);
  });
}
