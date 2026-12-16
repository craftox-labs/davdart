import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'catalog_helper.dart';
import 'tasks_helper.dart';

/// Stage F: everything lives in a project; loose items go into General.
void main() {
  Future<AppState> app() async {
    final prefs = MemoryStorage();
    final c = catalogWithPlanning(
      prefs,
      planningSeed: SeedNotes([Note(uid: 'a', summary: 'Alpha')]),
    );
    final s = AppState(c.sourceFor(c.current!), prefs: prefs, catalog: c);
    await s.load();
    return s;
  }

  int generals(AppState s) => s.projectIndex
      .projects()
      .where((p) => p.summary == AppState.generalTitle)
      .length;

  test('concurrent creations make one General', () async {
    final s = await app();
    final ids = await Future.wait([
      s.ensureGeneralProject(),
      s.ensureGeneralProject(),
      s.ensureGeneralProject(),
    ]);
    expect(ids.toSet().length, 1);
    expect(generals(s), 1);
    expect(s.generalProject!.uid, ids.first);
  });

  test('top-level note, task and event are filed in General', () async {
    final s = await app();
    await s.addNote('N');
    final tid = await s.addTask('T', personal: true);
    final eid = await s.addEvent(
      'E',
      start: DateTime(2026, 12, 20, 9),
      personal: true,
    );
    final g = s.generalProject!.uid;
    expect(generals(s), 1);
    expect(s.notes.firstWhere((n) => n.summary == 'N').parentUid, g);
    expect(s.taskById(tid!)!.parentUid, g);
    expect(s.events.firstWhere((e) => e.uid == eid).parentUid, g);
  });

  test('inside a project an item stays there', () async {
    final s = await app();
    final p = await s.addProject('Beta');
    await s.addNote('N', parentUid: p);
    await s.addTask('T', parentUid: p);
    expect(s.generalProject, isNull);
    expect(s.notes.firstWhere((n) => n.summary == 'N').parentUid, p);
  });

  test('Move to General files the loose items, one Undo', () async {
    final s = await app();
    final p = await s.addProject('Beta');
    await s.addTask('Kept', parentUid: p);
    // The seeded note 'a' sits at the top level.
    expect(s.looseItemUids, ['a']);
    final n = s.looseItemUids.length;
    expect(await s.moveLooseToGeneral(), n);
    expect(s.looseItemUids, isEmpty);
    expect(s.tree.find('a')!.note.parentUid, s.generalProject!.uid);
    expect(s.pendingUndo, isNotNull);
    await s.undoBoard(s.pendingUndo!);
    expect(s.looseItemUids, ['a']);
  });

  test('a renamed General is still General; found by tag', () async {
    final s = await app();
    final g = (await s.ensureGeneralProject())!;
    await s.updateNote(g, title: 'Misc');
    expect(await s.ensureGeneralProject(), g);
    expect(s.projectIndex.projects().length, 1);
  });

  test('nothing to move creates no General; Undo removes a made one', () async {
    final s = await app();
    // Alpha is loose; file it, undo, and General is gone again.
    expect(await s.moveLooseToGeneral(), 1);
    expect(s.generalProject, isNotNull);
    await s.undoBoard(s.pendingUndo!);
    expect(s.generalProject, isNull);
    // Nothing loose: no General made.
    await s.moveLooseToGeneral();
    await s.addProject('Z');
    expect(await s.moveLooseToGeneral(), 0);
  });

  test('a Projects container is no parent for a task', () async {
    final s = await app();
    await s.addProject('Beta');
    final c = s.projectIndex.containers().first.uid;
    final id = await s.addTask('T', parentUid: c);
    expect(s.taskById(id!)!.parentUid, s.generalProject!.uid);
  });

  test('an inbox capture stays an inbox note, not in General', () async {
    final s = await app();
    await s.captureInbox('look at this');
    expect(s.generalProject, isNull);
  });

  test('a create is dropped when the workspace changes meanwhile', () async {
    final prefs = MemoryStorage();
    final c = catalogWithPlanning(prefs);
    final other = c.add('Other');
    final s = AppState(c.sourceFor(c.current!), prefs: prefs, catalog: c);
    await s.load();
    final f = s.addNote('Stray');
    await s.switchSpace(other.id);
    await f;
    expect(s.notes.any((n) => n.summary == 'Stray'), isFalse);
  });

  test(
    'the Notes page falls back to Overview while off; Tasks shows',
    () async {
      final s = await app();
      s.showWorkspacePage(WorkspacePage.notes);
      expect(s.workspacePage, WorkspacePage.overview);
      s.showWorkspacePage(WorkspacePage.tasks);
      expect(s.workspacePage, WorkspacePage.tasks);
      s.showWorkspacePage(WorkspacePage.calendar);
      expect(s.workspacePage, WorkspacePage.calendar);
    },
  );
}
