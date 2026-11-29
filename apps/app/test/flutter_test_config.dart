import 'dart:async';

import 'package:davdart_app/ui/motion.dart';

/// Runs before every test file: motion is off, so animations finish at once
/// and pumpAndSettle stays fast and deterministic. A test that measures motion
/// sets `Motion.off = false` in its own setUp and restores it in tearDown.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  Motion.off = true;
  await testMain();
}
