import 'dart:async';

/// How often a healthy, connected Space syncs while the app is in front.
const Duration kSyncInterval = Duration(minutes: 5);

/// The least time since a completed pass that still needs a sync on resume.
const Duration kResumeSyncGap = Duration(seconds: 30);

/// The longest gap after a failed pass. Doubles per failure, reset on success.
const Duration kMaxSyncBackoff = Duration(minutes: 30);

/// The scheduler's one-shot timer factory. Tests hand it a fake clock's
/// factory; production uses [Timer.new].
typedef SyncTimerFactory = Timer Function(Duration delay, void Function() body);

/// Decides when the mounted Space syncs. Pure Dart: it owns no widget, source
/// or timer of its own; the owner supplies the clock, timer factory, a pass,
/// and the guards for the Space in front.
///
/// A pass is never started while one is running. A tick that lands during a
/// pass is rescheduled a full interval later; the existing `syncing`/
/// `syncAgain` mechanism in [WorkspaceSession] stays in charge of edits that
/// land mid-pass. The source is captured when scheduling starts, so a late
/// timer for a Space that was left is inert even if a cancel was already in
/// flight.
class SyncScheduler<S> {
  SyncScheduler({
    required this.clock,
    required this.timer,
    required this.sync,
    required this.source,
    required this.connected,
    required this.stale,
    required this.syncing,
  });

  /// Current time, injected so tests never wait on the wall clock.
  final DateTime Function() clock;

  /// Starts one short-lived timer, injected so tests start no real timers.
  final SyncTimerFactory timer;

  /// Runs one complete sync pass; null when the pass was skipped and did
  /// not start, true when every component succeeded.
  final Future<bool?> Function() sync;

  /// The Space currently in front.
  final S Function() source;

  /// False for local-only and empty sources, and for a disconnected Space.
  final bool Function(S src) connected;

  /// The session's stale guard: true when [src] is no longer the open Space.
  final bool Function(S src) stale;

  /// The session's overlap guard, reused instead of a second in-flight flag.
  final bool Function() syncing;

  Timer? _tickTimer;
  S? _scheduledSource;
  S? _lastPassSource;
  DateTime? _lastPass;
  Duration _backoff = kSyncInterval;
  bool _foreground = false;
  bool _active = false;

  /// The app is visible/resumed. A first activation starts the schedule; a
  /// repeat (lifecycle and web visibility can both report it) is harmless.
  Future<void> resume() async {
    if (_foreground) return;
    _foreground = true;
    await _start();
  }

  /// The app is hidden/paused: no timer may fire while it is away.
  void pause() {
    _foreground = false;
    _stop();
  }

  /// The source in front was replaced (a Space switch or sign-out). Cancels
  /// the old schedule and starts a fresh one if the app is still in front.
  /// The new Space gets its own last-pass time and backoff.
  void sourceChanged() {
    if (!identical(source(), _lastPassSource)) {
      _lastPass = null;
      _lastPassSource = null;
      _backoff = kSyncInterval;
    }
    _stop();
    if (_foreground) unawaited(_start());
  }

  /// An alias used when the mounted session's source is replaced by a Space
  /// switch. Keeping it separate from [sourceChanged] names the intent at
  /// the call site without changing the behaviour.
  void spaceChanged() => sourceChanged();

  /// Stops every timer for good (state disposal).
  void dispose() {
    pause();
  }

  /// Runs one pass through the owner's sync. Also the entry point for manual
  /// passes, so [resume] measures from the last completed pass whichever path
  /// ran it. A skipped pass leaves the last-pass time and backoff untouched.
  Future<bool?> run() async {
    final startedWith = source();
    bool? ok;
    try {
      ok = await sync();
    } catch (_) {
      ok = false;
    }
    if (ok == null) return null;
    final finishedWith = source();
    // A pass that began for a Space that was left has no say in the Space
    // that replaced it: no timestamp, backoff change or re-armed tick.
    if (!identical(startedWith, finishedWith)) return null;
    _lastPass = clock();
    _lastPassSource = finishedWith;
    _backoff = ok
        ? kSyncInterval
        : Duration(
            milliseconds: (_backoff.inMilliseconds * 2).clamp(
              kSyncInterval.inMilliseconds,
              kMaxSyncBackoff.inMilliseconds,
            ),
          );
    final scheduled = _scheduledSource;
    if (_active &&
        (scheduled == null || identical(scheduled, finishedWith))) {
      _scheduleTick();
    }
    return ok;
  }

  Future<void> _start() async {
    final src = source();
    if (!connected(src) || stale(src)) {
      _stop();
      return;
    }
    _active = true;
    _scheduledSource = src;
    if (!identical(_lastPassSource, src)) {
      _lastPass = null;
      _backoff = kSyncInterval;
    }
    final last = _lastPass;
    final due = last == null || clock().difference(last) > kResumeSyncGap;
    if (due && !syncing()) {
      await run();
    } else {
      _scheduleTick();
    }
  }

  void _stop() {
    _tickTimer?.cancel();
    _tickTimer = null;
    _active = false;
    _scheduledSource = null;
  }

  bool _canUse(S expected) {
    if (!_active) return false;
    final now = source();
    return identical(now, expected) && !stale(expected) && connected(expected);
  }

  void _scheduleTick() {
    _tickTimer?.cancel();
    if (!_active) return;
    final expected = _scheduledSource;
    _tickTimer = timer(_backoff, () => _onTick(expected));
  }

  void _onTick(S? expected) {
    _tickTimer = null;
    if (expected == null || !_foreground || !_canUse(expected)) return;
    // A pass in flight owns the next retry (syncAgain plus this schedule's
    // completion hook): reschedule this tick for a full interval later.
    if (syncing()) {
      _scheduleTick();
      return;
    }
    unawaited(run());
  }
}
