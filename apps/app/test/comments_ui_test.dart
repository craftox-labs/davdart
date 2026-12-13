import 'package:davdart/davdart.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Note _comment(
  String uid,
  String target,
  String author,
  String body,
  int min, {
  String kind = 'human',
}) {
  return buildCommentNote(
    uid: uid,
    targetUid: target,
    asParent: true,
    author: author,
    authorKind: kind,
    body: body,
    mentions: const [],
    now: DateTime.now().toUtc().subtract(Duration(minutes: min)),
  );
}

List<Note> _seed() => [
  Note(
    uid: 'n1',
    summary: 'Alpha',
    description: 'Body',
    lastModified: DateTime.now().toUtc(),
  ),
  _comment('c2', 'n1', 'claude', 'second', 5, kind: 'agent'),
  _comment('c1', 'n1', 'tm', 'first', 30),
];

Future<AppState> _open(WidgetTester t, {Size? size}) async {
  final s = await _pump(t, size: size);
  await s.openNote('n1');
  await t.pumpAndSettle();
  return s;
}

/// The app at home, with [n2] as a second note that has no comments: its
/// composer restores whatever draft is set before it is first opened.
Future<AppState> _pump(WidgetTester t, {Size? size}) => pumpTasksApp(
  t,
  notes: [
    ..._seed(),
    Note(
      uid: 'n2',
      summary: 'Beta',
      description: 'Other',
      lastModified: DateTime.now().toUtc(),
    ),
  ],
  size: size ?? const Size(1280, 900),
);

void _noError(WidgetTester t) {
  final ex = t.takeException();
  expect(ex, isNull, reason: '$ex');
}

/// The phone's + menu, then its Comment entry. An open item hides the FAB, so
/// its + is the one in the open-items grid.
Future<void> _openCommentDialog(WidgetTester t) async {
  var prefix = '';
  if (_k('bar-add').evaluate().isEmpty) {
    await t.tap(_k('bar-count'));
    await t.pumpAndSettle();
    await t.tap(_k('grid-add'));
    prefix = 'grid-';
  } else {
    await t.tap(_k('bar-add'));
  }
  await t.pumpAndSettle();
  await t.tap(_k('${prefix}add-comment'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('thread renders oldest first with marks and own actions', (
    t,
  ) async {
    await _open(t);
    expect(find.text('Comments'.toUpperCase()), findsWidgets);
    final first = t.getTopLeft(_k('comment-c1')).dy;
    final second = t.getTopLeft(_k('comment-c2')).dy;
    expect(first, lessThan(second));
    expect(find.text('first'), findsOneWidget);
    expect(find.text('claude'), findsOneWidget);
    expect(_k('comment-edit-c1'), findsOneWidget);
    expect(_k('comment-edit-c2'), findsNothing);
    expect(find.textContaining('30 min ago'), findsOneWidget);
    _noError(t);
  });

  testWidgets('add by button and by Ctrl+Enter; mention makes inbox item', (
    t,
  ) async {
    final s = await _open(t);
    await t.enterText(_k('comment-field'), 'hello @claude');
    await t.tap(_k('comment-send'));
    await t.pumpAndSettle();
    expect(s.commentsFor('n1').map((c) => c.body), [
      'first',
      'second',
      'hello @claude',
    ]);
    expect(s.commentsFor('n1').last.mentions, ['claude']);
    expect(s.notes.any(isThreadNote), isFalse);
    expect(find.text('hello @claude'), findsOneWidget);

    await t.enterText(_k('comment-field'), 'via keys');
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(s.commentsFor('n1').last.body, 'via keys');
    _noError(t);
  });

  testWidgets('edit and delete own comment', (t) async {
    final s = await _open(t);
    await t.tap(_k('comment-edit-c1'));
    await t.pumpAndSettle();
    await t.enterText(
      find.descendant(
        of: _k('comment-editor-c1'),
        matching: _k('comment-field'),
      ),
      'changed',
    );
    await t.tap(
      find.descendant(
        of: _k('comment-editor-c1'),
        matching: _k('comment-send'),
      ),
    );
    await t.pumpAndSettle();
    expect(s.commentsFor('n1').first.body, 'changed');
    expect(find.text('changed'), findsOneWidget);

    await t.tap(_k('comment-delete-c1'));
    await t.pumpAndSettle();
    await t.tap(_k('comment-delete-confirm'));
    await t.pumpAndSettle();
    expect(s.commentsFor('n1').map((c) => c.uid), ['c2']);
    _noError(t);
  });

  testWidgets('@ suggests known names and authors, tap completes', (t) async {
    await _open(t);
    await t.enterText(_k('comment-field'), 'ping @c');
    await t.pumpAndSettle();
    expect(_k('mention-claude'), findsOneWidget);
    expect(_k('mention-cod'), findsOneWidget);
    expect(_k('mention-tm'), findsNothing);
    await t.tap(_k('mention-cod'));
    await t.pumpAndSettle();
    expect(find.text('ping @cod '), findsOneWidget);
    expect(_k('mention-suggestions'), findsNothing);
  });

  testWidgets('deleting an item removes its comments and closes inbox', (
    t,
  ) async {
    final inbox = buildInboxNote(
      uid: 'i1',
      title: 'Look at Alpha',
      body: '',
      recipient: 'tm',
      from: 'claude',
      reason: InboxReason.notify,
      targetUid: 'n1',
      now: DateTime.now().toUtc(),
    );
    final s = await pumpTasksApp(
      t,
      notes: [..._seed(), inbox],
      size: const Size(1280, 900),
    );
    expect(s.commentsFor('n1'), hasLength(2));
    expect(s.inboxOpen, hasLength(1));
    await s.deleteNote('n1');
    await t.pumpAndSettle();
    expect(s.commentsFor('n1'), isEmpty);
    expect(s.inboxOpen, isEmpty);
  });

  testWidgets('@tm from tm lands in tm\'s own inbox', (t) async {
    final s = await _open(t);
    await s.addComment('n1', 'remember this @tm');
    await t.pumpAndSettle();
    expect(s.inboxOpen.map((i) => i.recipient), ['tm']);
    expect(s.inboxOpen.single.targetUid, 'n1');
  });

  testWidgets('phone width 320 does not overflow', (t) async {
    await _open(t, size: const Size(320, 640));
    expect(_k('comment-field'), findsNothing);
    await _openCommentDialog(t);
    await t.enterText(_k('comment-dialog-field'), 'x @c');
    await t.pumpAndSettle();
    _noError(t);
  });

  testWidgets('an unsent draft is kept per item across navigation', (t) async {
    final s = await pumpTasksApp(
      t,
      notes: [
        ..._seed(),
        Note(
          uid: 'n2',
          summary: 'Beta',
          description: 'Other',
          lastModified: DateTime.now().toUtc(),
        ),
      ],
    );
    await s.openNote('n1');
    await t.pumpAndSettle();
    await t.enterText(_k('comment-field'), 'half written');
    await t.pumpAndSettle();
    expect(s.commentDraft('n1'), 'half written');

    s.showHome();
    await t.pumpAndSettle();
    await s.openNote('n1');
    await t.pumpAndSettle();
    expect(find.text('half written'), findsOneWidget);

    // Another item has its own, empty, composer.
    await s.openNote('n2');
    await t.pumpAndSettle();
    expect(find.text('half written'), findsNothing);
    await t.enterText(_k('comment-field'), 'for Beta');
    await t.pumpAndSettle();
    await s.openNote('n1');
    await t.pumpAndSettle();
    expect(find.text('half written'), findsOneWidget);
    expect(s.commentDraft('n2'), 'for Beta');

    // Sending the kept draft clears it.
    await t.tap(_k('comment-send'));
    await t.pumpAndSettle();
    expect(s.commentDraft('n1'), '');
    _noError(t);
  });

  testWidgets('the field stops growing on its own after six lines', (t) async {
    await _open(t);
    double height() => t.getSize(_k('comment-field')).height;
    await t.enterText(
      _k('comment-field'),
      List.generate(6, (i) => 'l$i').join('\n'),
    );
    await t.pumpAndSettle();
    final six = height();
    await t.enterText(
      _k('comment-field'),
      List.generate(20, (i) => 'l$i').join('\n'),
    );
    await t.pumpAndSettle();
    // It scrolls its text instead: the composer does not push the page down.
    expect(height(), six);
    _noError(t);
  });

  testWidgets('collapsed comments keep the composer; sending expands', (
    t,
  ) async {
    final s = await _open(t);
    await t.tap(_k('comments-n1-toggle'));
    await t.pumpAndSettle();
    expect(_k('comment-c1'), findsNothing);
    expect(_k('comment-field'), findsOneWidget);
    await t.enterText(_k('comment-field'), 'while collapsed');
    await t.tap(_k('comment-send'));
    await t.pumpAndSettle();
    expect(find.text('while collapsed'), findsOneWidget);
    expect(_k('comment-c1'), findsOneWidget);
    expect(s.prefs?.read('davdart.comments-collapsed.v1.n1'), isNull);
    _noError(t);
  });

  testWidgets('the composer sits above the comments header', (t) async {
    await _open(t);
    expect(
      t.getRect(_k('comment-field')).bottom,
      lessThan(t.getRect(_k('comments-n1-toggle')).top),
    );
  });

  testWidgets('own comment actions sit at the card right edge', (t) async {
    await _open(t);
    final card = t.getRect(_k('comment-c1'));
    final del = t.getRect(_k('comment-delete-c1'));
    final time = t.getRect(_k('comment-time-c1'));
    // The shared card inset on the right (the border is a hairline).
    expect(card.right - del.right, closeTo(Tokens.light.space.cardInset, 2));
    expect(del.right - time.right, greaterThan(40));
    _noError(t);
  });

  testWidgets('own comment actions are larger on the phone', (t) async {
    await _open(t);
    final wide = t.getSize(_k('comment-edit-c1'));
    await _open(t, size: const Size(320, 640));
    final narrow = t.getSize(_k('comment-edit-c1'));
    expect(narrow.height, greaterThan(wide.height));
  });

  testWidgets('the comments header row fits at 360px and text scale 2', (
    t,
  ) async {
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearAllTestValues);
    await _open(t, size: const Size(360, 780));
    expect(_k('comments-n1'), findsOneWidget);
    expect(_k('comments-sort-n1'), findsOneWidget);
    expect(find.text('COMMENTS'), findsWidgets);
    _noError(t);
  });
}
