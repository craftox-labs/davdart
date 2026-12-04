import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/state/app_state.dart'
    show BoardUndo, SavedView, TaskFilter, ViewMode;
import 'package:davdart_app/state/workspace_session.dart';
import 'package:flutter_test/flutter_test.dart';

/// A session source with no server behind it: its connect either succeeds
/// locally or throws, so the session's own connect path is tested alone.
class _NoServer extends SpaceNoteSource {
  _NoServer(super.space);
  bool fail = false;

  @override
  Future<void> connect(
    String path,
    String user,
    String password, {
    bool replaceLocal = false,
    bool viaAccount = false,
    String? calendarPath,
  }) async {
    if (fail) throw StateError('refused');
  }

  @override
  Future<void> disconnect() async {}
}

Space _space() => Space(SpaceConfig(id: 's', name: 'S'), MemoryNoteStore());

void main() {
  test('resetForOpen clears what the old open reset cleared, nothing more', () {
    final session = WorkspaceSession(EmptyNoteSource());
    final n = Note(uid: 'n1', summary: 'N');
    // Dirty every field the old `_openCurrent` reset list cleared...
    session
      ..pendingUndo = BoardUndo('undo', () async {})
      ..notes = [n]
      ..tree = NoteTree.build([n])
      ..tasks = [Task(uid: 't1', summary: 'T')]
      ..taskError = 'tasks failed'
      ..events = [Event(uid: 'e1', summary: 'E')]
      ..eventError = 'events failed'
      ..notesLoaded = true
      ..tasksLoaded = true
      ..eventsLoaded = true
      ..savedViews.add(SavedView('v', ViewMode.list, 'q', ['t'], uid: 'v1'))
      ..selectedTaskUid = 't1'
      ..taskFilter = TaskFilter.completed
      ..taskTagFilter = 'task-tag'
      ..eventTagFilter = 'event-tag'
      ..query = 'q'
      ..tag = 'tag'
      ..collapsed.add('n1')
      ..tagsOpen = true
      ..taskTagsOpen = true
      ..eventTagsOpen = true
      ..scopeUid = 'n1'
      ..homeDay = DateTime.utc(2026, 12, 1)
      ..calendarSectionCollapsed = {'a': true}
      ..syncMessage = 'Synced'
      ..syncing = true
      ..syncAgain = true
      // ...and the state the old open reset left alone.
      ..threadNotes = [Note(uid: 'c1', summary: 'comment')]
      ..heldTasks = true
      ..restoreScopePending = false;
    session.inboxNotes['i1'] = Note(uid: 'i1', summary: 'inbox');
    session.viewNotes['v1'] = Note(uid: 'v1', summary: 'view');
    session.scopes['s'] = 'n1';
    session.recents['s'] = ['n1'];
    session.taskGroupMemory['g'] = false;
    session.commentDrafts['n1'] = 'unsent';
    session.filing.add('i1');
    session.autosaveDelay = const Duration(milliseconds: 5);

    final next = EmptyNoteSource();
    session.resetForOpen(next);

    expect(session.source, same(next));
    expect(session.pendingUndo, isNull);
    expect(session.notes, isEmpty);
    expect(session.tree.roots, isEmpty);
    expect(session.tree.find('n1'), isNull);
    expect(session.tasks, isEmpty);
    expect(session.taskError, isNull);
    expect(session.events, isEmpty);
    expect(session.eventError, isNull);
    expect(
      [session.notesLoaded, session.tasksLoaded, session.eventsLoaded],
      [false, false, false],
    );
    expect(session.savedViews, isEmpty);
    expect(session.selectedTaskUid, isNull);
    expect(session.taskFilter, TaskFilter.open);
    expect(session.taskTagFilter, isNull);
    expect(session.eventTagFilter, isNull);
    expect(session.query, '');
    expect(session.tag, isNull);
    expect(session.collapsed, isEmpty);
    expect(
      [session.tagsOpen, session.taskTagsOpen, session.eventTagsOpen],
      [false, false, false],
    );
    expect(session.scopeUid, isNull);
    expect(session.homeDay, isNull);
    expect(session.calendarSectionCollapsed, isEmpty);
    expect(session.syncMessage, isNull);
    expect(session.syncing, isFalse);
    expect(session.syncAgain, isFalse);

    // What the old list did not reset stays (inbox and thread notes are
    // loaded afresh by the next load, not cleared by the open).
    expect(session.inboxNotes.keys, ['i1']);
    expect(session.viewNotes.keys, ['v1']);
    expect(session.threadNotes, hasLength(1));
    expect(session.heldTasks, isTrue);
    expect(session.scopes, {'s': 'n1'});
    expect(session.recents, {
      's': ['n1'],
    });
    expect(session.taskGroupMemory, {'g': false});
    expect(session.commentDrafts, {'n1': 'unsent'});
    expect(session.filing, {'i1'});
    expect(session.restoreScopePending, isFalse);
    expect(session.autosaveDelay, const Duration(milliseconds: 5));
  });

  test('resetForOpen does not notify: the owner notifies after it', () {
    final session = WorkspaceSession(EmptyNoteSource());
    var notified = 0;
    session.addListener(() => notified++);
    session.resetForOpen(EmptyNoteSource());
    expect(notified, 0);
  });

  test('connect notifies once on success and twice on a failure', () async {
    var notified = 0;
    final session = WorkspaceSession(_NoServer(_space()))
      ..addListener(() => notified++);
    await session.connect('c/', 'tm', 'pw', thenSync: () async {});
    expect(notified, 1);
    expect(session.syncing, isFalse);
    // The owner's sync (thenSync) replaces the message from here.
    expect(session.syncMessage, 'Connecting…');

    final failing = WorkspaceSession(_NoServer(_space())..fail = true)
      ..addListener(() => notified++);
    await failing.connect('c/', 'tm', 'pw', thenSync: () async {});
    expect(notified, 3);
    expect(failing.syncing, isFalse);
    expect(failing.syncMessage, startsWith('Could not connect:'));
  });

  test('disconnect notifies once and clears the sync message', () async {
    final session = WorkspaceSession(_NoServer(_space()));
    var notified = 0;
    session.addListener(() => notified++);
    await session.connect('c/', 'tm', 'pw', thenSync: () async {});
    session.syncMessage = 'Synced';
    await session.disconnect();
    expect(notified, 2); // the connect above, then this
    expect(session.syncMessage, isNull);
    expect(session.syncing, isFalse);
  });

  test(
    'stale is true once another Space is opened, false for the open one',
    () {
      final a = EmptyNoteSource();
      final b = EmptyNoteSource();
      final session = WorkspaceSession(a);
      expect(session.stale(a), isFalse);
      session.resetForOpen(b);
      expect(session.stale(a), isTrue);
      expect(session.stale(b), isFalse);
    },
  );
}
