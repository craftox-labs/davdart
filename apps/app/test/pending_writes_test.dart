import 'dart:async';

import 'package:davdart_app/data/item_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('flush waits for every write issued so far', () async {
    final pending = PendingWrites();
    final first = Completer<void>();
    final second = Completer<void>();
    pending.add(first.future);
    pending.add(second.future);
    expect(pending.count, 2);

    var flushed = false;
    final done = pending.flush().then((_) => flushed = true);
    await pumpEventQueue();
    expect(flushed, isFalse, reason: 'both writes are still in flight');

    first.complete();
    await pumpEventQueue();
    expect(flushed, isFalse, reason: 'the second write is still in flight');

    second.complete();
    await done;
    expect(flushed, isTrue);
    expect(pending.count, 0);
  });

  test('flush completes at once with nothing in flight', () async {
    final pending = PendingWrites();
    await pending.flush();
    expect(pending.count, 0);
  });

  test('a refused write does not escape through the tracker', () async {
    final pending = PendingWrites();
    final write = Completer<void>();
    pending.add(write.future);
    // The caller sees the error on its own future; the tracker does not.
    final caller = expectLater(write.future, throwsA(isA<StateError>()));
    write.completeError(StateError('storage is full'));
    await caller;
    await pending.flush();
    expect(pending.count, 0);
  });
}
