import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/theme/tokens.dart';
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
    await t.ensureVisible(_k('comment-send'));
    await t.pumpAndSettle();
    await t.enterText(_k('comment-field'), 'x @c');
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

  testWidgets('the comment field can be dragged taller', (t) async {
    await _open(t);
    double height() => t.getSize(_k('comment-field')).height;
    final twoLines = height();
    // The field's line pitch, from a three-line field.
    await t.enterText(_k('comment-field'), 'a\nb\nc');
    await t.pumpAndSettle();
    final line = height() - twoLines;
    await t.enterText(_k('comment-field'), '');
    await t.pumpAndSettle();
    expect(height(), twoLines);
    await t.drag(_k('comment-resize'), const Offset(0, 60));
    await t.pumpAndSettle();
    expect(height(), greaterThan(twoLines));
    // Its two-line height is the floor, and the token caps the top.
    await t.drag(_k('comment-resize'), const Offset(0, -900));
    await t.pumpAndSettle();
    expect(height(), twoLines);
    await t.drag(_k('comment-resize'), const Offset(0, 900));
    await t.pumpAndSettle();
    final top = height();
    expect(top, lessThanOrEqualTo(Tokens.light.sizes.commentFieldMax));
    expect(top, greaterThan(Tokens.light.sizes.commentFieldMax - line));
    _noError(t);
  });

  testWidgets('a drag starts from the height a long draft has grown to', (
    t,
  ) async {
    await _open(t);
    double height() => t.getSize(_k('comment-field')).height;
    final twoLines = height();
    await t.enterText(_k('comment-field'), 'one\ntwo\nthree\nfour\nfive');
    await t.pumpAndSettle();
    final typed = height();
    expect(typed, greaterThan(twoLines));
    await t.drag(_k('comment-resize'), const Offset(0, 20));
    await t.pumpAndSettle();
    // Grows from what is on screen, not from the empty field's height.
    expect(height(), greaterThan(typed));
    _noError(t);
  });

  testWidgets('a restored long draft can still be dragged both ways', (
    t,
  ) async {
    final s = await _pump(t);
    s.setCommentDraft('n2', List.generate(20, (i) => 'line $i').join('\n'));
    await s.openNote('n2');
    await t.pumpAndSettle();
    double height() => t.getSize(_k('comment-field')).height;
    final draft = height();
    // The floor is two lines and the token is the ceiling, so neither end of
    // the drag is stuck on the draft.
    await t.drag(_k('comment-resize'), const Offset(0, -900));
    await t.pumpAndSettle();
    final floor = height();
    expect(floor, lessThan(draft));
    await t.drag(_k('comment-resize'), const Offset(0, 900));
    await t.pumpAndSettle();
    final top = height();
    expect(top, lessThanOrEqualTo(Tokens.light.sizes.commentFieldMax));
    expect(top, greaterThan(floor));
    // The token caps it: another drag down changes nothing.
    await t.drag(_k('comment-resize'), const Offset(0, 900));
    await t.pumpAndSettle();
    expect(height(), top);
    // The floor is the height an empty field takes for its two lines.
    await s.openNote('n1');
    await t.pumpAndSettle();
    expect(floor, height());
    _noError(t);
  });

  testWidgets('the first drag after a send does not jump the field up', (
    t,
  ) async {
    final s = await _pump(t);
    s.setCommentDraft('n2', List.generate(6, (i) => 'line $i').join('\n'));
    await s.openNote('n2');
    await t.pumpAndSettle();
    double height() => t.getSize(_k('comment-field')).height;
    final draft = height();
    await t.tap(_k('comment-send'));
    await t.pumpAndSettle();
    final cleared = height();
    expect(cleared, lessThan(draft));
    await t.drag(_k('comment-resize'), const Offset(0, 30));
    await t.pumpAndSettle();
    // Adds a line to the cleared height, not the draft's height.
    expect(height(), greaterThan(cleared));
    expect(height(), lessThan(draft));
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
    expect(six, lessThan(Tokens.light.sizes.commentFieldMax));
    _noError(t);
  });

  testWidgets('own comment actions sit at the card right edge', (t) async {
    await _open(t);
    final card = t.getRect(_k('comment-c1'));
    final del = t.getRect(_k('comment-delete-c1'));
    final time = t.getRect(_k('comment-time-c1'));
    // Card padding is on the one spacing scale (space.md on every side).
    expect(card.right - del.right, lessThanOrEqualTo(9));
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
}
