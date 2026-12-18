import 'dart:async';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/state/task_rules.dart' show priorityOfBucket;
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Note _note(String uid, {String status = 'todo', String? parent}) => Note(
  uid: uid,
  summary: 'Note $uid',
  parentUid: parent,
  description: 'status: $status\n\nbody',
  categories: [cardTag, 'status-$status'],
  lastModified: DateTime.utc(2026, 1, 1),
);

Future<AppState> _app(WidgetTester t) => pumpTasksApp(
  t,
  notes: [
    Note(uid: 'f', summary: 'Folder', categories: [folderTag]),
    _note('n1'),
    _note('n2'),
  ],
  tasks: [mkTask('t1'), mkTask('t2'), mkTask('t3', priority: 1)],
);

String? _status(AppState s, String uid) => s.findItem(uid) is Task
    ? (s.findItem(uid) as Task).boardStatus
    : PlanItem.fromNote(s.tree.find(uid)!.note).status;

Future<List<InboxItem>> _open(AppState s) async => [
  for (final n in await s.source.load())
    if (isInboxNote(n) && !InboxItem.fromNote(n).closed) InboxItem.fromNote(n),
];

Future<void> _undo(WidgetTester t, AppState s) async {
  expect(s.pendingUndo, isNotNull);
  await t.runAsync(() => s.undoBoard(s.pendingUndo!));
  await t.pumpAndSettle();
}

class _BrokenStore extends MemoryTaskStore {
  /// The uids whose writes fail, the way a broken store does.
  final Set<String> broken = {};

  @override
  Future<void> put(String uid, StoredTask s) async {
    if (broken.contains(uid)) throw StateError('store is broken');
    return super.put(uid, s);
  }
}

/// A store that keeps a refused write in memory and throws afterwards, the way
/// PersistentTaskStore does when the disk write fails.
class _MemoryOnlyStore extends MemoryTaskStore {
  /// The uids whose writes reach memory but not the disk.
  final Set<String> unsaved = {};

  @override
  Future<void> put(String uid, StoredTask s) async {
    await super.put(uid, s);
    if (unsaved.contains(uid)) throw const StorageWriteException('tasks.v1');
  }

  @override
  Future<void> remove(String uid) async {
    await super.remove(uid);
    if (unsaved.contains(uid)) throw const StorageWriteException('tasks.v1');
  }
}

/// Blocks the first write after [armed], so a test can act while a bulk
/// change is running with its undo batch open.
class _GatedStore extends MemoryTaskStore {
  final entered = Completer<void>();
  final release = Completer<void>();
  bool armed = false;
  var _entered = false;

  @override
  Future<void> put(String uid, StoredTask s) async {
    if (armed && !_entered) {
      _entered = true;
      entered.complete();
      await release.future;
    }
    return super.put(uid, s);
  }
}

SpaceNoteSource _otherSource({TaskStore? taskStore}) => SpaceNoteSource(
  Space(SpaceConfig(id: 'other', name: 'Other'), MemoryNoteStore()),
  taskStore: taskStore,
);

void main() {
  testWidgets('toggle, select all, clear; folders cannot be picked', (t) async {
    final s = await _app(t);
    expect(s.selecting, isFalse);
    s.toggleSelected('t1');
    s.toggleSelected('f');
    expect(s.selectedUids, ['t1']);
    expect(s.selecting, isTrue);
    s.selectAll(['t1', 't2', 'n1', 'f', 'nope']);
    expect(s.selectedUids, ['t1', 't2', 'n1']);
    s.toggleSelected('t1');
    expect(s.isSelected('t1'), isFalse);
    s.clearSelection();
    expect(s.selecting, isFalse);
    s.toggleSelected('t1');
    s.toggleSelected('t1');
    expect(s.selecting, isFalse, reason: 'mode ends with the last pick');
  });

  testWidgets('selection clears on a section change and drops vanished items', (
    t,
  ) async {
    final s = await _app(t);
    s.selectAll(['t1', 't2']);
    await t.runAsync(() => s.deleteTask('t1'));
    await t.pumpAndSettle();
    expect(s.selectedUids, ['t2']);
    s.setSection(Section.settings);
    expect(s.selecting, isFalse);
  });

  testWidgets('selection clears on a page change', (t) async {
    final s = await _app(t);
    s.showWorkspacePage(WorkspacePage.tasks);
    await t.pumpAndSettle();
    s.selectAll(['t1', 't2']);
    expect(s.selecting, isTrue);
    s.showWorkspacePage(WorkspacePage.overview);
    await t.pumpAndSettle();
    expect(s.selecting, isFalse);
  });

  testWidgets('selection clears on a tab change', (t) async {
    final s = await _app(t);
    s.toggleSelected('t1');
    await s.openNote('n1', mode: OpenMode.main);
    await t.pumpAndSettle();
    expect(s.activeTab, isNotNull);
    expect(s.selecting, isFalse);
  });

  testWidgets('selection clears on a folder scope change', (t) async {
    final s = await _app(t);
    s.selectAll(['t1', 'n1']);
    s.openFolder('f');
    expect(s.selecting, isFalse, reason: 'the scope lists other items');
    s.selectAll(['t1']);
    s.openFolder(null);
    expect(s.selecting, isFalse);
  });

  testWidgets('set status on tasks and notes is one Undo', (t) async {
    final s = await _app(t);
    s.selectAll(['t1', 't2', 'n1']);
    final n = await t.runAsync(() => s.bulkSetStatus('doing'));
    await t.pumpAndSettle();
    expect(n, 3);
    expect(s.selecting, isFalse);
    expect(
      [
        for (final u in ['t1', 't2', 'n1']) _status(s, u),
      ],
      ['doing', 'doing', 'doing'],
    );
    expect(_status(s, 'n2'), 'todo');
    expect(s.pendingUndo!.label, 'Moved 3 items to doing');
    await _undo(t, s);
    expect(_status(s, 't1'), 'todo');
    expect(_status(s, 't2'), 'todo');
    expect(_status(s, 'n1'), 'todo');
  });

  testWidgets('a bulk action on a local-only Space never shows syncing', (
    t,
  ) async {
    final s = await _app(t);
    var saw = false;
    s.addListener(() => saw = saw || s.syncing);
    s.selectAll(['t1', 'n1']);
    await t.runAsync(() => s.bulkSetStatus('doing'));
    await t.pumpAndSettle();
    expect(saw, isFalse);
    expect(s.syncing, isFalse);
  });

  testWidgets('a status already set changes and posts nothing', (t) async {
    final s = await _app(t);
    s.selectAll(['n1', 'n2']);
    final n = await t.runAsync(() => s.bulkSetStatus('todo'));
    expect(n, 0);
    expect(s.pendingUndo, isNull);
  });

  testWidgets('set priority and clear it, one Undo each', (t) async {
    final s = await _app(t);
    s.selectAll(['t1', 't3', 'n1']);
    await t.runAsync(() => s.bulkSetPriority('low'));
    await t.pumpAndSettle();
    expect((s.findItem('t1') as Task).priority, 9);
    expect((s.findItem('t3') as Task).priority, 9);
    expect(PlanItem.fromNote(s.tree.find('n1')!.note).priorityWord, 'low');
    await _undo(t, s);
    expect((s.findItem('t1') as Task).priority, isNull);
    expect((s.findItem('t3') as Task).priority, 1);
    expect(PlanItem.fromNote(s.tree.find('n1')!.note).priorityWord, isNull);
    s.selectAll(['t3']);
    await t.runAsync(() => s.bulkSetPriority(null));
    expect((s.findItem('t3') as Task).priority, isNull);
  });

  testWidgets('bulk priority stores the pickers\' bucket numbers', (t) async {
    final s = await _app(t);
    for (final b in ['high', 'medium', 'low']) {
      s.selectAll(['t1']);
      await t.runAsync(() => s.bulkSetPriority(b));
      await t.pumpAndSettle();
      expect((s.findItem('t1') as Task).priority, priorityOfBucket(b));
    }
    expect((s.findItem('t1') as Task).priority, 9);
  });

  testWidgets('assign with the me alias; Undo unassigns all', (t) async {
    final s = await _app(t);
    s.selectAll(['t1', 'n1']);
    await t.runAsync(() => s.bulkAssign('me'));
    await t.pumpAndSettle();
    expect(s.assigneeOfItem(s.findItem('t1')!), s.meName);
    expect(s.assigneeOfItem(s.findItem('n1')!), s.meName);
    expect(s.pendingUndo!.label, startsWith('Assigned 2 items to @'));
    await _undo(t, s);
    expect(s.assigneeOfItem(s.findItem('t1')!), isNull);
    expect(s.assigneeOfItem(s.findItem('n1')!), isNull);
  });

  testWidgets('assigning to someone else opens one inbox item each; Undo '
      'removes them', (t) async {
    final s = await _app(t);
    s.selectAll(['t1', 't2']);
    await t.runAsync(() => s.bulkAssign('sam'));
    await t.pumpAndSettle();
    expect((await t.runAsync(() => _open(s)))!.map((i) => i.targetUid), [
      't1',
      't2',
    ]);
    await _undo(t, s);
    expect(await t.runAsync(() => _open(s)), isEmpty);
    expect(s.assigneeOfItem(s.findItem('t1')!), isNull);
  });

  testWidgets('move to a project and back with one Undo', (t) async {
    final s = await pumpTasksApp(
      t,
      notes: [
        Note(
          uid: 'c',
          summary: 'Projects',
          categories: [folderTag, projectsTag],
        ),
        Note(
          uid: 'p',
          summary: 'Alpha',
          parentUid: 'c',
          categories: [folderTag],
        ),
        _note('n1'),
      ],
      tasks: [mkTask('t1')],
    );
    s.selectAll(['t1', 'n1']);
    await t.runAsync(() => s.bulkMove('p'));
    await t.pumpAndSettle();
    expect((s.findItem('t1') as Task).parentUid, 'p');
    expect(s.tree.find('n1')!.note.parentUid, 'p');
    await _undo(t, s);
    expect((s.findItem('t1') as Task).parentUid, isNull);
    expect(s.tree.find('n1')!.note.parentUid, isNull);
  });

  testWidgets('delete removes all and one Undo restores them with children', (
    t,
  ) async {
    final s = await pumpTasksApp(
      t,
      notes: [
        _note('n1'),
        _note('kid', parent: 't1'),
      ],
      tasks: [mkTask('t1'), mkTask('t2')],
    );
    s.selectAll(['t1', 't2', 'n1']);
    await t.runAsync(() => s.bulkDelete());
    await t.pumpAndSettle();
    expect(s.findItem('t1'), isNull);
    expect(s.findItem('t2'), isNull);
    expect(s.findItem('n1'), isNull);
    expect(s.tree.find('kid')!.note.parentUid, isNull);
    expect(s.pendingUndo!.label, 'Deleted 3 items');
    await _undo(t, s);
    expect(s.findItem('t1'), isNotNull);
    expect(s.findItem('t2'), isNotNull);
    expect(s.findItem('n1'), isNotNull);
    expect(s.tree.find('kid')!.note.parentUid, 't1');
  });

  testWidgets('deleting one task posts Undo; child and comment come back', (
    t,
  ) async {
    final s = await pumpTasksApp(
      t,
      notes: [_note('kid', parent: 't1')],
      tasks: [mkTask('t1', summary: 'Alpha'), mkTask('t2')],
    );
    await t.runAsync(() => s.addComment('t1', 'hello'));
    await t.pumpAndSettle();
    s.selectAll(['t2']);
    await t.runAsync(() => s.deleteOne('t1'));
    await t.pumpAndSettle();
    expect(s.findItem('t1'), isNull);
    expect(s.tree.find('kid')!.note.parentUid, isNull);
    expect(s.pendingUndo!.label, 'Deleted "Alpha"');
    expect(s.bulk.ids, {'t2'});
    await _undo(t, s);
    expect(s.findItem('t1'), isNotNull);
    expect(s.commentsFor('t1'), hasLength(1));
    expect(s.tree.find('kid')!.note.parentUid, 't1');
  });

  testWidgets('a failed single delete posts no Undo toast', (t) async {
    final store = _MemoryOnlyStore();
    final s = await pumpTasksApp(
      t,
      tasks: [mkTask('t1', summary: 'Alpha')],
      taskStore: store,
    );
    final posted = <BoardUndo>[];
    s.onBoardUndo = posted.add;
    store.unsaved.add('t1');
    final ok = await t.runAsync(() => s.deleteOne('t1'));
    await t.pumpAndSettle();
    expect(s.error, isNotNull, reason: 'the write did not reach the disk');
    expect(ok, isFalse);
    expect(posted, isEmpty, reason: 'a change that did not go gets no toast');
    expect(s.pendingUndo, isNull);
  });

  testWidgets('a Space switch during a single delete posts no Undo', (t) async {
    final s = await pumpTasksApp(t, tasks: [mkTask('t1', summary: 'Alpha')]);
    final posted = <BoardUndo>[];
    s.onBoardUndo = posted.add;
    final setStamper = s.session.beforeWrite;
    var switched = false;
    s.session.beforeWrite = (src) {
      setStamper?.call(src);
      if (switched) return;
      switched = true;
      s.source = _otherSource();
    };
    final ok = await t.runAsync(() => s.deleteOne('t1'));
    await t.pumpAndSettle();
    expect(ok, isFalse);
    expect(posted, isEmpty, reason: 'the delete belongs to the Space left');
    expect(s.pendingUndo, isNull);
  });

  testWidgets('an Undo after a Space switch writes into no other Space', (
    t,
  ) async {
    final otherStore = MemoryTaskStore();
    final other = _otherSource(taskStore: otherStore);
    final s = await pumpTasksApp(t, tasks: [mkTask('t1', summary: 'Alpha')]);
    expect(await t.runAsync(() => s.deleteOne('t1')), isTrue);
    final undo = s.pendingUndo!;
    s.source = other;
    await t.runAsync(() => s.undoBoard(undo));
    await t.pumpAndSettle();
    expect(await t.runAsync(() => other.loadTasks()), isEmpty);
    expect(s.findItem('t1'), isNull);
  });

  testWidgets('a single delete during a bulk run is refused', (t) async {
    final store = _GatedStore();
    final s = await pumpTasksApp(
      t,
      tasks: [mkTask('t1'), mkTask('t2')],
      taskStore: store,
    );
    store.armed = true;
    s.selectAll(['t1']);
    final bulk = s.bulkSetStatus('doing');
    await store.entered.future;
    expect(await s.deleteOne('t2'), isFalse);
    expect(s.findItem('t2'), isNotNull);
    store.release.complete();
    await bulk;
    await t.pumpAndSettle();
    expect(s.pendingUndo!.label, 'Moved 1 item to doing');
  });

  testWidgets('a note delete moves its tasks up; bulk Undo files them back', (
    t,
  ) async {
    final s = await pumpTasksApp(
      t,
      notes: [_note('n1'), _note('n2')],
      tasks: [
        mkTask('t1', parent: 'n1'),
        mkTask('t2'),
      ],
    );
    // A single delete: no undo, and the task is not left pointing at a note
    // that is gone.
    await t.runAsync(() => s.deleteNote('n2'));
    await t.pumpAndSettle();
    s.selectAll(['n1']);
    await t.runAsync(() => s.bulkDelete());
    await t.pumpAndSettle();
    expect(s.tree.find('n1'), isNull);
    expect((s.findItem('t1') as Task).parentUid, isNull);
    expect(s.pendingUndo!.label, 'Deleted 1 item');
    await _undo(t, s);
    expect(s.tree.find('n1'), isNotNull);
    expect((s.findItem('t1') as Task).parentUid, 'n1');
  });

  testWidgets('a stale Undo does nothing after a newer change', (t) async {
    final s = await _app(t);
    s.selectAll(['t1', 't2']);
    await t.runAsync(() => s.bulkSetStatus('doing'));
    final first = s.pendingUndo!;
    await t.runAsync(() => s.setTaskStatus('t3', 'doing'));
    await t.runAsync(() => s.undoBoard(first));
    expect(_status(s, 't1'), 'doing');
  });

  testWidgets('one failing item still changes the rest, one Undo restores '
      'those', (t) async {
    final store = _BrokenStore();
    final s = await pumpTasksApp(
      t,
      tasks: [mkTask('t1'), mkTask('t2'), mkTask('t3')],
      taskStore: store,
    );
    final said = <String>[];
    s.onNotSaved = said.add;
    store.broken.add('t2');
    s.selectAll(['t1', 't2', 't3']);
    final n = await t.runAsync(() => s.bulkSetStatus('doing'));
    await t.pumpAndSettle();
    expect(n, 2, reason: 'the count is what changed');
    expect(_status(s, 't1'), 'doing');
    expect(_status(s, 't2'), 'todo', reason: 'the failed one is untouched');
    expect(_status(s, 't3'), 'doing', reason: 'the ones after it still run');
    expect(s.error, contains('broken'), reason: 'the reason is kept');
    expect(said.single, startsWith('1 of 3 items could not be changed'));
    expect(said.single, contains('broken'), reason: 'and said');
    expect(s.pendingUndo!.label, 'Moved 2 items to doing');
    store.broken.clear();
    await _undo(t, s);
    expect(_status(s, 't1'), 'todo');
    expect(_status(s, 't3'), 'todo');
  });

  testWidgets('bulk Done skips a repeating task and says why', (t) async {
    final s = await pumpTasksApp(
      t,
      tasks: [
        mkTask('t1'),
        mkTask('t2', rrule: 'FREQ=WEEKLY'),
        mkTask('t3'),
      ],
    );
    final said = <String>[];
    s.onNotSaved = said.add;
    s.selectAll(['t1', 't2', 't3']);
    final n = await t.runAsync(() => s.bulkSetStatus('done'));
    await t.pumpAndSettle();
    expect(n, 2);
    expect(_status(s, 't1'), 'done');
    expect(_status(s, 't2'), 'todo', reason: 'it repeats and cannot be done');
    expect(_status(s, 't3'), 'done');
    expect(said.single, startsWith('1 of 3 items could not be changed: '));
    expect(said.single, contains('repeats'), reason: 'it says why');
    expect(s.pendingUndo!.label, 'Moved 2 items to done');
  });

  testWidgets('a write that only reached memory counts once, as skipped', (
    t,
  ) async {
    final store = _MemoryOnlyStore();
    final s = await pumpTasksApp(
      t,
      tasks: [mkTask('t1'), mkTask('t2'), mkTask('t3')],
      taskStore: store,
    );
    final said = <String>[];
    s.onNotSaved = said.add;
    store.unsaved.add('t2');
    s.selectAll(['t1', 't2', 't3']);
    final n = await t.runAsync(() => s.bulkSetStatus('doing'));
    await t.pumpAndSettle();
    expect(n, 2, reason: 'the count is what reached the disk');
    expect(_status(s, 't1'), 'doing');
    expect(_status(s, 't2'), 'doing', reason: 'it is kept in memory');
    expect(_status(s, 't3'), 'doing');
    expect(said.single, startsWith('1 of 3 items could not be changed'));
    expect(
      s.pendingUndo!.label,
      'Moved 2 items to doing',
      reason: 'it is not counted as changed as well',
    );
    await _undo(t, s);
    expect(_status(s, 't1'), 'todo');
    expect(_status(s, 't3'), 'todo');
  });

  testWidgets('an Undo that cannot put one item back restores the rest and '
      'says so', (t) async {
    final store = _BrokenStore();
    final s = await pumpTasksApp(
      t,
      tasks: [mkTask('t1'), mkTask('t2'), mkTask('t3')],
      taskStore: store,
    );
    s.selectAll(['t1', 't2', 't3']);
    await t.runAsync(() => s.bulkSetStatus('doing'));
    await t.pumpAndSettle();
    final said = <String>[];
    s.onNotSaved = said.add;
    store.broken.add('t2');
    await _undo(t, s);
    expect(_status(s, 't1'), 'todo');
    expect(_status(s, 't2'), 'doing', reason: 'it stays as it was');
    expect(_status(s, 't3'), 'todo', reason: 'the rest still goes back');
    expect(said.single, '1 of 3 items could not be restored');
  });

  testWidgets('a save elsewhere keeps the picks', (t) async {
    final s = await _app(t);
    s.selectAll(['t1', 't2']);
    // A write reloads the task list, as a sync does.
    await t.runAsync(() => s.setTaskStatus('t3', 'doing'));
    await t.pumpAndSettle();
    expect(s.selectedUids, ['t1', 't2']);
  });

  testWidgets('a read-only Space cannot pick items', (t) async {
    final s = await pumpTasksApp(t, tasks: [mkTask('t1')], readOnly: true);
    s.toggleSelected('t1');
    expect(s.selecting, isFalse);
  });
}
