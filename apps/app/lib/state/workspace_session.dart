import 'dart:async';
import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:flutter/foundation.dart';

import '../data/key_value_storage.dart';
import '../data/note_source.dart';
import '../data/space_catalog.dart';
import 'app_state.dart';
import 'calendar_list_rules.dart';
import 'event_draft.dart';
import 'note_draft.dart';
import 'tab_state.dart';
import 'task_draft.dart';
import 'uid.dart';

/// The state of one open Space (one collection): its note source; its
/// notes, tasks and events with their derived indexes, comment notes and
/// saved views; the scope, recents, list filters and collapse state; the
/// comment drafts and inbox filing; its load, component-hold and sync
/// state; its unsaved edit drafts, autosave timers and board Undo; the focused
/// page with its peek, fold and Board/List choice; and its tab strip, saved
/// under the workspace's own key.
///
/// [AppState] owns one session and forwards its public surface to it, so
/// the UI reads the same getters as before. Members here are public
/// because [AppState] (another library) reads them; the private names in
/// [AppState] are thin forwarders to these.
class WorkspaceSession extends ChangeNotifier {
  WorkspaceSession(this.source, {this.workspaceId});

  /// The Space's note source (the hinge for everything below).
  NoteSource source;

  /// The id of the Space this session is for, when the device has a catalog
  /// (null for the one fixed source). It names the session's own persisted
  /// strip, so a session mounted for a Space that is not the open one reads
  /// and writes that Space's tabs, not the open one's.
  String? workspaceId;

  /// The one guard for async work: capture [src] (the [source]) before an
  /// await and ask after it. True when another Space was opened meanwhile,
  /// so the stale result must be dropped. Every `await` in the session and
  /// in [AppState] asks here.
  bool stale(NoteSource src) => src != source;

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

  /// The Home Calendar's own toolbar search and Filter, shared with the
  /// Calendar panel's pinned day: the panel stands beside the grid on a wide
  /// Home, so a pin that listed an item the grid's filter dropped would be
  /// one click away from it.
  CalendarFilter homeCalendarFilter = const CalendarFilter();

  /// Tasks and events list filters (not saved), search text and tag, and
  /// the collapsed folders.
  TaskFilter taskFilter = TaskFilter.open;
  String? taskTagFilter;
  String? selectedTaskUid;
  String? eventTagFilter;
  String query = '';
  String boardQuery = '';
  String? tag;
  final Set<String> collapsed = {};

  /// Tag-section collapse state and the task-group collapse memory.
  bool tagsOpen = false;
  bool taskTagsOpen = false;
  bool eventTagsOpen = false;
  final Map<String, bool> taskGroupMemory = {};

  // ---- The focused page (tab-level state) ---------------------------------
  //
  // One strip's worth of page state: the focused page, the scope each page
  // last showed, the one peek slot and the Board/List choice. It lives on the
  // session so a tab reads the state of the workspace that owns it. With one
  // workspace there is one session, so this is the same single slot as before.

  /// The focused page of the strip; null is Home. The strip itself (its
  /// order, contents and save) belongs to [AppState].
  DocTab? activePage;

  /// The workspace page shown in the main pane while [activePage] is null
  /// (Home's place): Overview, Tasks, Calendar or Notes. Never a tab. It is
  /// remembered while tabs come and go; null (never chosen) shows Home.
  WorkspacePage? workspacePage;

  /// The scope each page last showed: Home under the null key, a tab under
  /// itself. Leaving a page books its scope, showing it restores it.
  final Map<DocTab?, String?> pageScope = {};

  /// The note shown in the side peek panel: a single slot, never a tab.
  String? peekUid;

  /// The peek is folded away but keeps its note; expanding shows it again.
  bool peekCollapsed = false;

  /// Board or list for the focused scope.
  ViewMode view = ViewMode.board;

  // ---- The strip ----------------------------------------------------------
  //
  // The open tabs belong to the session too: they are the pages of this
  // workspace, and they are saved under this session's own key. A tab that
  // names another workspace ([DocTab.workspaceId]) is kept, marked, because
  // its page is that workspace's; its item is checked against that
  // workspace's session, never this one's stores.

  /// The open tabs of this workspace, in strip order (the fixed home tab is
  /// not one).
  final TabList tabs = TabList();

  /// True once the saved strip has been read. Saving before that would write
  /// an empty strip over the saved one.
  bool tabsLoaded = false;

  /// The tab strip's saved keys: this session's workspace, or the one fixed
  /// source's when there is no catalog (`default`, as before the cut).
  String get _keySuffix => workspaceId ?? 'default';
  String get stripKey => stripKeyFor(_keySuffix);

  /// The saved strip's key for workspace [id].
  static String stripKeyFor(String id) => 'davdart.tabs.v1.$id';
  String get activeTabKey => 'davdart.activetab.v1.$_keySuffix';

  /// Saves the strip and the focused page under this session's keys. A tab of
  /// this workspace is written plain (a strip saved before tabs carried a
  /// workspace keeps exactly its old contents); a tab of another one keeps
  /// its tag.
  void saveTabs(KeyValueStorage? prefs) {
    if (!tabsLoaded) return;
    final own = workspaceId;
    if (tabs.tabs.isEmpty) {
      prefs?.remove(stripKey);
    } else {
      prefs?.write(stripKey, tabs.encode(ownWorkspace: own));
    }
    final a = activePage;
    if (a == null) {
      prefs?.remove(activeTabKey);
    } else {
      prefs?.write(activeTabKey, a.codeSavedIn(own));
    }
  }

  /// Reads this session's saved strip: the tabs go back in strip order, the
  /// ones saved before tabs carried a workspace take this one. The saved
  /// active tab is left in [activeTabKey] for the owner, which prunes the
  /// strip first and then decides whether it takes focus.
  void restoreTabs(KeyValueStorage? prefs) {
    tabs.decode(prefs?.read(stripKey));
    tabs.adoptWorkspace(workspaceId);
    tabsLoaded = true;
  }

  // ---- Comments and inbox --------------------------------------------------

  /// Unsent comment text per target uid.
  final Map<String, String> commentDrafts = {};

  /// Inbox items being filed to a project (in flight).
  final Set<String> filing = {};

  /// The in-flight Personal-container create (the create guard).
  Future<void>? personalBusy;

  // ---- Load state, component holds and sync --------------------------------

  /// Transient load/save state of the Space.
  bool loading = false;
  String? error;
  Future<void>? projectsBusy;

  /// A type the collection does not advertise but already holds items of.
  bool heldTasks = false, heldEvents = false;

  /// Sync state for the sidebar: null when there is no server.
  bool syncing = false;
  String? syncMessage;

  /// An edit landed mid-sync: run once more after it.
  bool syncAgain = false;

  /// Whether the latest completed pass had no component errors. Read by the
  /// schedule to choose its interval; it changes neither messages nor UI.
  bool lastPassOk = true;

  /// The last pass met a 404 on the Space's own collection (it was deleted or
  /// renamed on the server).
  bool collectionMissing = false;

  static bool _is404(Object e) => e is CalDavException && e.statusCode == 404;

  /// The source as a [SpaceNoteSource], the only kind that syncs and
  /// connects; null for the empty and dev sources.
  SpaceNoteSource? get space {
    final s = source;
    return s is SpaceNoteSource ? s : null;
  }

  /// Older text saved by sync merges for [uid] (empty if none or read-only).
  Future<List<Revision>> revisionsFor(String uid) async =>
      await space?.revisions(uid) ?? const [];

  bool get canConnect => space != null;
  bool get connected => space?.connected ?? false;
  String? get serverLabel => space?.serverLabel;

  /// Collections [user] can see on the server, for the Connect dialog.
  Future<List<FoundCollection>> discoverCollections(
    String user,
    String password,
  ) async => await space?.discover(user.trim(), password) ?? const [];

  /// Connects the Space to a server collection, then runs [thenSync] (the
  /// owner's sync, which also reloads). Bails when another Space was opened
  /// meanwhile.
  Future<void> connect(
    String path,
    String user,
    String password, {
    bool replaceLocal = false,
    required Future<void> Function() thenSync,
  }) async {
    final s = space;
    if (s == null) return;
    syncing = true;
    syncMessage = 'Connecting…';
    notifyListeners();
    try {
      await s.connect(
        path.trim(),
        user.trim(),
        password,
        replaceLocal: replaceLocal,
      );
    } catch (e) {
      if (stale(s)) return;
      syncing = false;
      syncMessage = 'Could not connect: $e';
      notifyListeners();
      return;
    }
    if (stale(s)) return;
    syncing = false;
    await thenSync();
  }

  Future<void> disconnect() async {
    await space?.disconnect();
    syncMessage = null;
    notifyListeners();
  }

  /// Notes the items stored locally for a type the collection does not
  /// advertise, so the type stays usable. [components] is the owner's
  /// catalog answer for this Space (its VTODO and VEVENT flags), or null
  /// when there is no catalog or no open Space.
  Future<void> checkHeld(
    NoteSource src, {
    required ({bool tasks, bool events})? Function() components,
  }) async {
    heldTasks = false;
    heldEvents = false;
    if (src is! SpaceNoteSource) return;
    final info = components();
    if (info == null) return;
    try {
      if (!info.tasks) heldTasks = (await src.loadTasks()).isNotEmpty;
      if (!info.events) heldEvents = (await src.loadEvents()).isNotEmpty;
    } catch (_) {}
  }

  /// Loads the Space: first connect, held types, notes, tasks, events and
  /// the saved-views migration, through the owner's hooks for what touches
  /// the shell. [onLoaded] runs last, inside the same error handling, and
  /// is where the owner restores its tabs, scope and prefs. Bails without
  /// touching state when another Space was opened meanwhile. Returns true
  /// when the load succeeded and the Space is connected, i.e. the owner
  /// should sync.
  Future<bool> load({
    required bool Function() supportsNotes,
    required Future<void> Function(NoteSource) checkHeld,
    required void Function() beforeNotes,
    required void Function(List<Note>) setNotes,
    required Future<void> Function(NoteSource) loadTasks,
    required Future<void> Function(NoteSource) loadEvents,
    required Future<void> Function(EditableNoteSource) migrateViews,
    required void Function() onLoaded,
  }) async {
    final src = source;
    loading = true;
    error = null;
    notifyListeners();
    try {
      if (src is SpaceNoteSource && src.needsFirstConnect) {
        try {
          await src.connectAccount();
        } catch (e) {
          if (stale(src)) return false;
          syncMessage = 'Could not reach the server: $e';
        }
      }
      await checkHeld(src);
      if (stale(src)) return false;
      beforeNotes();
      var loaded = supportsNotes() ? await src.load() : <Note>[];
      if (stale(src)) return false; // another Space was opened meanwhile
      setNotes(loaded);
      await loadTasks(src);
      if (stale(src)) return false;
      await loadEvents(src);
      if (stale(src)) return false;
      if (src is EditableNoteSource && supportsNotes()) {
        try {
          await migrateViews(src);
          if (stale(src)) return false;
          loaded = await src.load();
          if (stale(src)) return false;
          setNotes(loaded);
        } catch (_) {
          // The old views stay in prefs; the next load tries again.
        }
      }
      if (tag != null && !notes.any((n) => n.categories.contains(tag))) {
        tag = null;
      }
      onLoaded();
    } catch (e) {
      if (stale(src)) return false;
      error = '$e';
    }
    loading = false;
    notifyListeners();
    return error == null && connected;
  }

  /// The tasks half of a load: reads the list from [src] and hands it to
  /// [setTasks] (the owner's apply-plus-shell hook), or sets the error.
  /// [supportsTasks] and [dropCaches] are the owner's too (its catalog and
  /// unseen cache).
  Future<void> loadTasks(
    NoteSource src, {
    required bool Function() supportsTasks,
    required void Function(List<Task>) setTasks,
    required void Function() dropCaches,
  }) async {
    if (src is! SpaceNoteSource || !supportsTasks()) {
      tasks = [];
      tasksLoaded = true;
      return;
    }
    try {
      final loaded = await src.loadTasks();
      if (stale(src)) return;
      setTasks(loaded);
      taskError = null;
    } catch (e) {
      if (stale(src)) return;
      tasks = [];
      tasksLoaded = false;
      dropCaches();
      taskError = 'Tasks could not be read: $e';
    }
  }

  /// The events half of a load, exactly like [loadTasks].
  Future<void> loadEvents(
    NoteSource src, {
    required bool Function() supportsEvents,
    required void Function(List<Event>) setEvents,
    required void Function() dropCaches,
  }) async {
    if (src is! SpaceNoteSource || !supportsEvents()) {
      events = [];
      eventsLoaded = true;
      return;
    }
    try {
      final loaded = await src.loadEvents();
      if (stale(src)) return;
      setEvents(loaded);
      eventError = null;
    } catch (e) {
      if (stale(src)) return;
      events = [];
      eventsLoaded = false;
      dropCaches();
      eventError = 'Events could not be read: $e';
    }
  }

  /// Moves the views of the old prefs key into notes, once per Space, when
  /// the source is writable. The old key stays until every view is saved,
  /// then a marker says it is done, so nothing is duplicated (a view whose
  /// name already exists as a note is skipped, which also covers a retry
  /// after a partly failed run). [prefs] and [viewsKey] are the owner's:
  /// device storage and the open Space's key.
  Future<void> migrateViews(
    EditableNoteSource src, {
    required KeyValueStorage? Function() prefs,
    required String Function() viewsKey,
  }) async {
    final p = prefs();
    if (p == null) return;
    final key = viewsKey();
    final done = '$key.migrated';
    if (p.read(done) == '1') return;
    final raw = p.read(key);
    final old = <SavedView>[];
    if (raw != null && raw.isNotEmpty) {
      try {
        for (final j in jsonDecode(raw) as List<dynamic>) {
          final v = SavedView.fromLegacyJson(j);
          if (v != null) old.add(v);
        }
      } catch (_) {
        // Unreadable old data: nothing to move; mark done below.
      }
    }
    final have = {for (final v in savedViews) v.name};
    for (final v in old) {
      if (!have.add(v.name)) continue;
      await src.save(
        SavedView(
          v.name,
          v.view,
          v.query,
          v.tags,
          uid: newUid(prefix: 'davdart-view'),
        ).toNote(),
      );
    }
    p.write(done, '1');
  }

  /// One sync pass: syncs notes, tasks and events (each isolated from the
  /// others), reloads them through the owner's `on*` hooks (its shell half
  /// of a load, then draft rebase) and sets the messages. Returns true when
  /// an edit landed mid-sync and the owner should run another pass, false
  /// when the pass completed, and null when no pass started (so the caller
  /// cannot record it as either a success or a failure). Bails without
  /// touching state when another Space was opened meanwhile.
  Future<bool?> syncPass({
    required bool Function() supportsNotes,
    required bool Function() supportsTasks,
    required bool Function() supportsEvents,
    required void Function(List<Note>) onNotes,
    required void Function(List<Task>) onTasks,
    required void Function(List<Event>) onEvents,
    required String Function() clock,
  }) async {
    final s = space;
    if (s == null || !s.connected) return null;
    if (syncing) {
      syncAgain = true; // an edit landed mid-sync: run once more after it
      return null;
    }
    syncing = true;
    lastPassOk = true;
    collectionMissing = false;
    syncMessage = 'Syncing…';
    notifyListeners();
    var message = syncMessage;
    try {
      // Notes, tasks and events sync in the same pass, each isolated from the
      // others: a failing task or event sync leaves the notes (and their
      // message) alone and the other way round. The source may have used one
      // REPORT for all three; the outcomes stay per component either way.
      final synced = await s.syncAll(
        notes: supportsNotes(),
        tasks: supportsTasks(),
        events: supportsEvents(),
      );
      try {
        final noteSync = synced.notes;
        if (noteSync?.error != null) throw noteSync!.error!;
        final r = supportsNotes() ? noteSync?.report : null;
        if (stale(s)) return false;
        if (r != null && r.errors.isNotEmpty) lastPassOk = false;
        message = !supportsNotes()
            ? 'Synced ${clock()}'
            : r == null
            ? null
            : r.errors.isNotEmpty
            ? 'Sync problem: ${r.errors.first}'
            : r.conflicts.isNotEmpty
            ? 'Synced; ${r.conflicts.length} overlapping edit(s) resolved, older text kept in history'
            : 'Synced ${clock()}';
        final loaded = supportsNotes() ? await s.load() : <Note>[];
        if (stale(s)) return false;
        onNotes(loaded);
      } catch (e) {
        if (stale(s)) return false;
        lastPassOk = false;
        if (_is404(e)) collectionMissing = true;
        message = 'Sync failed: $e';
      }
      String? taskProblem;
      try {
        final taskSync = synced.tasks;
        if (taskSync?.error != null) throw taskSync!.error!;
        final tr = supportsTasks() ? taskSync?.report : null;
        if (stale(s)) return false;
        if (tr != null && tr.errors.isNotEmpty) {
          lastPassOk = false;
          taskProblem = 'Tasks: sync problem: ${tr.errors.first}';
        }
      } catch (e) {
        if (stale(s)) return false;
        lastPassOk = false;
        if (_is404(e)) {
          // Paired: the calendar is missing, the journal may be fine.
          if (s.pairedConnected) {
            taskProblem = 'Tasks: the paired calendar is not on the server';
          } else {
            collectionMissing = true;
          }
        }
        taskProblem ??= 'Tasks: sync failed: $e';
      }
      try {
        final loaded = supportsTasks() ? await s.loadTasks() : <Task>[];
        if (stale(s)) return false;
        onTasks(loaded);
      } catch (e) {
        if (stale(s)) return false;
        lastPassOk = false;
        taskProblem ??= 'Tasks could not be read: $e';
      }
      if (stale(s)) return false;
      String? eventProblem;
      try {
        final eventSync = synced.events;
        if (eventSync?.error != null) throw eventSync!.error!;
        final er = supportsEvents() ? eventSync?.report : null;
        if (stale(s)) return false;
        if (er != null && er.errors.isNotEmpty) {
          lastPassOk = false;
          eventProblem = 'Events: sync problem: ${er.errors.first}';
        }
      } catch (e) {
        if (stale(s)) return false;
        lastPassOk = false;
        if (_is404(e)) {
          if (s.pairedConnected) {
            eventProblem = 'Events: the paired calendar is not on the server';
          } else {
            collectionMissing = true;
          }
        }
        eventProblem ??= 'Events: sync failed: $e';
      }
      try {
        final loaded = supportsEvents() ? await s.loadEvents() : <Event>[];
        if (stale(s)) return false;
        onEvents(loaded);
      } catch (e) {
        if (stale(s)) return false;
        lastPassOk = false;
        eventProblem ??= 'Events could not be read: $e';
      }
      if (stale(s)) return false;
      taskError = taskProblem;
      eventError = eventProblem;
      for (final p in [?taskProblem, ?eventProblem]) {
        message = message == null ? p : '$message. $p';
      }
      syncMessage = message;
      syncing = false;
      notifyListeners();
      if (syncAgain) {
        syncAgain = false;
        return true;
      }
      return false;
    } finally {
      // Fetch, apply, load and stale returns all leave the pass here; no
      // failure can strand the Space on "Syncing…" and skip later passes. A
      // pass for a Space that was left must not clear the flag of the one
      // opened since: opening a Space already reset it.
      if (!stale(s)) syncing = false;
    }
  }

  // ---- Saving: write, reload, apply ---------------------------------------

  /// Set by the owner: runs on the source just before every write (the
  /// activity stamper is attached here).
  void Function(SpaceNoteSource src)? beforeWrite;

  /// Runs [change] on the source, reloads the notes and hands them to
  /// [apply] (the owner's shell half of a notes load), setting [error].
  /// Returns false when another Space was opened meanwhile: the caller
  /// must then stop without notifying or syncing. Throws on a read-only
  /// source.
  Future<bool> editNotes(
    Future<void> Function(EditableNoteSource) change, {
    required void Function(List<Note>) apply,
  }) async {
    final src = source;
    if (src is! EditableNoteSource) {
      throw StateError('This source is read-only');
    }
    String? notSaved;
    if (src is SpaceNoteSource) beforeWrite?.call(src);
    try {
      try {
        await change(src);
      } on StorageWriteException catch (e) {
        // Kept in memory but not on disk: show it, and reload as usual.
        notSaved = '$e';
      }
      final loaded = await src.load();
      if (stale(src)) return false;
      apply(loaded);
      error = notSaved;
    } catch (e) {
      if (stale(src)) return false;
      error = 'Save failed: $e';
    }
    return true;
  }

  /// The task/event form of [editNotes]: [load] reads the list back and
  /// [apply] is the owner's shell half. [ok] is whether anything was
  /// saved; [stale] means another Space was opened meanwhile (the caller
  /// returns [ok] without notifying or syncing).
  Future<({bool ok, bool stale})> _editItems<T>(
    Future<void> Function(SpaceNoteSource src) change,
    Future<List<T>> Function(SpaceNoteSource src) load,
    void Function(List<T>) apply,
  ) async {
    final src = source;
    if (src is! SpaceNoteSource) {
      error = 'This workspace is read-only.';
      return (ok: false, stale: false);
    }
    String? notSaved;
    beforeWrite?.call(src);
    try {
      try {
        await change(src);
      } on StorageWriteException catch (e) {
        notSaved = '$e';
      }
      final loaded = await load(src);
      if (stale(src)) return (ok: true, stale: true);
      apply(loaded);
      error = notSaved;
    } catch (e) {
      if (stale(src)) return (ok: false, stale: true);
      error = 'Save failed: $e';
      return (ok: false, stale: false);
    }
    return (ok: true, stale: false);
  }

  Future<({bool ok, bool stale})> editTasks(
    Future<void> Function(SpaceNoteSource src) change, {
    required void Function(List<Task>) apply,
  }) => _editItems<Task>(change, (s) => s.loadTasks(), apply);

  Future<({bool ok, bool stale})> editEvents(
    Future<void> Function(SpaceNoteSource src) change, {
    required void Function(List<Event>) apply,
  }) => _editItems<Event>(change, (s) => s.loadEvents(), apply);

  /// The workspace half of `AppState.moveToSpace`: the source and target
  /// stores, the copy, the delete of the originals and the stale guards.
  /// What belongs to the shell comes in as hooks: [catalog] (the
  /// device-level Space list and the target's source), [settleDrafts]
  /// (unsaved edits), the three apply hooks, [afterMove] (peek and tab
  /// cleanup) and [thenSync] (the owner's sync). Behaviour is
  /// `AppState.moveToSpace`'s.
  Future<int?> moveToSpace(
    String uid,
    String targetId, {
    required SpaceCatalog? Function() catalog,
    required Future<bool> Function(Iterable<String>) settleDrafts,
    required void Function(List<Note>) setNotes,
    required void Function(List<Task>) setTasks,
    required void Function(List<Event>) setEvents,
    required void Function() afterMove,
    required Future<void> Function() thenSync,
  }) => holdSyncing(
    (release) => _moveToSpace(
      uid,
      targetId,
      catalog: catalog,
      settleDrafts: settleDrafts,
      setNotes: setNotes,
      setTasks: setTasks,
      setEvents: setEvents,
      afterMove: afterMove,
      thenSync: thenSync,
      release: release,
    ),
  );

  /// Shows the Space as syncing while [body] runs (a move or bulk action
  /// uploads and deletes), so no pass starts on top of it. Leaves the flag
  /// alone when a pass already owns it, and never clears it for a Space
  /// opened since (the stale-pass rule of [syncPass]). [body] calls `release`
  /// itself before handing over to a sync; the finally covers every other exit.
  Future<T> holdSyncing<T>(
    Future<T> Function(void Function() release) body,
  ) async {
    // A Space with no server has nothing to sync: it never shows "Syncing…".
    if (!connected) return body(() {});
    final s = source;
    final owned = !syncing;
    var released = !owned;
    void release() {
      if (released) return;
      released = true;
      if (!stale(s)) syncing = false;
    }

    if (owned) {
      syncing = true;
      notifyListeners();
    }
    try {
      return await body(release);
    } finally {
      final was = released;
      release();
      if (!was && !stale(s)) notifyListeners();
    }
  }

  Future<int?> _moveToSpace(
    String uid,
    String targetId, {
    required void Function() release,
    required SpaceCatalog? Function() catalog,
    required Future<bool> Function(Iterable<String>) settleDrafts,
    required void Function(List<Note>) setNotes,
    required void Function(List<Task>) setTasks,
    required void Function(List<Event>) setEvents,
    required void Function() afterMove,
    required Future<void> Function() thenSync,
  }) async {
    final c = catalog();
    final src = source;
    final node = tree.find(uid);
    final rootTask = node == null ? taskById(uid) : null;
    final rootEvent = node == null && rootTask == null ? eventById(uid) : null;
    if (c == null || (node == null && rootTask == null && rootEvent == null)) {
      return null;
    }
    if (src is! EditableNoteSource) return null;
    if (targetId == c.current || !c.spaces.any((s) => s.id == targetId)) {
      return null;
    }
    final noteGroup = node == null
        ? <Note>[]
        : [node.note, ...tree.descendants(uid)];
    // Tasks under the group, parents before children.
    final ids = {
      for (final n in noteGroup) n.uid,
      ?rootTask?.uid,
      ?rootEvent?.uid,
    };
    final taskGroup = <Task>[?rootTask];
    for (var grew = true; grew;) {
      grew = false;
      for (final t in tasks) {
        if (ids.contains(t.uid) || !ids.contains(t.parentUid)) continue;
        ids.add(t.uid);
        taskGroup.add(t);
        grew = true;
      }
    }
    if ((taskGroup.isNotEmpty || rootEvent != null) &&
        src is! SpaceNoteSource) {
      return null;
    }
    if (rootEvent != null && rootEvent.siblingLines.isNotEmpty) {
      error = 'A repeating event with changed occurrences cannot be moved yet.';
      notifyListeners();
      return null;
    }
    if (taskGroup.any((t) => t.siblingLines.isNotEmpty)) {
      error = 'A repeating task with changed occurrences cannot be moved yet.';
      notifyListeners();
      return null;
    }
    final target = c.sourceFor(targetId);
    final count =
        noteGroup.length + taskGroup.length + (rootEvent == null ? 0 : 1);
    // Unsaved edits would be lost with the old items: settle them first.
    if (!await settleDrafts([...ids])) return null;
    final fresh = <String, String>{for (final u in ids) u: newUid()};
    try {
      for (final n in noteGroup) {
        await target.save(
          Note(
            uid: fresh[n.uid]!,
            summary: n.summary,
            description: n.description,
            categories: List.of(n.categories),
            status: n.status,
            parentUid: n.uid == uid ? null : fresh[n.parentUid],
            created: n.created,
            lastModified: DateTime.now().toUtc(),
            extraLines: List.of(n.extraLines),
            propertyParams: Map.of(n.propertyParams),
          ),
        );
      }
      if (rootEvent != null) {
        await target.saveEvent(
          Event(
            uid: fresh[rootEvent.uid]!,
            summary: rootEvent.summary,
            description: rootEvent.description,
            location: rootEvent.location,
            categories: List.of(rootEvent.categories),
            status: rootEvent.status,
            dtstart: rootEvent.dtstart,
            dtend: rootEvent.dtend,
            duration: rootEvent.duration,
            rrule: rootEvent.rrule,
            exdates: List.of(rootEvent.exdates),
            rdates: List.of(rootEvent.rdates),
            created: rootEvent.created,
            lastModified: DateTime.now().toUtc(),
            extraLines: List.of(rootEvent.extraLines),
            calendarLines: List.of(rootEvent.calendarLines),
            propertyParams: Map.of(rootEvent.propertyParams),
          ),
        );
      }
      for (final t in taskGroup) {
        await target.saveTask(
          Task(
            uid: fresh[t.uid]!,
            summary: t.summary,
            description: t.description,
            categories: List.of(t.categories),
            status: t.status,
            percentComplete: t.percentComplete,
            priority: t.priority,
            due: t.due,
            dtstart: t.dtstart,
            completed: t.completed,
            rrule: t.rrule,
            parentUid: t.uid == uid ? null : fresh[t.parentUid],
            created: t.created,
            lastModified: DateTime.now().toUtc(),
            extraLines: List.of(t.extraLines),
            calendarLines: List.of(t.calendarLines),
            propertyParams: Map.of(t.propertyParams),
          ),
        );
      }
      // Something may have changed the items while they were being copied
      // (an edit, a sync). Keep the originals then; nothing is lost.
      final current = {for (final n in await src.load()) n.uid: n};
      final currentTasks = taskGroup.isEmpty
          ? const <String, Task>{}
          : {
              for (final t in await (src as SpaceNoteSource).loadTasks())
                t.uid: t,
            };
      var changed = false;
      if (rootEvent != null) {
        final now = (await (src as SpaceNoteSource).loadEvents())
            .where((e) => e.uid == rootEvent.uid)
            .firstOrNull;
        if (now == null ||
            now.summary != rootEvent.summary ||
            now.description != rootEvent.description ||
            now.location != rootEvent.location ||
            now.lastModified != rootEvent.lastModified ||
            now.status != rootEvent.status ||
            now.dtstart != rootEvent.dtstart ||
            now.dtend != rootEvent.dtend ||
            now.rrule != rootEvent.rrule ||
            now.categories.join('\n') != rootEvent.categories.join('\n')) {
          changed = true;
        }
      }
      for (final n in noteGroup) {
        final now = current[n.uid];
        if (now == null ||
            now.summary != n.summary ||
            now.description != n.description ||
            now.lastModified != n.lastModified ||
            now.parentUid != n.parentUid) {
          changed = true;
        }
      }
      for (final t in taskGroup) {
        final now = currentTasks[t.uid];
        if (now == null ||
            now.summary != t.summary ||
            now.description != t.description ||
            now.lastModified != t.lastModified ||
            now.parentUid != t.parentUid ||
            now.status != t.status ||
            now.due != t.due ||
            now.categories.join('\n') != t.categories.join('\n')) {
          changed = true;
        }
      }
      if (changed) {
        if (!stale(src)) {
          error =
              'An item changed while moving. The copies are in the other '
              'workspace; the originals were kept.';
          notifyListeners();
        }
        return null;
      }
      for (final t in taskGroup.reversed) {
        await (src as SpaceNoteSource).deleteTask(t.uid);
      }
      if (rootEvent != null) {
        await (src as SpaceNoteSource).deleteEvent(rootEvent.uid);
      }
      for (final n in noteGroup.reversed) {
        await src.delete(n.uid);
      }
      if (stale(src)) return count;
      final loaded = await src.load();
      if (stale(src)) return count;
      setNotes(loaded);
      if (src is SpaceNoteSource) {
        setTasks(await src.loadTasks());
        setEvents(await src.loadEvents());
      }
      if (stale(src)) return count;
      afterMove();
      drafts.removeWhere((u, d) => !d.dirty && tree.find(u) == null);
      error = null;
      release();
      notifyListeners();
      if (connected) thenSync();
      return count;
    } catch (e) {
      if (!stale(src)) {
        // Some originals may already be gone: show what is really there.
        try {
          setNotes(await src.load());
          if (src is SpaceNoteSource) {
            setTasks(await src.loadTasks());
            setEvents(await src.loadEvents());
          }
        } catch (_) {}
        error = 'Move failed: $e';
        notifyListeners();
      }
      return null;
    }
  }

  // ---- Drafts, autosave and board undo -------------------------------------

  /// Unsaved edit buffers by uid (notes, tasks, events).
  final Map<String, NoteDraft> drafts = {};
  final Map<String, TaskDraft> taskDrafts = {};
  final Map<String, EventDraft> eventDrafts = {};

  /// Autosave timers and in-flight flushes by uid.
  Duration autosaveDelay = const Duration(milliseconds: 1500);
  final Map<String, Timer> autosaveTimers = {};
  final Map<String, Future<bool>> flushing = {};

  /// The last board action's Undo; it belongs to the Space it was posted in.
  BoardUndo? pendingUndo;

  void rebaseDrafts() {
    for (final d in drafts.values) {
      final n = tree.find(d.uid)?.note;
      if (n == null || d.dirty) continue;
      final p = PlanItem.fromNote(n);
      // Ignore trailing whitespace: the store may normalise it.
      if (n.summary.trim() == d.originalTitle.trim() &&
          p.text.trimRight() == d.originalBody.trimRight()) {
        continue;
      }
      d.rebase(title: n.summary, body: p.text);
    }
  }

  void rebaseTaskDrafts() {
    for (final d in taskDrafts.values) {
      final t = taskById(d.uid);
      if (t == null || d.dirty) continue;
      if (t.summary.trim() == d.originalTitle.trim() &&
          t.description.trimRight() == d.originalBody.trimRight()) {
        continue;
      }
      d.rebase(title: t.summary, body: t.description);
    }
  }

  void rebaseEventDrafts() {
    for (final d in eventDrafts.values) {
      final e = eventById(d.uid);
      if (e == null || d.dirty) continue;
      if (e.summary.trim() == d.originalTitle.trim() &&
          e.location.trim() == d.originalLocation.trim() &&
          e.description.trimRight() == d.originalBody.trimRight()) {
        continue;
      }
      d.rebase(title: e.summary, location: e.location, body: e.description);
    }
  }

  /// Resets this group's state for a newly opened Space: the part of
  /// `AppState._openCurrent`'s field-reset list that belongs to the
  /// session, in the same order.
  void resetForOpen(NoteSource src, {String? workspaceId}) {
    // An Undo belongs to the Space it was posted in.
    pendingUndo = null;
    // The page belongs to the workspace left behind.
    workspacePage = null;
    source = src;
    this.workspaceId = workspaceId;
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
    boardQuery = '';
    tag = null;
    collapsed.clear();
    tagsOpen = false;
    taskTagsOpen = false;
    eventTagsOpen = false;
    scopeUid = null;
    homeDay = null;
    calendarSectionCollapsed = const {};
    homeCalendarFilter = const CalendarFilter();
    syncMessage = null;
    syncing = false;
    syncAgain = false;
    lastPassOk = true;
  }
}

/// The pages a workspace shows in its main pane, and the user's own Space
/// too (its Overview is Home). Pages fill the main pane and are never tabs.
enum WorkspacePage { overview, tasks, calendar, notes, inbox }
