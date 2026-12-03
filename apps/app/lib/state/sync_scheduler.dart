import 'dart:async';

/// How often a healthy, connected Space syncs while the app is in front.
const Duration kSyncInterval = Duration(minutes: 5);

/// The least time since a completed pass that still needs a sync on resume.
const Duration kResumeSyncGap = Duration(seconds: 30);

/// How long a burst of edits waits after its last edit before syncing.
const Duration kEditDebounce = Duration(seconds: 3);

/// The longest gap after a failed pass. Doubles per failure, reset on success.
const Duration kMaxSyncBackoff = Duration(minutes: 30);

/// The scheduler's one-shot timer factory. Tests hand it a fake clock's
/// factory; production uses [Timer.new].
typedef SyncTimerFactory = Timer Function(Duration delay, void Function() body);

/// Decides when the mounted Space syncs. Pure Dart: it owns no widget, source
/// or timer of its own; the owner supplies the clock, timer factory, a pass,
/// and the guards for the Space in front.
///
/// A pass is never started while one is running. A scheduled tick during a
/// pass is dropped and the next tick is still scheduled; the existing
/// `syncing`/`syncAgain` mechanism in [WorkspaceSession] stays in charge of
/// edits that land mid-pass. The source is captured when scheduling starts,
/// so a late timer for a Space that was left is inert even if a cancel was
/// already in flight.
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

  /// Runs one complete sync pass; true when every component succeeded.
  final Future<bool> Function() sync;

  /// The Space currently in front.
  final S Function() source;

  /// False for local-only and empty sources, and for a disconnected Space.
  final bool Function(S src) connected;

  /// The session's stale guard: true when [src] is no longer the open Space.
  final bool Function(S src) stale;

  /// The session's overlap guard, reused instead of a second in-flight flag.
  final bool Function() syncing;

  Timer? _tickTimer;
  Timer? _editTimer;
  S? _scheduledSource;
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
  void sourceChanged() {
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
  /// and edit-triggered passes, so [resume] measures from the last completed
  /// pass whichever path ran it.
  Future<bool> run() async {
    _editTimer?.cancel();
    _editTimer = null;
    bool ok;
    try {
      ok = await sync();
    } catch (_) {
      ok = false;
    }
    _lastPass = clock();
    _backoff = ok
        ? kSyncInterval
        : Duration(
            milliseconds: (_backoff.inMilliseconds * 2).clamp(
              kSyncInterval.inMilliseconds,
              kMaxSyncBackoff.inMilliseconds,
            ),
          );
    if (_active) _scheduleTick();
    return ok;
  }

  /// Debounces a local edit. The owner decides whether its edit already
  /// triggered a pass of its own; calling this twice for one edit would sync
  /// twice.
  void edited() {
    if (!_canUseScheduledSource()) return;
    final expected = _scheduledSource;
    _editTimer?.cancel();
    _editTimer = timer(kEditDebounce, () => _onTick(expected));
  }

  Future<void> _start() async {
    final src = source();
    if (!connected(src) || stale(src)) {
      _stop();
      return;
    }
    _active = true;
    _scheduledSource = src;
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
    _editTimer?.cancel();
    _tickTimer = null;
    _editTimer = null;
    _active = false;
    _scheduledSource = null;
  }

  bool _canUseScheduledSource() {
    final expected = _scheduledSource;
    return expected != null && _canUse(expected);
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
    // completion hook): drop this tick without starting another pass.
    if (syncing()) {
      _scheduleTick();
      return;
    }
    unawaited(run());
  }
}
