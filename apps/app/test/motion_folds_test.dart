import 'package:davdart/davdart.dart';
import 'package:davdart_app/ui/section_registry.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/motion.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

final _m = Tokens.light.motion;

Note _folder(String uid) =>
    Note(uid: uid, summary: 'Folder $uid', categories: [folderTag]);

Finder get _folding => find.descendant(
  of: find.byKey(const Key('wn-tree')),
  matching: find.byType(SizeTransition),
);

Finder _inBody(String text) => find.descendant(
  of: find.byKey(const Key('wn-tree')),
  matching: find.text(text),
);

/// The Notes page in its Tree mode: the one tree left, the shared fold rows.
Future<dynamic> _tree(WidgetTester t, List<Note> notes) async {
  final s = await pumpTasksApp(t, notes: notes);
  await s.activateTab(null);
  s.showWorkspacePage(WorkspacePage.notes);
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('wn-group')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const Key('wn-group-by-tree')));
  await t.pumpAndSettle();
  return s;
}

void main() {
  setUp(() {
    workspaceListPages = true;
    projectCalendarTab = true;
  });
  tearDown(() {
    workspaceListPages = false;
    projectCalendarTab = false;
  });

  setUp(() => Motion.off = false);
  tearDown(() => Motion.off = true);

  group('notes tree folds', () {
    testWidgets('a small folder folds with size and fade', (t) async {
      final s = await _tree(t, [
        _folder('f'),
        Note(uid: 'n1', summary: 'Inside', parentUid: 'f'),
      ]);
      await t.pumpAndSettle();
      expect(_inBody('Inside'), findsOneWidget);
      s.toggle('f');
      await t.pump();
      await t.pump(_m.medium ~/ 2);
      expect(_folding, findsOneWidget);
      expect(_inBody('Inside'), findsOneWidget);
      await t.pumpAndSettle();
      expect(_inBody('Inside'), findsNothing);
      s.toggle('f');
      await t.pump();
      await t.pump(_m.medium ~/ 2);
      expect(_folding, findsOneWidget);
      await t.pumpAndSettle();
      expect(_inBody('Inside'), findsOneWidget);
    });

    testWidgets('a big subtree folds without a wrapper', (t) async {
      final s = await _tree(t, [
        _folder('big'),
        for (var i = 0; i < Motion.maxRows + 5; i++)
          Note(uid: 'n$i', summary: 'Row $i', parentUid: 'big'),
      ]);
      await t.pumpAndSettle();
      expect(_folding, findsNothing);
      s.toggle('big');
      await t.pump();
      expect(_folding, findsNothing);
      expect(find.byKey(const ValueKey('nav-notes-n0')), findsNothing);
      s.toggle('big');
      await t.pump();
      expect(_folding, findsNothing);
      expect(find.byKey(const ValueKey('nav-notes-n0')), findsOneWidget);
    });

    testWidgets('collapse all of many folders does not animate', (t) async {
      final n = Motion.maxFolds + 2;
      final notes = [
        for (var i = 0; i < n; i++) ...[
          _folder('f$i'),
          Note(uid: 'c$i', summary: 'Child $i', parentUid: 'f$i'),
        ],
      ];
      final s = await _tree(t, notes);
      await t.pumpAndSettle();
      s.toggleAllFolders();
      await t.pump();
      await t.pump(_m.medium ~/ 2);
      expect(_folding, findsNothing);
      expect(_inBody('Child 0'), findsNothing);
      s.toggleAllFolders();
      await t.pump();
      expect(_folding, findsNothing);
      expect(_inBody('Child 0'), findsOneWidget);
      // One folder alone still animates.
      s.toggle('f0');
      await t.pump();
      await t.pump(_m.medium ~/ 2);
      expect(_folding, findsOneWidget);
      await t.pumpAndSettle();
    });
  });
}
