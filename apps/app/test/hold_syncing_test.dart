import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

/// A connected source that counts its sync passes; nothing touches a network.
class _Src extends SpaceNoteSource {
  _Src(String id)
    : super(Space(SpaceConfig(id: id, name: id), MemoryNoteStore()));

  int calls = 0;

  @override
  bool get connected => true;

  @override
  Future<SpaceSyncOutcome> syncAll({
    required bool notes,
    required bool tasks,
    required bool events,
  }) async {
    calls++;
    return const SpaceSyncOutcome();
  }
}

Future<void> _flush() async {
  for (var i = 0; i < 30; i++) {
    await Future<void>.value();
  }
}

Future<AppState> _app(_Src src) async {
  for (final u in ['n1', 'n2']) {
    await src.save(
      Note(
        uid: u,
        summary: u,
        description: 'status: todo\n\nbody',
        categories: ['status-todo'],
        lastModified: DateTime.utc(2026, 1, 1),
      ),
    );
  }
  final s = AppState(src);
  await s.load();
  await _flush();
  return s;
}

void main() {
  test(
    'holdSyncing sets syncing, then clears it when the body throws',
    () async {
      final s = await _app(_Src('a'));
      var during = false;
      await expectLater(
        s.session.holdSyncing<void>((_) async {
          during = s.syncing;
          throw StateError('boom');
        }),
        throwsStateError,
      );
      expect(during, isTrue);
      expect(s.syncing, isFalse);
    },
  );

  test('holdSyncing does not clear the flag of a Space opened since', () async {
    final s = await _app(_Src('a'));
    await s.session.holdSyncing<void>((_) async {
      s.source = _Src('b'); // the user switched Space mid-hold
      s.syncing = true; // ...and the new Space's pass is running
    });
    expect(s.syncing, isTrue);
  });

  test('holdSyncing leaves a pass its flag', () async {
    final s = await _app(_Src('a'));
    s.syncing = true;
    await s.session.holdSyncing<void>((_) async {});
    expect(s.syncing, isTrue);
  });

  test(
    'a bulk action shows syncing, then runs the sync its edits asked for',
    () async {
      final src = _Src('a');
      final s = await _app(src);
      var saw = false;
      s.addListener(() => saw = saw || s.syncing);
      final before = src.calls;
      s.selectAll(['n1', 'n2']);
      await s.bulkSetStatus('doing');
      await _flush();
      expect(saw, isTrue);
      expect(s.syncing, isFalse);
      // The per-op syncs hit the hold and set syncAgain; one pass runs after it
      // and the flag is consumed, so the next pass is not doubled.
      expect(src.calls - before, 1);
      expect(s.session.syncAgain, isFalse);
    },
  );
}
