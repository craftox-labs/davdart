import 'package:davdart/davdart.dart';
import 'package:flutter/foundation.dart';

import '../data/note_source.dart';
import 'app_state.dart';

/// The state of one open Space (one collection): its note source, its
/// notes, tasks and events with their derived indexes, and (in later
/// groups) scope, comments, inbox, sync and drafts.
///
/// [AppState] owns one session and forwards its public surface to it, so
/// the UI reads the same getters as before. Members here are public
/// because [AppState] (another library) reads them; the private names in
/// [AppState] are thin forwarders to these.
class WorkspaceSession extends ChangeNotifier {
  WorkspaceSession(this.source);

  /// The Space's note source (the hinge for everything below).
  NoteSource source;

  // ---- Note, task and event stores and their indexes ---------------------

  List<Note> notes = [];
  NoteTree tree = NoteTree.build(const []);

  List<Task> tasks = [];
  String? taskError;
  List<Event> events = [];
  String? eventError;

  /// Load-completion flags (a failed load leaves its flag false).
  bool notesLoaded = false, tasksLoaded = false, eventsLoaded = false;

  bool get everythingLoaded => notesLoaded && tasksLoaded && eventsLoaded;

  /// Comment notes (`kind-comment`/thread notes) of the Space, kept out of
  /// [notes].
  List<Note> threadNotes = const [];

  /// Inbox notes by uid.
  final Map<String, Note> inboxNotes = {};

  /// Saved-view notes by uid.
  final Map<String, Note> viewNotes = {};

  /// The saved views of the open Space, read from its `kind-view` notes.
  final List<SavedView> savedViews = [];

  /// Projects, counts and progress of the open Space, derived on demand.
  ///
  /// Cached until the next notification, so a rebuild reads it once.
  ProjectIndex get projectIndex =>
      _projectIndexCache ??= ProjectIndex(notes, tasks, events);
  ProjectIndex? _projectIndexCache;

  void dropIndexCache() {
    _projectIndexCache = null;
  }

  Task? taskById(String uid) {
    for (final t in tasks) {
      if (t.uid == uid) return t;
    }
    return null;
  }

  Event? eventById(String uid) {
    for (final e in events) {
      if (e.uid == uid) return e;
    }
    return null;
  }

  /// The item (a [Note], a [Task] or an [Event]) with this uid, or null.
  /// Parents of tasks may be any of them.
  Object? findItem(String uid) =>
      tree.find(uid)?.note ?? taskById(uid) ?? eventById(uid);

  void setThreadNotes(List<Note> loaded) {
    threadNotes = [
      for (final n in loaded)
        if (isThreadNote(n)) n,
    ];
  }

  /// The store half of a notes load: fills the lists, tree, comment, inbox
  /// and view stores from [loaded]. What a load does to the shell (scope,
  /// peek, tabs, drafts) stays in [AppState].
  void applyNotes(List<Note> loaded) {
    notesLoaded = true;
    // Saved views, comments and inbox items are notes too, but they are not
    // content: keep them out of the tree, lists and search.
    notes = [
      for (final n in loaded)
        if (!isViewNote(n) && !isThreadNote(n)) n,
    ];
    setThreadNotes(loaded);
    inboxNotes
      ..clear()
      ..addEntries([
        for (final n in loaded)
          if (isInboxNote(n)) MapEntry(n.uid, n),
      ]);
    viewNotes
      ..clear()
      ..addEntries([
        for (final n in loaded)
          if (isViewNote(n)) MapEntry(n.uid, n),
      ]);
    savedViews
      ..clear()
      ..addAll(
        [
          for (final n in loaded) ?SavedView.fromNote(n),
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
      );
    tree = NoteTree.build(notes);
  }

  /// The store half of a tasks load.
  void applyTasks(List<Task> loaded) {
    tasks = List.unmodifiable(loaded);
    tasksLoaded = true;
  }

  /// The store half of an events load.
  void applyEvents(List<Event> loaded) {
    events = List.unmodifiable(loaded);
    eventsLoaded = true;
  }

  // ---- Scope, recents, list filters and collapse state --------------------

  /// The open folder scope (null: everything); see `AppState.scope`.
  String? scopeUid;

  /// Remembered scope and recent projects per Space/place (persisted by
  /// [AppState]); [restoreScopePending] asks the next load to restore it.
  final Map<String, String> scopes = {};
  final Map<String, List<String>> recents = {};
  bool restoreScopePending = true;

  /// The Home calendar's pick and scale (scales kept in memory for when
  /// there is no storage).
  final Map<String, String> calScale = {};
  DateTime? homeDay;
  Map<String, bool> calendarSectionCollapsed = const {};

  /// Tasks and events list filters (not saved), search text and tag, and
  /// the collapsed folders.
  TaskFilter taskFilter = TaskFilter.open;
  String? taskTagFilter;
  String? selectedTaskUid;
  String? eventTagFilter;
  String query = '';
  String? tag;
  final Set<String> collapsed = {};

  /// Tag-section collapse state and the task-group collapse memory.
  bool tagsOpen = false;
  bool taskTagsOpen = false;
  bool eventTagsOpen = false;
  final Map<String, bool> taskGroupMemory = {};

  // ---- Comments and inbox --------------------------------------------------

  /// Unsent comment text per target uid.
  final Map<String, String> commentDrafts = {};

  /// Inbox items being filed to a project (in flight).
  final Set<String> filing = {};

  /// The in-flight Personal-container create (the create guard).
  Future<void>? personalBusy;

  /// Resets this group's state for a newly opened Space: the part of
  /// `AppState._openCurrent`'s field-reset list that belongs to the
  /// session, in the same order.
  void resetForOpen(NoteSource src) {
    source = src;
    notes = [];
    tasks = [];
    taskError = null;
    events = [];
    eventError = null;
    notesLoaded = tasksLoaded = eventsLoaded = false;
    tree = NoteTree.build(const []);
    savedViews.clear();
    selectedTaskUid = null;
    taskFilter = TaskFilter.open;
    taskTagFilter = null;
    eventTagFilter = null;
    query = '';
    tag = null;
    collapsed.clear();
    tagsOpen = false;
    taskTagsOpen = false;
    eventTagsOpen = false;
    scopeUid = null;
    homeDay = null;
    calendarSectionCollapsed = const {};
  }
}
