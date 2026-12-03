import 'dart:async';

/// A manually advanced clock whose only timers come from the scheduler's own
/// factory. Nothing using it can start a real timer.
class FakeSyncClock {
  FakeSyncClock(this._now);

  DateTime _now;
  final List<FakeSyncTimer> timers = [];

  DateTime now() => _now;

  Timer timer(Duration delay, void Function() callback) {
    final t = FakeSyncTimer(_now.add(delay), delay, callback);
    timers.add(t);
    return t;
  }

  void advance(Duration by) {
    _now = _now.add(by);
    while (true) {
      final due = <FakeSyncTimer>[
        for (final t in timers)
          if (!t.fired && !t.cancelled && !t.at.isAfter(_now)) t,
      ]..sort((a, b) => a.at.compareTo(b.at));
      if (due.isEmpty) return;
      for (final t in due) {
        t.fire();
      }
    }
  }

  /// Timers a scheduler still expects to fire. After a pause or a Space
  /// switch every timer must have been cancelled or fired.
  Iterable<FakeSyncTimer> get activeTimers =>
      timers.where((t) => t.isActive);

  /// A cancelled callback that nevertheless reaches the scheduler, as a
  /// timer that was already in flight when the Space changed can.
  void fireCancelled(FakeSyncTimer t) => t.fireAnyway();
}

class FakeSyncTimer implements Timer {
  FakeSyncTimer(this.at, this._duration, this._callback);

  final DateTime at;
  final Duration _duration;
  final void Function() _callback;
  bool cancelled = false;
  bool fired = false;

  Duration get duration => _duration;

  @override
  int get tick => 0;

  @override
  bool get isActive => !cancelled && !fired;

  @override
  void cancel() => cancelled = true;

  void fire() {
    if (!isActive) return;
    fired = true;
    _callback();
  }

  void fireAnyway() {
    if (fired) return;
    fired = true;
    _callback();
  }
}

FakeSyncTimer noopSyncTimer(FakeSyncClock fake) =>
    FakeSyncTimer(fake.now(), Duration.zero, () {})..cancel();
