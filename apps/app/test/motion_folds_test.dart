import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/motion.dart';
import 'package:davdart_app/ui/tasks_panel.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

final _m = Tokens.light.motion;

Note _folder(String uid) =>
    Note(uid: uid, summary: 'Folder $uid', categories: [folderTag]);

Finder get _folding => find.descendant(
  of: find.byKey(const Key('notes-body')),
  matching: find.byType(SizeTransition),
);

Finder _inBody(String text) => find.descendant(
  of: find.byKey(const Key('notes-body')),
  matching: find.text(text),
);

Future<dynamic> _tree(WidgetTester t, List<Note> notes) => pumpTasksApp(
  t,
  notes: notes,
  prefs: MemoryStorage()..write('davdart.notesview.v1', 'tree'),
);

void main() {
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

  group('task group holds for its last row', () {
    Widget host(List<String> ids, {bool canHold = true}) => Directionality(
      textDirection: TextDirection.ltr,
      child: MediaQuery(
        data: const MediaQueryData(),
        child: InsertScope(
          ids: ids,
          child: HoldGroup(
            empty: ids.isEmpty,
            canHold: canHold,
            builder: (onIdle) => Column(
              children: [
                const SizedBox(key: Key('hdr'), height: 10),
                MotionRows(
                  onIdle: onIdle,
                  rows: [
                    for (final id in ids)
                      MotionRow(
                        id,
                        ValueKey(id),
                        SizedBox(key: Key('row-$id'), height: 20),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    testWidgets('header and last row stay until the row has left', (t) async {
      await t.pumpWidget(host(['a']));
      await t.pumpWidget(host([]));
      await t.pump(_m.medium ~/ 2);
      expect(find.byKey(const Key('hdr')), findsOneWidget);
      expect(find.byKey(const Key('row-a')), findsOneWidget);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('hdr')), findsNothing);
      expect(find.byKey(const Key('row-a')), findsNothing);
    });

    testWidgets('a collapsed group goes at once', (t) async {
      await t.pumpWidget(host(['a'], canHold: false));
      await t.pumpWidget(host([], canHold: false));
      expect(find.byKey(const Key('hdr')), findsNothing);
    });

    testWidgets('a group refilled while held stays', (t) async {
      await t.pumpWidget(host(['a']));
      await t.pumpWidget(host([]));
      await t.pump(_m.medium ~/ 4);
      await t.pumpWidget(host(['b']));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('hdr')), findsOneWidget);
      expect(find.byKey(const Key('row-b')), findsOneWidget);
    });
  });
}
