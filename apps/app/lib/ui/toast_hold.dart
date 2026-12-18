import 'dart:async';

import 'package:flutter/widgets.dart';

/// The timer of a toast that must not vanish under the pointer or the
/// keyboard: [onExpire] runs [duration] after the last hover or focus ended.
/// Wrap each part of the toast in a [ToastHold] with the same timer.
class ToastTimer {
  ToastTimer(this.duration, this.onExpire) {
    _restart();
  }
  final Duration duration;
  final VoidCallback onExpire;
  Timer? _timer;
  bool _hovered = false, _focused = false, _dead = false;

  bool get held => _hovered || _focused;

  void _restart() {
    _timer?.cancel();
    if (!held && !_dead) _timer = Timer(duration, onExpire);
  }

  void hover(bool v) {
    _hovered = v;
    _restart();
  }

  void focus(bool v) {
    _focused = v;
    _restart();
  }

  /// Terminal: a dismissed toast's late hover or focus exit cannot revive it.
  void cancel() {
    _dead = true;
    _timer?.cancel();
  }
}

/// Tells a [ToastTimer] while the pointer is over, or the focus inside, [child].
class ToastHold extends StatelessWidget {
  const ToastHold({super.key, required this.timer, required this.child});
  final ToastTimer timer;
  final Widget child;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => timer.hover(true),
    onExit: (_) => timer.hover(false),
    child: Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: timer.focus,
      child: child,
    ),
  );
}
