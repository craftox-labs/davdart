import 'package:davdart/davdart.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

void main() {
  testWidgets('deleting a project keeps its items, now at the top level', (
    t,
  ) async {
    final s = await pumpTasksApp(
      t,
      notes: [
        Note(
          uid: 'c',
          summary: 'Projects',
          categories: [folderTag, projectsTag],
        ),
        Note(
          uid: 'a',
          summary: 'Alpha',
          parentUid: 'c',
          categories: [folderTag],
        ),
        Note(uid: 'n1', summary: 'Kept note', parentUid: 'a'),
      ],
      tasks: [mkTask('t1', parent: 'a')],
      events: [
        Event(
          uid: 'e1',
          summary: 'Kept event',
          parentUid: 'a',
          dtstart: ICalDate.date(2030, 1, 1),
        ),
      ],
    );
    await t.runAsync(() => s.deleteProject('a'));
    await t.pumpAndSettle();
    expect(s.notes.any((n) => n.uid == 'a'), isFalse);
    expect(s.notes.any(isLegacyPersonalNote), isFalse);
    expect(s.notes.firstWhere((n) => n.uid == 'n1').parentUid, isNull);
    expect(s.tasks.firstWhere((k) => k.uid == 't1').parentUid, isNull);
    expect(s.events.firstWhere((k) => k.uid == 'e1').parentUid, isNull);
    expect(s.error, isNull);
  });

  testWidgets(
    'a project takes its status updates along; Undo brings them back',
    (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          Note(
            uid: 'c',
            summary: 'Projects',
            categories: [folderTag, projectsTag],
          ),
          Note(
            uid: 'a',
            summary: 'Alpha',
            parentUid: 'c',
            categories: [folderTag],
          ),
          Note(
            uid: 'u1',
            summary: 'Status update',
            parentUid: 'a',
            categories: [updateTag],
            description: 'health: at-risk',
            created: DateTime.utc(2026, 12, 1),
          ),
        ],
      );
      expect(s.updateNotes.map((n) => n.uid), ['u1']);
      await t.runAsync(() => s.deleteProject('a'));
      await t.pumpAndSettle();
      expect(s.updateNotes, isEmpty);
      await t.runAsync(() => s.undoBoard(s.pendingUndo!));
      await t.pumpAndSettle();
      expect(s.updateNotes.map((n) => n.parentUid), ['a']);
      expect(s.notes.any((n) => n.uid == 'a'), isTrue);
    },
  );
}
