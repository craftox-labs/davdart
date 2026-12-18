import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Note _card(
  String uid,
  String status, {
  List<String> tags = const [],
  String? parent,
  String? priority,
  DateTime? modified,
}) => Note(
  uid: uid,
  summary: 'Card $uid',
  parentUid: parent,
  description: [
    'status: $status',
    if (priority != null) 'priority: $priority',
    '',
    'Body text here',
  ].join('\n'),
  categories: [cardTag, 'status-$status', ...tags],
  lastModified: modified ?? DateTime.utc(2026, 1, 2),
);

List<String> _cols(AppState s) => [for (final c in s.homeColumns()) c.$1];

void main() {
  setUp(() => LocalZone.use('Asia/Bangkok'));
  tearDown(() => LocalZone.use(null));

  testWidgets('backlog column only when used; hidden ones are saved', (
    t,
  ) async {
    final prefs = MemoryStorage();
    final s = await pumpHomeApp(
      t,
      prefs: prefs,
      notes: [_card('a', 'todo'), _card('b', 'doing')],
    );
    expect(_cols(s), ['todo', 'doing']);
    expect(_k('board-drop-backlog'), findsNothing);
    await s.setStatus('a', 'backlog');
    await t.pumpAndSettle();
    expect(_k('board-drop-backlog'), findsOneWidget);
    expect(_cols(s).first, 'backlog');
    await t.tap(_k('proj-tab-board'));
    await t.pumpAndSettle();
    // Hide a column from the toggle; it is saved and the last one stays.
    s.toggleHomeCol('doing');
    await t.pumpAndSettle();
    expect(_k('board-drop-doing'), findsNothing);
    expect(s.homeHiddenCols(), {'doing'});
    s.toggleHomeCol('backlog');
    s.toggleHomeCol('doing');
    s.toggleHomeCol('backlog'); // the last visible one stays
    expect(_cols(s).length, 1);
    s.toggleHomeCol('blocked'); // absent: still saved and listed
    expect(s.homeColumnChoices().$1, contains('blocked'));
  });

  testWidgets('hidden columns survive a rebuilt state', (t) async {
    final prefs = MemoryStorage();
    final notes = [_card('a', 'todo'), _card('b', 'doing')];
    final s = await pumpHomeApp(t, prefs: prefs, notes: notes);
    s.toggleHomeCol('doing');
    final s2 = await pumpHomeApp(t, prefs: prefs, notes: notes);
    expect(s2.homeHiddenCols(), {'doing'});
  });

  testWidgets('the done column is capped, Show all expands it', (t) async {
    await pumpHomeApp(
      t,
      size: const Size(1280, 1800),
      notes: [
        for (var i = 0; i < 13; i++)
          _card('d$i', 'done', modified: DateTime.utc(2026, 1, 1 + i)),
      ],
    );
    expect(find.text('Show all (13)'), findsOneWidget);
    expect(_k('nav-card-d12'), findsOneWidget);
    expect(_k('nav-card-d2'), findsNothing);
    await t.tap(_k('board-done-show-all'));
    await t.pumpAndSettle();
    expect(_k('board-done-show-all'), findsNothing);
    expect(_k('nav-card-d0'), findsOneWidget);
  });

  testWidgets('wide card: tag cap, folder chip, snippet, footer order', (
    t,
  ) async {
    await pumpHomeApp(
      t,
      notes: [
        Note(
          uid: 'f',
          summary: 'Projx',
          categories: const ['kind-folder'],
          lastModified: DateTime.utc(2026, 1, 1),
        ),
        _card(
          'n',
          'todo',
          tags: ['a', 'b', 'c'],
          parent: 'f',
          priority: 'high',
        ),
      ],
    );
    expect(find.text('#a #b +1'), findsOneWidget);
    expect(_k('card-folder-n'), findsOneWidget);
    expect(_k('card-snippet-n'), findsOneWidget);
    double x(Finder f) => t.getTopLeft(f).dx;
    expect(x(_k('card-kind-n')), lessThan(x(_k('card-priority-n'))));
    expect(x(_k('card-priority-n')), lessThan(x(_k('card-tags-n'))));
    expect(x(_k('card-tags-n')), lessThan(x(_k('card-folder-n'))));
  });

  testWidgets('a card names no project on its own project\'s Board', (t) async {
    await pumpHomeApp(
      t,
      notes: [
        _card('direct', 'todo'),
        Note(
          uid: 'sub',
          summary: 'Sub',
          parentUid: testProjectUid,
          categories: const ['kind-folder'],
        ),
        _card('inner', 'todo', parent: 'sub'),
      ],
    );
    expect(_k('card-folder-direct'), findsNothing);
    expect(_k('card-folder-inner'), findsOneWidget);
  });
}
