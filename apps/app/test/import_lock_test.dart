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

  test('a caller that gives up waiting never runs the body', () async {
    final lock = MemoryImportLock();
    final held = <String>[];
    final first = Completer<void>();

    final holder = lock.runExclusive('s', () async {
      held.add('a');
      await first.future;
      held.add('-a');
    });
    final late = await lock.runExclusive(
      's',
      () async => held.add('b'),
      wait: const Duration(milliseconds: 20),
    );
    expect(late, isFalse, reason: 'the lock never came free in time');
    expect(held, ['a'], reason: 'the body of a caller that gave up is skipped');

    // The holder is not interrupted, and the grant the caller gave up on runs
    // nothing when it finally arrives.
    first.complete();
    expect(await holder, isTrue);
    await pumpEventQueue();
    expect(held, ['a', '-a']);

    // The lock is free again for the next caller.
    var ran = false;
    expect(await lock.runExclusive('s', () async => ran = true), isTrue);
    expect(ran, isTrue);
  });

  test('a caller inside the deadline holds the lock and runs', () async {
    final lock = MemoryImportLock();
    final first = Completer<void>();
    final holder = lock.runExclusive('s', () => first.future);
    var ran = false;
    final second = lock.runExclusive(
      's',
      () async => ran = true,
      wait: const Duration(seconds: 5),
    );
    await pumpEventQueue();
    expect(ran, isFalse);
    first.complete();
    expect(await holder, isTrue);
    expect(await second, isTrue);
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
