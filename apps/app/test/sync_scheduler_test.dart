import 'dart:async';

import 'package:davdart_app/state/sync_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

/// A manually advanced clock whose only timers come from the scheduler's own
/// factory. Nothing here can start a real timer.
class FakeSyncClock {
  FakeSyncClock(this._now);

  DateTime _now;
  final List<_FakeSyncTimer> timers = [];

  DateTime now() => _now;

  Timer timer(Duration delay, void Function() callback) {
    final t = _FakeSyncTimer(_now.add(delay), delay, callback, this);
    timers.add(t);
    return t;
  }

  void advance(Duration by) {
    _now = _now.add(by);
    while (true) {
      final due = <_FakeSyncTimer>[
        for (final t in timers)
          if (!t.fired && !t.cancelled && !t.at.isAfter(_now)) t,
      ]..sort((a, b) => a.at.compareTo(b.at));
      if (due.isEmpty) return;
      for (final t in due) t.fire();
    }
  }

  /// A cancelled callback that nevertheless reaches the scheduler, as a
  /// timer that was already in flight when the Space changed can.
  void fireCancelled(_FakeSyncTimer t) => t.fireAnyway();
}

class _FakeSyncTimer implements Timer {
  _FakeSyncTimer(this.at, this._duration, this._callback, this._clock);

  final DateTime at;
  final Duration _duration;
  final void Function() _callback;
  final FakeSyncClock _clock;
  bool cancelled = false;
  bool fired = false;

  @override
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

/// The fake source: the scheduler only asks whether the captured source is
/// still the one in front, still connected, and whether a pass is in flight.
class FakeSyncSource {
  FakeSyncSource(this.label);

  final String label;
  bool connected = true;
}

void main() {
  late FakeSyncClock fake;
  late FakeSyncSource source;
  late int passes;
  late bool fail;
  late bool inFlight;
  late SyncScheduler<FakeSyncSource> scheduler;

  Future<bool> sync() async {
    passes++;
    return !fail;
  }

  /// The scheduler's pass bookkeeping finishes in a microtask after a fake
  /// timer calls it.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  SyncScheduler<FakeSyncSource> makeScheduler() =>
      SyncScheduler<FakeSyncSource>(
        clock: fake.now,
        timer: fake.timer,
        sync: sync,
        source: () => source,
        connected: (s) => s.connected,
        stale: (s) => !identical(s, source),
        syncing: () => inFlight,
      );

  setUp(() {
    fake = FakeSyncClock(DateTime(2026, 12, 3, 9));
    source = FakeSyncSource('A');
    passes = 0;
    fail = false;
    inFlight = false;
    scheduler = makeScheduler();
  });

  test(
    'resume only syncs when the last completed pass is over 30 s old',
    () async {
      await scheduler.run();
      expect(passes, 1);

      scheduler.pause();
      fake.advance(const Duration(seconds: 29));
      await scheduler.resume();
      expect(passes, 1);

      scheduler.pause();
      fake.advance(const Duration(seconds: 2));
      await scheduler.resume();
      expect(passes, 2);
    },
  );

  test(
    'a five-minute tick syncs once and a tick during a pass is dropped',
    () async {
      await scheduler.resume();
      expect(passes, 1);

      inFlight = true;
      fake.advance(const Duration(minutes: 5));
      expect(passes, 1);

      inFlight = false;
      fake.advance(const Duration(minutes: 5));
      expect(passes, 2);
    },
  );

  test('a burst of edits debounces to one sync a few seconds later', () async {
    await scheduler.resume();
    final before = passes;

    fake.advance(const Duration(seconds: 1));
    scheduler.edited();
    fake.advance(const Duration(seconds: 1));
    scheduler.edited();
    fake.advance(const Duration(seconds: 2));
    scheduler.edited();

    fake.advance(const Duration(seconds: 2));
    expect(passes, before);
    fake.advance(const Duration(seconds: 1));
    expect(passes, before + 1);
  });

  test('background stops ticks and resume starts them again', () async {
    await scheduler.resume();
    expect(passes, 1);

    scheduler.pause();
    fake.advance(const Duration(minutes: 10));
    expect(passes, 1);

    await scheduler.resume();
    expect(passes, 2);
    fake.advance(const Duration(minutes: 5));
    expect(passes, 3);
  });

  test(
    'a Space switch drops the old schedule and a late tick is inert',
    () async {
      await scheduler.resume();
      final oldTimer = fake.timers.last;
      final before = passes;

      source = FakeSyncSource('B');
      scheduler.spaceChanged();
      fake.fireCancelled(oldTimer);
      expect(passes, before);
    },
  );

  test(
    'a failed pass backs off, and success restores the five-minute period',
    () async {
      await scheduler.resume();
      expect(passes, 1);

      fail = true;
      fake.advance(const Duration(minutes: 5));
      await settle();
      expect(passes, 2);
      expect(fake.timers.last.duration, const Duration(minutes: 10));

      fail = false;
      fake.advance(const Duration(minutes: 5));
      await settle();
      expect(passes, 2);
      fake.advance(const Duration(minutes: 5));
      await settle();
      expect(passes, 3);
      expect(fake.timers.last.duration, const Duration(minutes: 5));

      fake.advance(const Duration(minutes: 5));
      await settle();
      expect(passes, 4);
    },
  );

  test('an unconnected source never schedules a pass', () async {
    source.connected = false;

    await scheduler.resume();
    scheduler.edited();
    fake.advance(const Duration(minutes: 30));
    fake.fireCancelled(
      fake.timers.isEmpty ? _noopTimer(fake) : fake.timers.last,
    );

    expect(passes, 0);
    expect(fake.timers, isEmpty);
  });
}

_FakeSyncTimer _noopTimer(FakeSyncClock fake) =>
    _FakeSyncTimer(fake.now(), Duration.zero, () {}, fake)..cancel();
