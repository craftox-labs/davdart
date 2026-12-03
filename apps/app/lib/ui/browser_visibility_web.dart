import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Watches the browser tab's visibility in addition to Flutter's lifecycle;
/// on web a hidden page need not produce an `AppLifecycleState` change.
void Function() observePageVisibility(void Function(bool visible) onChange) {
  final listener = (web.Event event) {
    onChange(!web.document.hidden);
  }.toJS;
  web.document.addEventListener('visibilitychange', listener);
  return () => web.document.removeEventListener('visibilitychange', listener);
}
