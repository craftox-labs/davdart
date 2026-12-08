import 'dart:async';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/data/space_catalog.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_sync_clock.dart';

/// A connected source whose sync outcome and timing the test controls. Its
/// loads use memory stores, so no pass here touches the network.
class _SyncSource extends SpaceNoteSource {
  _SyncSource(this.id)
    : super(Space(SpaceConfig(id: id, name: id), MemoryNoteStore()));

  final String id;
  bool fail = false;
  bool failLoad = false;
  Completer<void>? gate;
  int calls = 0;

  @override
  bool get connected => true;

  @override
  Future<void> connect(
    String path,
    String user,
    String password, {
    bool replaceLocal = false,
    bool viaAccount = false,
    String? calendarPath,
  }) async {}

  @override
  Future<List<Note>> load() async {
    if (failLoad) {
      failLoad = false;
      throw StateError('load failed');
    }
    return super.load();
  }

  @override
  Future<SpaceSyncOutcome> syncAll({
    required bool notes,
    required bool tasks,
    required bool events,
  }) async {
    calls++;
    final failedCall = fail;
    await gate?.future;
    if (!failedCall) return const SpaceSyncOutcome();
    final failed = ComponentSyncOutcome(error: StateError('server down'));
    return SpaceSyncOutcome(
      notes: notes ? failed : null,
      tasks: tasks ? failed : null,
      events: events ? failed : null,
    );
  }
}

class _Catalog extends SpaceCatalog {
  _Catalog(this.a, this.b) : super(MemoryStorage()) {
    spaces.addAll([SpaceInfo('a', 'A'), SpaceInfo('b', 'B')]);
    select('a');
  }

  final _SyncSource a;
  final _SyncSource b;

  @override
  SpaceNoteSource sourceFor(String id) => id == 'a' ? a : b;
}

Future<void> flush() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.value();
  }
}

Future<void> until(bool Function() ready) async {
  for (var i = 0; i < 50 && !ready(); i++) {
    await Future<void>.value();
  }
  expect(ready(), isTrue);
}

({
  FakeSyncClock fake,
  _Catalog catalog,
  _SyncSource a,
  _SyncSource b,
  AppState s,
})
makeApp() {
  final fake = FakeSyncClock(DateTime(2026, 12, 3, 9));
  final a = _SyncSource('a');
  final b = _SyncSource('b');
  final catalog = _Catalog(a, b);
  final s = AppState(a, catalog: catalog, clock: fake.now, timer: fake.timer);
  return (fake: fake, catalog: catalog, a: a, b: b, s: s);
}

Duration lastActiveDelay(FakeSyncClock fake) => fake.activeTimers.last.duration;

void main() {
  test('a Space switch while backgrounded leaves no scheduled pass', () async {
    final app = makeApp();
    final fake = app.fake, a = app.a, b = app.b, s = app.s;

    await s.syncScheduler.resume();
    await flush();
    s.syncScheduler.pause();
    final before = a.calls + b.calls;

    await s.switchSpace('b');
    await flush();
    expect(fake.activeTimers, isEmpty);
    expect(a.calls + b.calls, greaterThan(before)); // the new Space's load

    final after = a.calls + b.calls;
    fake.advance(const Duration(minutes: 30));
    await flush();
    expect(a.calls + b.calls, after);
  });

  test('opening a Space does not await a pass when the load failed', () async {
    final app = makeApp();
    final fake = app.fake, b = app.b, s = app.s;

    await s.syncScheduler.resume();
    await flush();
    fake.advance(const Duration(seconds: 40));
    // Home's cross-Space inbox read b while a was open: count from here.
    final base = b.calls;
    b
      ..failLoad = true
      ..fail = true
      ..gate = Completer<void>();

    final switched = s.switchSpace('b');
    await switched.timeout(const Duration(seconds: 1));
    await flush();
    expect(b.calls - base, 1); // the pass is still in flight, unawaited

    b.gate!.complete();
    b.gate = null;
    await flush();
    expect(fake.activeTimers, isNotEmpty);
  });

  test('a skipped pass leaves the last-pass time and backoff alone', () async {
    final app = makeApp();
    final fake = app.fake, a = app.a, s = app.s;

    a.fail = true;
    await s.syncScheduler.resume();
    await flush();
    expect(lastActiveDelay(fake), const Duration(minutes: 10));

    final gate = Completer<void>();
    a
      ..fail = true
      ..gate = gate;
    final inFlight = s.sync();
    await until(() => s.syncing);
    final before = a.calls;

    final skipped = await s.sync();
    expect(skipped, isNull);
    expect(a.calls, before);
    expect(lastActiveDelay(fake), const Duration(minutes: 10));

    // Let the gated pass fail without its edit-retry loop masking the result.
    s.session.syncAgain = false;
    a.gate = null;
    gate.complete();
    await inFlight;
    await flush();
    expect(lastActiveDelay(fake), const Duration(minutes: 20));
  });

  test('a Space switch starts the new Space with its own backoff', () async {
    final app = makeApp();
    final fake = app.fake, a = app.a, b = app.b, s = app.s;

    a.fail = true;
    await s.syncScheduler.resume();
    await flush();
    expect(lastActiveDelay(fake), const Duration(minutes: 10));
    fake.advance(const Duration(seconds: 40)); // the next source is due

    b
      ..failLoad = true
      ..fail = true
      ..gate = Completer<void>();
    final switched = s.switchSpace('b');
    await switched.timeout(const Duration(seconds: 1));
    await until(() => s.syncing);
    expect(fake.activeTimers, isEmpty); // B's pass owns the schedule for now

    b.gate!.complete();
    b.gate = null;
    await flush();
    expect(lastActiveDelay(fake), const Duration(minutes: 10));
  });

  test('a late failing pass from A does not re-arm B', () async {
    final app = makeApp();
    final fake = app.fake, a = app.a, b = app.b, s = app.s;

    a.fail = true;
    await s.syncScheduler.resume();
    await flush();
    expect(lastActiveDelay(fake), const Duration(minutes: 10));

    final gate = Completer<void>();
    a.gate = gate;
    final aRun = s.sync();
    await until(() => s.syncing);

    s.syncScheduler.pause();
    b.failLoad = true; // the switch's load does not start a pass
    await s.switchSpace('b');
    await s.syncScheduler.resume();
    await flush();
    final bTimer = fake.activeTimers.single;
    expect(bTimer.duration, const Duration(minutes: 5));

    gate.complete();
    a.gate = null;
    await aRun;
    await flush();
    expect(fake.activeTimers, [bTimer]);
    expect(bTimer.duration, const Duration(minutes: 5));
  });

  test(
    'a failure in the first syncAgain loop survives a clean retry',
    () async {
      final app = makeApp();
      final a = app.a, s = app.s;

      await s.syncScheduler.resume();
      await flush();

      a
        ..fail = true
        ..gate = Completer<void>();
      final run = s.sync();
      await until(() => s.syncing);
      s.session.syncAgain = true; // an edit landed while the pass was running
      a.fail = false;
      a.gate!.complete();
      a.gate = null;

      expect(await run, isFalse);
      expect(s.syncMessage, contains('Sync failed'));
      expect(lastActiveDelay(app.fake), const Duration(minutes: 10));
    },
  );

  test('sign-out and connect without a Shell leave no timers', () async {
    final app = makeApp();
    final fake = app.fake, s = app.s;

    app.catalog.account = Account('tm', 'pw');
    await s.syncScheduler.resume();
    await flush();
    s.syncScheduler.pause();

    await s.signOut();
    await flush();
    expect(fake.activeTimers, isEmpty);

    await s.connect('c/', 'tm', 'pw');
    await flush();
    expect(fake.activeTimers, isEmpty);
    expect(app.a.calls, greaterThan(0));
  });
}
