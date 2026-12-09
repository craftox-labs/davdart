import 'package:davdart/davdart.dart';
import 'package:test/test.dart';

const _garbled = 'X-DAVDART-ACTIVITY:v9|future|format';

ActivityEntry _mk(String id, int min, {String title = 'N'}) => ActivityEntry(
      id: id,
      time: DateTime.utc(2026, 11, 29, 10, min),
      actor: 'tm',
      actorKind: 'human',
      uid: 'u',
      itemKind: 'note',
      title: title,
      action: 'change',
      changes: const [ActivityChange('status', 'a', 'b')],
    );

void main() {
  roundTripTests();
  test('garbled activity line survives setActivityTrail', () {
    final lines = <String>[_garbled];
    addActivityEntry(lines, _mk('a', 1));
    addActivityEntry(lines, _mk('b', 2));
    expect(lines, contains(_garbled));
    expect(activityOf(lines, 'u').map((e) => e.id), ['a', 'b']);
  });

  for (final fromLocal in [true, false]) {
    test(
        'garbled line survives a 3-way merge from '
        '${fromLocal ? 'local' : 'remote'}', () {
      final base = Note(uid: 'u', summary: 'N');
      final a = base.copyWith(summary: 'N2');
      final b = base.copyWith();
      addActivityEntry(a.extraLines, _mk('a1', 1));
      addActivityEntry(b.extraLines, _mk('b1', 2));
      (fromLocal ? a : b).extraLines.add(_garbled);
      final r = mergeNotes(base, a, b).note;
      expect(r.extraLines.where((l) => l == _garbled), hasLength(1));
      expect(
          activityOf(r.extraLines, 'u').map((e) => e.id).toSet(), {'a1', 'b1'});
    });
  }

  test('clip never splits a surrogate pair', () {
    final s = '${'a' * 199}\u{1F600}tail';
    final c = activityClip(s, 200);
    expect(c, 'a' * 199);
    expect(
        activityClip('${'a' * 198}\u{1F600}x', 200), '${'a' * 198}\u{1F600}');
    final line = activityLine(_mk('t', 1, title: s));
    expect(activityOf([line], 'u').single.title, 'a' * 199);
  });

  test('entry records at most $activityChangesMax fields, stays small', () {
    final long = 'x' * 300;
    ItemData d(String p) => ItemData(
          uid: 'u',
          kind: ItemKind.task,
          title: '$p$long',
          body: '$p$long',
          status: '$p$long',
          tags: ['$p$long'],
          parentUid: '$p$long',
          assignee: '$p$long',
          location: '$p$long',
        );
    final ch = activityChanges(d('a'), d('b'));
    expect(ch.length, activityChangesMax);
    final e = ActivityEntry(
      id: 'zzzzzzzzzzzzzzzz',
      time: DateTime.utc(2026, 11, 29),
      actor: 'someone',
      actorKind: 'agent',
      uid: 'u',
      itemKind: 'task',
      title: long,
      action: 'change',
      changes: ch,
    );
    expect(activityLine(e).length, lessThan(2200));
  });
}

void roundTripTests() {
  test('commas, semicolons, bars, newlines, backslashes round-trip', () {
    const nasty = 'a,b;c|d\ne\r\\f\\p\\c\\s^p^,;';
    final e = ActivityEntry(
      id: 'x',
      time: DateTime.utc(2026, 12, 9, 1),
      actor: 'bot,1;x',
      actorKind: 'agent',
      uid: 'u',
      itemKind: 'note',
      title: nasty,
      action: 'change',
      changes: const [ActivityChange('title', 'old, a;b', nasty)],
      detail: nasty,
    );
    final line = activityLine(e);
    final v = line.substring(line.indexOf(':'));
    for (final c in [',', ';', r'\', '\n', '\r']) {
      expect(v, isNot(contains(c)));
    }
    final back = activityOf([line], 'u').single;
    expect(back.title, nasty);
    expect(back.actor, 'bot,1;x');
    expect(back.detail, nasty);
    expect(back.changes.single.newValue, nasty);
  });

  test('old-format line still parses', () {
    const old = r'X-DAVDART-ACTIVITY:o1|2026-11-29T10:00:00.000Z|tm|human|'
        r'Changed \p title|{"a":"change"\p"k":"note"}'; // not valid JSON: dropped
    expect(activityOf([old], 'u'), isEmpty);
    const ok = r'X-DAVDART-ACTIVITY:o2|2026-11-29T10:00:00.000Z|tm|human|'
        r'Changed a\pb|{"a":"change","k":"note","t":"A, B; C"}';
    final r = activityOf([ok], 'u').single;
    expect(r.id, 'o2');
    expect(r.title, 'A, B; C');
  });
}
