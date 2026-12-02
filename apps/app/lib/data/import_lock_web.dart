import 'dart:js_interop';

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
    // The body's error is kept here and rethrown as itself: the lock's promise
    // rejects with a JS wrapper around a Dart error, which would lose its type.
    Object? failure;
    StackTrace? trace;
    Future<void> held() async {
      try {
        await body();
      } catch (error, stack) {
        failure = error;
        trace = stack;
        rethrow;
      }
    }

    try {
      // The lock stays held while the promise the callback returns is pending,
      // so the body's own future is what the browser waits on.
      await locks.request(name, ((web.Lock _) => held().toJS).toJS).toDart;
      return true;
    } catch (_) {
      final error = failure;
      if (error != null) Error.throwWithStackTrace(error, trace!);
      rethrow;
    }
  }

  /// `navigator.locks`, or null where the browser has none: an old browser
  /// leaves that property `undefined` rather than failing on the read.
  static web.LockManager? _locks() {
    try {
      final locks = web.window.navigator.locks;
      return locks.isA<JSObject>() ? locks : null;
    } catch (_) {
      return null;
    }
  }
}

ImportLock defaultImportLock() => WebImportLock();
