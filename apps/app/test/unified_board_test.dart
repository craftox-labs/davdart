import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Note _note(
  String uid, {
  String? status = 'todo',
  String? priority,
  DateTime? created,
  String? title,
}) => Note(
  uid: uid,
  summary: title ?? 'Note $uid',
  description: [
    if (status != null) 'status: $status',
    if (priority != null) 'priority: $priority',
    if (status != null || priority != null) '',
    'body',
  ].join('\n'),
  categories: [
    if (status != null) ...[cardTag, 'status-$status'],
  ],
  created: created,
  lastModified: DateTime.now().toUtc(),
);

List<String> _titles(AppState s, String col) => [
  for (final i in s.homeColumns(all: true).firstWhere((c) => c.$1 == col).$2)
    i.title,
];

void main() {
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() {
    LocalZone.use(null);
  });

  group('sort order', () {
    final d1 = DateTime.utc(2026, 1, 1), d2 = DateTime.utc(2026, 1, 2);

    BoardItem n(String uid, {String? p, DateTime? created, String? title}) =>
        BoardItem.note(
          _note(uid, priority: p, created: created ?? d1, title: title),
        );
    BoardItem k(String uid, {int? p, int? days, DateTime? created}) =>
        BoardItem.task(
          Task(
            uid: uid,
            summary: 'Task $uid',
            priority: p,
            due: days == null ? null : dueIn(days),
            created: created ?? d1,
          ),
        );
    List<String> order(List<BoardItem> items) => [
      for (final i in ([...items]..sort(compareBoardItems))) i.uid,
    ];

    test('priority first for notes and tasks alike, then unset', () {
      expect(
        order([
          n('none'),
          k('low', p: 9),
          n('med', p: 'medium'),
          k('high', p: 2),
          n('high2', p: 'high', created: d2),
        ]),
        ['high', 'high2', 'med', 'low', 'none'],
      );
    });

    test('task numbers group 1-4 high, 5 medium, 6-9 low', () {
      expect(k('a', p: 4).priorityWord, 'high');
      expect(k('a', p: 5).priorityWord, 'medium');
      expect(k('a', p: 6).priorityWord, 'low');
      expect(k('a').priorityWord, isNull);
      // Same bucket: 1 and 4 tie, so they fall through to creation.
      expect(order([k('b', p: 4, created: d2), k('a', p: 1, created: d1)]), [
        'a',
        'b',
      ]);
    });

    test('due date earliest first, undated after dated, overdue not first', () {
      expect(
        order([
          k('none'),
          k('late', days: 5),
          k('overdue', days: -3),
          k('soon', days: 1),
        ]),
        ['overdue', 'soon', 'late', 'none'],
      );
      // A higher priority still beats an earlier due date.
      expect(order([k('early', p: 9, days: -9), k('urgent', p: 1, days: 9)]), [
        'urgent',
        'early',
      ]);
    });

    test('creation oldest first, then title', () {
      expect(order([n('b', created: d2), n('a', created: d1)]), ['a', 'b']);
      expect(order([n('x', title: 'Zed'), n('y', title: 'Abe')]), ['y', 'x']);
    });

    test('no rank unless set', () {
      expect(n('a').rank, isNull);
      expect(k('a').rank, isNull);
    });
  });

  group('cards only', () {
    testWidgets('only cards with a status, grouped by status', (t) async {
      final plain = _note('plain', status: 'todo')..categories.remove(cardTag);
      final s = await pumpHomeApp(
        t,
        notes: [
          _note('n1', status: 'todo'),
          _note('n2', status: 'doing'),
          _note('nostatus', status: null),
          plain,
        ],
        tasks: [mkTask('t1', summary: 'Bug')],
      );
      final cols = {for (final c in s.homeColumns()) c.$1: c.$2};
      expect(cols.keys, ['todo', 'doing']);
      expect(_titles(s, 'todo'), ['Note n1']);
      expect([for (final i in s.homeItems) i.isTask], everyElement(isFalse));
      // The plain note stays in the Notes list, the card does not.
      expect([for (final n in s.notesIn(null)) n.uid], contains('plain'));
      expect([for (final n in s.notesIn(null)) n.uid], isNot(contains('n1')));
    });
  });
}
