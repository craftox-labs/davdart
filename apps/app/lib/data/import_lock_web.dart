import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'import_lock.dart';

/// The browser's Web Locks API: one exclusive lock per name across every tab of
/// the origin, released by the browser when the holding tab goes, so a crashed
/// importer cannot leave the store locked for anybody else.
///
/// Unverified here (no browser): the interop is read statically, and the VM
/// test build does not compile this file.
class WebImportLock implements ImportLock {
  @override
  Future<bool> runExclusive(
    String name,
    Future<void> Function() body, {
    Duration? wait,
  }) async {
    final locks = _locks();
    if (locks == null) throw const ImportLockUnavailable();

    // A waiter that gives up aborts its own queued request: the lock stays with
    // the holder, because a second import beside the first writes one blob's
    // snapshot over the other's records. A grant that lands after the deadline
    // finds [abandoned] set and returns without running the body, so a late
    // grant writes nothing either.
    final controller = wait == null ? null : web.AbortController();
    Timer? deadline;
    var abandoned = false;
    if (wait != null) {
      deadline = Timer(wait, () {
        abandoned = true;
        controller?.abort();
      });
    }

    // The body's error is kept here and rethrown as itself: the lock's promise
    // rejects with a JS wrapper around a Dart error, which would lose its type.
    Object? failure;
    StackTrace? trace;
    Future<void> held(web.Lock _) async {
      // The lock is held from here, so the deadline no longer applies: from now
      // on it bounds the import, not the wait for it.
      deadline?.cancel();
      if (abandoned) return;
      try {
        await body();
      } catch (error, stack) {
        failure = error;
        trace = stack;
        rethrow;
      }
    }

    final callback = ((web.Lock lock) => held(lock).toJS).toJS;
    try {
      // The lock stays held while the promise the callback returns is pending,
      // so the body's own future is what the browser waits on.
      if (controller == null) {
        await locks.request(name, callback).toDart;
      } else {
        await locks
            .request(
              name,
              web.LockOptions(signal: controller.signal),
              callback,
            )
            .toDart;
      }
      return !abandoned;
    } catch (error) {
      final kept = failure;
      if (kept != null) Error.throwWithStackTrace(kept, trace!);
      // Our own abort, not a lock: the caller loads the blob read-only.
      if (abandoned) return false;
      // The API is there but refuses this document (a sandboxed or insecure
      // context): the same answer as no API at all, a read-only load.
      if (_isSecurityError(error)) throw const ImportLockUnavailable();
      rethrow;
    } finally {
      deadline?.cancel();
    }
  }

  /// `navigator.locks`, or null where the browser has none: the property is
  /// `undefined` over plain http, where Web Locks is not exposed at all, and on
  /// browsers that predate it, so the property itself is what gets checked.
  static web.LockManager? _locks() {
    try {
      if (!(web.window.navigator as JSObject).has('locks')) return null;
      return web.window.navigator.locks;
    } catch (_) {
      return null;
    }
  }

  /// A `DOMException` named `SecurityError`, which is how Web Locks refuses a
  /// document it will not serve. Read by property, because a rejection that is
  /// not a Dart error arrives as the JS object itself.
  static bool _isSecurityError(Object error) {
    try {
      if (error.isA<JSObject>()) {
        final name = (error as JSObject).getProperty<JSString?>('name'.toJS);
        if (name?.toDart == 'SecurityError') return true;
      }
    } catch (_) {
      // Not a DOMException; fall through to the message.
    }
    return error.toString().contains('SecurityError');
  }
}

ImportLock defaultImportLock() => WebImportLock();
