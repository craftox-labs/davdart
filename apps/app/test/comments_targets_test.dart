import 'package:davdart/davdart.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Note _folder(
  String uid,
  String name, {
  String? parent,
  bool container = false,
}) => Note(
  uid: uid,
  summary: name,
  parentUid: parent,
  categories: [folderTag, if (container) projectsTag],
);

final _seed = [
  _folder('c', 'Projects', container: true),
  _folder('p', 'Alpha', parent: 'c'),
];

Future<AppState> _project(WidgetTester t, {Size? size}) async {
  final s = await pumpTasksApp(
    t,
    notes: _seed,
    events: [mkEvent('ev', summary: 'Kickoff', days: 1, parent: 'p')],
    size: size ?? const Size(1280, 900),
  );
  await s.activateTab(null);
  s.openProjectTab('p');
  await t.pumpAndSettle();
  return s;
}

void _noError(WidgetTester t) {
  final ex = t.takeException();
  expect(ex, isNull, reason: '$ex');
}

/// The phone's +: on an item page (and a project's Overview) its one entry is
/// Comment, so it opens the dialog at once.
Future<void> _openCommentDialog(WidgetTester t) async {
  await t.tap(_k('bar-add'));
  await t.pumpAndSettle();
}

void main() {
  for (final wide in [true, false]) {
    testWidgets('project overview thread (${wide ? 'wide' : 'phone'})', (
      t,
    ) async {
      final s = await _project(
        t,
        size: wide ? const Size(1280, 900) : const Size(320, 640),
      );
      if (wide) {
        expect(_k('comments-add-p'), findsNothing);
        await t.ensureVisible(_k('comment-field'));
        await t.pumpAndSettle();
        await t.enterText(_k('comment-field'), 'plan @tm');
        await t.tap(_k('comment-send'));
      } else {
        expect(_k('comment-field'), findsNothing);
        // The section header's + opens the same dialog as the FAB's Comment.
        await t.ensureVisible(_k('comments-add-p'));
        await t.tap(_k('comments-add-p'));
        await t.pumpAndSettle();
        expect(_k('comment-dialog-target'), findsOneWidget);
        await t.enterText(_k('comment-dialog-field'), 'plan @tm');
        await t.tap(_k('comment-dialog-send'));
      }
      await t.pumpAndSettle();
      final c = s.commentsFor('p');
      expect(c, hasLength(1));
      expect(s.commentDraft('p'), isEmpty, reason: 'a sent text is no draft');
      expect(find.text('plan @tm'), findsWidgets);
      expect(s.inboxOpen.single.targetUid, 'p');
      expect(s.inboxOpen.single.title, contains('Alpha'));
      _noError(t);
    });
  }

  testWidgets('event thread: add, mention, list, delete cascades', (t) async {
    final s = await pumpTasksApp(
      t,
      events: [mkEvent('ev', summary: 'Kickoff', days: 1)],
      size: const Size(1280, 900),
    );
    await s.openEvent('ev');
    await t.pumpAndSettle();
    await t.ensureVisible(_k('comment-field'));
    await t.enterText(_k('comment-field'), 'bring slides');
    await t.tap(_k('comment-send'));
    await t.pumpAndSettle();
    final c = s.commentsFor('ev').single;
    expect(c.targetUid, 'ev');
    expect(find.text('bring slides'), findsWidgets);
    expect(s.inboxOpen, isEmpty);
    expect(await s.editComment(c.uid, 'bring slides @tm'), isTrue);
    expect(s.inboxOpen.single.targetUid, 'ev');
    expect(s.inboxOpen.single.title, contains('Kickoff'));
    await s.deleteEvent('ev');
    await t.pumpAndSettle();
    expect(s.commentsFor('ev'), isEmpty);
    expect(s.inboxOpen, isEmpty);
  });

  testWidgets('event page 320 px no overflow', (t) async {
    final s = await pumpTasksApp(
      t,
      events: [mkEvent('ev', summary: 'Kickoff', days: 1)],
      size: const Size(320, 640),
    );
    await s.openEvent('ev');
    await t.pumpAndSettle();
    expect(_k('comment-field'), findsNothing);
    await _openCommentDialog(t);
    await t.enterText(_k('comment-dialog-field'), 'x @c');
    await t.pumpAndSettle();
    _noError(t);
  });
}
