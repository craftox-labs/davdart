import 'dart:async';

/// Thrown when this platform has no lock held across tabs (a browser without
/// the Web Locks API), so one importer cannot be elected at all.
class ImportLockUnavailable implements Exception {
  const ImportLockUnavailable();
  @override
  String toString() => 'no lock across tabs on this platform';
}

/// An exclusive lock, held across the tabs of one origin, that serialises the
/// legacy blob import: while a tab holds the lock of a store it is the only
/// importer, and a tab that waits for that lock looks for the holder's meta
/// record only once the holder is done.
///
/// The lock is the whole election. A browser releases a Web Lock when the tab
/// holding it goes, so a crash leaves nothing behind to expire: the next tab
/// takes the lock and finds either the holder's meta record (the import
/// finished, so it loads the records) or none (the import never finished, so it
/// imports the blob itself).
abstract class ImportLock {
  /// Runs [body] while holding the exclusive lock [name], and releases the lock
  /// when [body] completes or throws; the caller sees the same error.
  ///
  /// Returns true when [body] ran. With [wait] set, a caller that does not hold
  /// the lock within [wait] gives up on it instead of queueing for as long as a
  /// holder that hangs lives: it returns false, [body] never runs, and a grant
  /// that arrives after the deadline runs nothing. The lock is never stolen and
  /// the holder is never interrupted, because a second import beside the first
  /// would write one blob over the other's records.
  ///
  /// Throws [ImportLockUnavailable] before running [body] where the platform
  /// has no such lock.
  Future<bool> runExclusive(
    String name,
    Future<void> Function() body, {
    Duration? wait,
  });
}

/// An [ImportLock] for one process: the VM, and tests that stand two store
/// instances in for two tabs of one browser. Hand one instance to every store
/// that has to serialise against the others.
class MemoryImportLock implements ImportLock {
  MemoryImportLock({this.available = true});

  /// Whether a lock can be taken at all. False stands in for a browser without
  /// the Web Locks API, so the read-only load path can be tested.
  bool available;

  /// The tail of each name's queue: the next waiter holds the lock only once
  /// this completes, and it completes however the current holder ends.
  final Map<String, Future<void>> _tails = {};

  @override
  Future<bool> runExclusive(
    String name,
    Future<void> Function() body, {
    Duration? wait,
  }) async {
    if (!available) throw const ImportLockUnavailable();
    final previous = _tails[name] ?? Future<void>.value();
    final released = Completer<void>();
    final tail = released.future;
    _tails[name] = tail;

    final outcome = Completer<bool>();
    var abandoned = false;
    Timer? deadline;
    if (wait != null) {
      deadline = Timer(wait, () {
        if (outcome.isCompleted) return;
        // The caller stops waiting, and keeps the queue moving: the turn it
        // gave up on is skipped when it comes, so a late grant writes nothing.
        abandoned = true;
        outcome.complete(false);
      });
    }

    // The queue is kept either way, so nobody behind a caller that gave up
    // waits for a turn that will never be taken.
    unawaited(() async {
      await previous;
      if (abandoned) {
        released.complete();
        if (identical(_tails[name], tail)) _tails.remove(name);
        return;
      }
      deadline?.cancel();
      try {
        await body();
        if (!outcome.isCompleted) outcome.complete(true);
      } catch (error, stack) {
        if (!outcome.isCompleted) outcome.completeError(error, stack);
      } finally {
        // The queue, not the body's outcome, decides who holds the lock: a
        // failed import must not block the next tab for the rest of the
        // session.
        released.complete();
        if (identical(_tails[name], tail)) _tails.remove(name);
      }
    }());

    return outcome.future;
  }
}
