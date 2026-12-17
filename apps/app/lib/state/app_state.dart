import 'dart:async';
import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:flutter/widgets.dart' show TextEditingController;

import '../data/agents_api.dart';
import '../data/key_value_storage.dart';
import '../data/note_source.dart';
import '../data/space_catalog.dart';
import '../data/storage_status.dart';
import '../ui/section_registry.dart'
    show
        personalSectionHidden,
        projectCalendarTab,
        workspaceListPages,
        workspaceTasksPage;
import 'entity_look.dart';
import 'agents_roster.dart';
import 'calendar_list_rules.dart';
import 'chord_keymap.dart';
import 'inbox_view.dart';
import 'key_nav.dart';
import 'nav_history.dart';
import 'palette_recents.dart';
import 'portfolio_rules.dart' show healthLabel, updateTitle;
import 'seen_store.dart';
import 'text_search.dart';
import 'note_draft.dart';
import 'sync_scheduler.dart';
import 'tab_state.dart';
import 'tag_rules.dart';
import 'event_draft.dart';
import 'event_rules.dart';
import 'home_today_rules.dart' show DockKey, dockOrder;
import 'task_list_rules.dart' show DueBucket;
import 'task_draft.dart';
import 'task_rules.dart';
import 'workspace_stats.dart' show ProjectRow, workItems;
import 'uid.dart';
import 'workspace_session.dart';
import 'bulk_selection.dart';

export 'package:davdart/davdart.dart' show BoardItem, compareBoardItems;

part 'app_state_bulk.dart';
part 'app_state_spaces.dart';

enum ViewMode { board, list }

/// The sections the side panel can show, chosen with the icon rail. A
/// personal section ([inbox], [notes], [tasks], [events]) names a rail item
/// and its full page ([AppState.personalPageOf]) and never a panel; the ids
/// stay so saved selections still load.
enum Section {
  /// Captured items and items addressed to you; closed by hand.
  inbox,
  notes,
  tasks,
  events,
  projects,

  /// A project's own page (a placeholder for now); needs a project scope.
  overview,
  search,
  account,
  settings,
}

/// The sections that fill the side panel. Every other section's surface is
/// its page (or, for the retired [Section.overview], nothing), so it can
/// never be the panel's section.
const panelSections = {Section.projects, Section.account, Section.settings};

/// The tabs of a project's page, in switcher order.
/// The parts of the Home page, in the header switcher.
enum MyWorkTab { today, tasks, inbox }

enum ProjectTab { overview, board, tasks, calendar, notes }

/// How much time the calendar shows at once.
enum CalendarScale { day, week, month, year }

/// The fixed status set, in board order.
const boardOrder = allowedStatuses;

/// The board column for notes (or tasks) whose status word is not in
/// [boardOrder]: nothing is rewritten, so nothing disappears.
const otherColumn = 'other';

/// The column a status word belongs in: itself when it is in the fixed set,
/// else [otherColumn].
String statusColumn(String status) =>
    boardOrder.contains(status) ? status : otherColumn;

String _clock() {
  final n = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(n.hour)}:${two(n.minute)}';
}

/// A named combination of view, search text, tag filter and folder scope.
/// Stored as a `kind-view` note in the Space, so it syncs; the stored format
/// is documented on [SavedViewSpec] in the core.
/// A board change Undo can revert: [label] names the item and the change.
/// A task's status-related fields, captured before a change so Undo can put
/// them back exactly (a plain status word would re-stamp COMPLETED/percent).
class _TaskStatusState {
  _TaskStatusState(Task t)
    : status = t.status,
      percentComplete = t.percentComplete,
      completed = t.completed,
      tags = [
        for (final c in t.categories)
          if (c.startsWith('status-')) c,
      ];
  final String? status;
  final int? percentComplete;
  final DateTime? completed;
  final List<String> tags;

  void applyTo(Task t) {
    t.status = status;
    t.percentComplete = percentComplete;
    t.completed = completed;
    t.categories
      ..removeWhere((c) => c.startsWith('status-'))
      ..addAll(tags);
  }
}

class BoardUndo {
  BoardUndo(this.label, this.undo);
  final String label;
  final Future<void> Function() undo;
}

class SavedView {
  SavedView(
    this.name,
    this.view,
    this.query,
    this.tags, {
    this.folderUid,
    this.uid = '',
  });
  final String name;
  final ViewMode view;
  final String query;

  /// The tags the view filters by (the app filters by one at a time).
  final List<String> tags;

  /// The folder the view is scoped to; null means the whole Space.
  final String? folderUid;

  /// The uid of the note that stores the view.
  final String uid;

  String? get tag => tags.isEmpty ? null : tags.first;

  SavedViewSpec toSpec() => SavedViewSpec(
    uid: uid,
    name: name,
    mode: view.name,
    search: query,
    tags: tags,
    folderUid: folderUid,
  );

  /// The note that stores this view.
  Note toNote() => toSpec().toNote();

  /// Reads a `kind-view` note; null for any other note.
  static SavedView? fromNote(Note n) {
    final s = SavedViewSpec.fromNote(n);
    if (s == null) return null;
    return SavedView(
      s.name,
      s.mode == 'list' ? ViewMode.list : ViewMode.board,
      s.search,
      s.tags,
      folderUid: s.folderUid,
      uid: s.uid,
    );
  }

  /// Reads a view from the old local-prefs form (name, view, query, tag).
  static SavedView? fromLegacyJson(Object? j) {
    if (j is! Map) return null;
    final name = j['name'];
    if (name is! String || name.trim().isEmpty) return null;
    return SavedView(
      name.trim(),
      ViewMode.values.firstWhere(
        (v) => v.name == j['view'],
        orElse: () => ViewMode.board,
      ),
      j['query'] is String ? j['query'] as String : '',
      [if (j['tag'] is String && (j['tag'] as String).isNotEmpty) j['tag']],
    );
  }
}

/// A note found by a search across every Space.
class SpaceHit {
  const SpaceHit(this.space, this.note, {this.task, this.event});

  /// A hit on a task: [note] is a stand-in carrying its uid, title, text and
  /// tags so code that only reads those keeps working; [task] is the real
  /// item.
  SpaceHit.forTask(this.space, Task t)
    : task = t,
      event = null,
      note = Note(
        uid: t.uid,
        summary: t.summary,
        description: t.description,
        categories: List.of(t.categories),
        parentUid: t.parentUid,
        created: t.created,
        lastModified: t.lastModified,
      );

  /// A hit on an event, built like [SpaceHit.forTask]: [event] is the real
  /// item.
  SpaceHit.forEvent(this.space, Event e)
    : event = e,
      task = null,
      note = Note(
        uid: e.uid,
        summary: e.summary,
        description: e.description,
        categories: List.of(e.categories),
        parentUid: e.parentUid,
        created: e.created,
        lastModified: e.lastModified,
      );
  final SpaceInfo space;
  final Note note;
  final Task? task;
  final Event? event;
  bool get isTask => task != null;
  bool get isEvent => event != null;
}

/// Which edge of the window the shell's icon rail sits on.
enum LayoutSide { start, end }

/// Where a plain click on a note opens it: the side peek or the main area.
enum OpenMode { peek, main }

class AppState extends ChangeNotifier {
  AppState(
    NoteSource source, {
    this.prefs,
    this.catalog,
    DateTime Function()? clock,
    SyncTimerFactory? timer,
    this._agentsApi,
    this.filesLooseIntoGeneral = true,
  }) : session = WorkspaceSession(source),
       _schedulerClock = clock ?? DateTime.now,
       _schedulerTimer = timer ?? Timer.new {
    session.addListener(notifyListeners);
    session.beforeWrite = (src) => src.stamper = _stamper;
    // The open Space names the session: it saves the session's strip under
    // that Space's keys.
    session.workspaceId = catalog?.current;
    // Home collapse prefs of headers that no longer exist.
    prefs?.remove('davdart.home.board.collapsed.v1');
    prefs?.remove('davdart.home.today.collapsed.v1');
    final saved = prefs?.read(_sectionKey);
    final savedSection = Section.values.firstWhere(
      (v) => v.name == saved,
      orElse: () => Section.projects,
    );
    section = _landing(savedSection);
    sidebarCollapsed = prefs?.read(_collapsedKey) == 'true';
    final w = double.tryParse(prefs?.read(_widthKey) ?? '');
    sidebarWidth = (w == null || !w.isFinite) ? null : w;
    final dw = double.tryParse(prefs?.read(_detailWidthKey) ?? '');
    detailWidth = (dw == null || !dw.isFinite) ? null : dw;
    layoutSide = prefs?.read(_layoutSideKey) == LayoutSide.end.name
        ? LayoutSide.end
        : LayoutSide.start;
    openMode = prefs?.read(_openModeKey) == OpenMode.main.name
        ? OpenMode.main
        : OpenMode.peek;
    vimKeys = prefs?.read(_vimKeysKey) != 'false';
    vimEditor = prefs?.read(_vimEditorKey) != 'false';
    _readScopePrefs();
  }

  final AgentsApi? _agentsApi;
  AgentsRoster? _agents;

  /// The agents of the connected server (cached for the session). Built on
  /// first use; the API defaults to `/agents-api/` with the account login.
  AgentsRoster get agents => _agents ??= (AgentsRoster(
    () => _agentsApi ?? HttpAgentsApi(credentials: () => catalog?.account),
  )..addListener(notifyListeners));

  /// The agent names for the Assignee picker. Starts the one-time load of the
  /// roster when a server login exists (the pickers rebuild when it lands).
  Set<String> get agentNames {
    final r = agents;
    if (r.status == RosterStatus.idle &&
        (_agentsApi != null || catalog?.account != null)) {
      scheduleMicrotask(r.ensureLoaded);
    }
    return r.names;
  }

  static const _vimKeysKey = 'davdart.vim.keys.v1';
  static const _vimEditorKey = 'davdart.vim.editor.v1';

  ChordKeymap? _chords;
  String? _chordsSig;

  /// The global chord keymap for the platform and the stored overrides
  /// (read once per platform change; see [ChordKeymap]).
  ChordKeymap get chords {
    final raw = prefs?.read(ChordKeymap.prefKey);
    final sig =
        '$defaultTargetPlatform|${ChordKeymap.debugIsWeb ?? kIsWeb}|$raw';
    if (_chords == null || _chordsSig != sig) {
      _chords = ChordKeymap.fromPref(raw);
      _chordsSig = sig;
    }
    return _chords!;
  }

  /// The setting "Vim keys" (default on): bare-letter keyboard bindings. Off
  /// leaves Ctrl/Cmd+K and the arrow keys and Enter in focused lists.
  bool vimKeys = true;

  void setVimKeys(bool v) {
    if (vimKeys == v) return;
    vimKeys = v;
    if (v) {
      prefs?.remove(_vimKeysKey);
    } else {
      prefs?.write(_vimKeysKey, 'false');
    }
    nav.clearPending();
    notifyListeners();
  }

  /// The setting "Vim editing" (default on): modal editing (Normal, Insert,
  /// Visual) in the long text fields of the note, task and event editors.
  /// Keyboard only: the touch layout never uses it. Off keeps the plain
  /// field and Esc leaving edit mode.
  bool vimEditor = true;

  void setVimEditor(bool v) {
    if (vimEditor == v) return;
    vimEditor = v;
    if (v) {
      prefs?.remove(_vimEditorKey);
    } else {
      prefs?.write(_vimEditorKey, 'false');
    }
    notifyListeners();
  }

  /// Keyboard focus and cursors (see [KeyNav]).
  final KeyNav nav = KeyNav();

  static const _openModeKey = 'davdart.open.mode.v1';

  /// The setting "Open notes in": what a plain click on a note does in the
  /// tree, lists, board, search and saved-view results. The context menu
  /// offers both whatever this says.
  OpenMode openMode = OpenMode.peek;

  void setOpenMode(OpenMode m) {
    if (openMode == m) return;
    openMode = m;
    if (m == OpenMode.peek) {
      prefs?.remove(_openModeKey);
    } else {
      prefs?.write(_openModeKey, m.name);
    }
    notifyListeners();
  }

  /// Opens note [uid] in [mode] (default: the setting). The peek asks about
  /// unsaved edits only when its own draft would be lost; focusing a note
  /// that already has a main tab never asks.
  /// Returns false when nothing opened (unknown note, or the user chose to
  /// keep editing the peek draft).
  Future<bool> openNote(String uid, {OpenMode? mode}) async {
    final isItem = _isTask(uid) || _isEvent(uid);
    if (tree.find(uid) == null && !isItem) return false;
    // Narrow (phone): there is no peek, every item opens full screen.
    if (narrow || (mode ?? openMode) == OpenMode.main) {
      _openTab(uid);
    } else if (_tabs.contains(_tabOf(uid)) || peekUid == uid) {
      select(uid);
    } else {
      var done = false;
      await guarded(() {
        select(uid);
        done = true;
      });
      return done;
    }
    return true;
  }

  /// The phone's Back stack: the places the user came through (page, open
  /// item, Inbox detail, folder scope). Only fed while [narrow].
  final NavHistory navHistory = NavHistory();

  /// Where the user is now, as a stack entry.
  NavPlace get currentPlace {
    final tab = activeTab;
    return NavPlace(
      tab: tab,
      page: tab == null ? workspacePage : null,
      inboxUid: shownInboxDetail,
      scope: tab == null ? scopeUid : null,
      myTab: tab == null && showsMyWork ? myWorkTab : null,
    );
  }

  /// Remembers the current place as the one to return to (phone only; Home
  /// itself is the fallback, never stacked).
  void _pushPlace() {
    if (!narrow) return;
    final here = currentPlace;
    if (!here.isRoot) navHistory.push(here);
  }

  /// Remembers the page being left when [to] is opened (phone only).
  void _pushHistory(DocTab to) {
    if (activeTab == to) return;
    _pushPlace();
  }

  bool _placeUsable(NavPlace p) {
    final t = p.tab;
    if (t != null) return p != currentPlace && _tabAlive(t);
    final uid = p.inboxUid;
    if (uid != null && inboxItemById(uid) == null) return false;
    // A deleted folder scope is dropped: the place is what is left of it.
    final scope = p.scope;
    final gone = scope != null && tree.find(scope) == null;
    final effective = gone
        ? NavPlace(page: p.page, inboxUid: p.inboxUid, myTab: p.myTab)
        : p;
    return effective != currentPlace;
  }

  bool _tabAlive(DocTab t) {
    final o = sessionFor(t);
    return switch (t.kind) {
      TabKind.note || TabKind.task || TabKind.event => o.findItem(t.id) != null,
      TabKind.project => o.projectIndex.isProject(t.id),
      TabKind.view => o.viewNotes.containsKey(t.id),
    };
  }

  /// Whether the main area shows Home itself (or the workspace's Overview,
  /// its Home), whatever its scope.
  bool get atHomePlace =>
      activeTab == null &&
      shownInboxDetail == null &&
      (workspacePage == null || workspacePage == WorkspacePage.myWork);

  /// Whether Back has a place to return to (the phone's top bar shows it).
  bool get canNavBack {
    if (!narrow) return false;
    navHistory.prune(_placeUsable);
    return !navHistory.isEmpty || shownInboxDetail != null;
  }

  /// Back to the previous place. False when none is left.
  bool navBack() {
    if (!narrow) return false;
    final p = canNavBack ? navHistory.pop(_placeUsable) : null;
    if (p != null) {
      _restorePlace(p);
      return true;
    }
    if (shownInboxDetail != null) {
      closeInboxDetail();
      return true;
    }
    return false;
  }

  void _restorePlace(NavPlace p) {
    final tab = p.tab;
    if (tab != null) {
      _show(tab);
      return;
    }
    _show(null);
    // Home (myWork) is a view, never a remembered page.
    session.workspacePage = p.page == WorkspacePage.myWork ? null : p.page;
    // A Home place shows over the open Space again, on its own tab.
    _myWorkOver = inWorkspace && p.myTab != null;
    if (p.myTab != null) _myWorkTab = p.myTab!;
    final scope = p.scope;
    if (scope != null && tree.find(scope) != null) _scopeTo(scope);
    inboxDetailUid = p.inboxUid;
    bulk.clear();
    notifyListeners();
  }

  /// The uid and name of the item [uid] sits inside: its parent note, folder,
  /// task or event, or null at the top level. A personal container is not a
  /// place to go back to, so it stands in as the top level.
  ({String uid, String label})? parentItemOf(String uid) {
    final item = findItem(uid);
    final parentUid = switch (item) {
      Note n => n.parentUid,
      Task t => t.parentUid,
      Event e => e.parentUid,
      _ => null,
    };
    if (parentUid == null) return null;
    final parent = findItem(parentUid);
    final label = switch (parent) {
      Note n => n.summary,
      Task t => t.summary,
      Event e => e.summary,
      _ => null,
    };
    if (label == null) return null;
    return (uid: parentUid, label: label);
  }

  /// Opens the item [uid] sits inside where [uid] is shown: in the peek when
  /// the peek holds it, else in the main area.
  Future<void> openParentOf(String uid) async {
    final parent = parentItemOf(uid);
    if (parent == null) return;
    if (peekUid == uid) {
      select(parent.uid);
      return;
    }
    await openNote(parent.uid, mode: OpenMode.main);
  }

  /// What the item [uid] really sits in, as the "Belongs to" row reads: the
  /// parent task it is a sub-task of, else the project it belongs to, else its
  /// parent (a note or a folder outside every project), else 'Personal'.
  String belongsToOf(String uid) {
    final parent = parentItemOf(uid);
    final parentUid = parent?.uid;
    if (parent == null || parentUid == null) return 'Personal';
    if (_taskById(parentUid) != null) return parent.label;
    final project =
        projectIndex.projectOf(uid) ?? projectIndex.projectOf(parentUid);
    if (project != null) return project.summary;
    return parent.label;
  }

  /// Set by the shell: the narrow layout is showing. It has no peek pane, so
  /// opening an item always opens it as a main tab.
  bool get narrow => _narrow;
  bool _narrow = false;
  set narrow(bool v) {
    // Wide never stacks: entries from a narrower spell must not come back.
    if (_narrow && !v) navHistory.clear();
    _narrow = v;
  }

  /// Narrow: the inbox item shown in the main body in place of the Inbox page
  /// (inside the chrome); null shows the list. Cleared by any other page.
  String? inboxDetailUid;

  /// The detail actually on screen: [inboxDetailUid] only while the Inbox
  /// page is the narrow main view (a Space switch or a tab leaves it stale).
  String? get shownInboxDetail => narrow && onInboxTab ? inboxDetailUid : null;

  /// Whether the main pane shows Home's Inbox tab.
  bool get onInboxTab => showsMyWork && _myWorkTab == MyWorkTab.inbox;

  void openInboxDetail(String uid) {
    if (shownInboxDetail != uid) _pushPlace();
    inboxDetailUid = uid;
    notifyListeners();
  }

  void closeInboxDetail() {
    if (inboxDetailUid == null) return;
    inboxDetailUid = null;
    notifyListeners();
  }

  /// Opens task [uid] like [openNote] (peek or main per the setting).
  Future<bool> openTask(String uid, {OpenMode? mode}) =>
      _isTask(uid) ? openNote(uid, mode: mode) : Future.value(false);

  /// A plain click on a task entry; same rules as [clickNote].
  Future<void> clickTask(String uid) => clickNote(uid);

  /// Opens event [uid] like [openNote] (peek or main per the setting).
  Future<bool> openEvent(String uid, {OpenMode? mode}) =>
      _isEvent(uid) ? openNote(uid, mode: mode) : Future.value(false);

  /// A plain click on an event entry; same rules as [clickNote].
  Future<void> clickEvent(String uid) => clickNote(uid);

  /// True when [uid] names a task (and no note).
  bool _isTask(String uid) => tree.find(uid) == null && _taskById(uid) != null;

  /// True when [uid] names an event (and no note or task).
  bool _isEvent(String uid) =>
      tree.find(uid) == null &&
      _taskById(uid) == null &&
      _eventById(uid) != null;

  DocTab _tabOf(String uid) => _owned(
    _isTask(uid)
        ? DocTab.task(uid)
        : _isEvent(uid)
        ? DocTab.event(uid)
        : DocTab.note(uid),
  );

  void _openTab(String uid) => _isTask(uid)
      ? openTaskTab(uid)
      : _isEvent(uid)
      ? openEventTab(uid)
      : openNoteTab(uid);

  /// Ctrl or Cmd held during a click: the opposite of [openMode]; else null.
  OpenMode? get modifierOpenMode {
    final kb = HardwareKeyboard.instance;
    if (!kb.isControlPressed && !kb.isMetaPressed) return null;
    return openMode == OpenMode.peek ? OpenMode.main : OpenMode.peek;
  }

  String? _clickUid;
  String? _clickSurface;
  DateTime? _clickAt;

  /// Time source for the double-click window; tests swap in a fake clock so
  /// a slow machine cannot stretch the gap between two simulated clicks.
  @visibleForTesting
  DateTime Function() clickClock = DateTime.now;

  /// A click on a note entry: opens it per [openMode] (the opposite with
  /// Ctrl or Cmd held), and a second
  /// click on the same note within [doubleClickWindow] promotes it to main.
  Future<void> clickNote(String uid) {
    final opposite = modifierOpenMode;
    if (opposite != null) {
      _clickUid = null;
      _clickAt = null;
      return openNote(uid, mode: opposite);
    }
    final now = clickClock();
    final dbl =
        _clickUid == uid &&
        _clickSurface == 'entry' &&
        _clickAt != null &&
        now.difference(_clickAt!) < doubleClickWindow;
    _clickUid = dbl ? null : uid;
    _clickSurface = 'entry';
    _clickAt = dbl ? null : now;
    return dbl ? Future.sync(() => _openTab(uid)) : openNote(uid);
  }

  /// Registers a click on a note that is already open (the peek tab) and
  /// promotes it when it is a double click.
  void clickOpenNote(String uid) {
    if (uid.isEmpty) return;
    final now = clickClock();
    final dbl =
        _clickUid == uid &&
        _clickSurface == 'peek' &&
        _clickAt != null &&
        now.difference(_clickAt!) < doubleClickWindow;
    _clickUid = dbl ? null : uid;
    _clickSurface = 'peek';
    _clickAt = dbl ? null : now;
    if (dbl) _openTab(uid);
  }

  static const doubleClickWindow = Duration(milliseconds: 400);

  static const _detailWidthKey = 'davdart.detail.width.v1';
  static const _layoutSideKey = 'davdart.layout.side.v1';

  /// Dragged width of the detail pane in the split layout; null means the
  /// default token. Callers clamp it.
  double? detailWidth;

  /// Which edge the icon rail sits on; [LayoutSide.end] mirrors the shell.
  LayoutSide layoutSide = LayoutSide.start;

  void setDetailWidth(double? w, {bool save = true}) {
    if (detailWidth != w) {
      detailWidth = w;
      notifyListeners();
    }
    if (!save) return;
    if (w == null) {
      prefs?.remove(_detailWidthKey);
    } else {
      prefs?.write(_detailWidthKey, '$w');
    }
  }

  void setLayoutSide(LayoutSide side) {
    if (layoutSide == side) return;
    layoutSide = side;
    if (side == LayoutSide.start) {
      prefs?.remove(_layoutSideKey);
    } else {
      prefs?.write(_layoutSideKey, side.name);
    }
    notifyListeners();
  }

  static const _sectionKey = 'davdart.section.v1';
  static const _collapsedKey = 'davdart.sidebar.collapsed.v1';
  static const _widthKey = 'davdart.sidebar.width.v1';

  /// Whether the docked side panel is folded away (wide layout only; the
  /// narrow sheet ignores it).
  bool sidebarCollapsed = false;

  /// Dragged width of the docked side panel; null means the default token.
  /// Callers clamp it to the token limits.
  double? sidebarWidth;

  void setSidebarCollapsed(bool v) {
    if (sidebarCollapsed == v) return;
    sidebarCollapsed = v;
    prefs?.write(_collapsedKey, '$v');
    // The panel is gone: the keyboard focus it held moves to the main pane.
    if (v && nav.area == NavArea.panel) nav.focusArea(NavArea.main);
    notifyListeners();
  }

  /// Sets the side panel width (null restores the default). While dragging,
  /// pass `save: false` and save once at the end.
  void setSidebarWidth(double? w, {bool save = true}) {
    if (sidebarWidth != w) {
      sidebarWidth = w;
      notifyListeners();
    }
    if (!save) return;
    if (w == null) {
      prefs?.remove(_widthKey);
    } else {
      prefs?.write(_widthKey, '$w');
    }
  }

  /// Which section the side panel shows: always one with a panel
  /// ([panelSections]); a personal section is a page, never the panel's.
  Section section = Section.projects;

  /// Whether the current Space's collection can hold what [s] lists.
  bool supportsSection(Section s) => switch (s) {
    Section.notes => supportsNotes,
    Section.tasks => supportsTasks,
    Section.events => supportsEvents,
    // The panel is the workspace navigation: it lists the Space's pages
    // whatever the collection holds, and its projects when there are any.
    Section.projects => true,
    // The Inbox is stored as notes: no notes, no Inbox (and no comments).
    Section.inbox => supportsNotes,
    // The old main-area Overview section is retired: projects open in tabs.
    Section.overview => false,
    _ => true,
  };

  /// Whether the open scope is a project or a folder inside one.
  bool get scopeInProject {
    final uid = scopeUid;
    return uid != null && projectIndex.projectOf(uid) != null;
  }

  /// True when the Space has a Projects container or any project folder.
  bool get hasProjects {
    final ix = projectIndex;
    return ix.projects().isNotEmpty || ix.containers().isNotEmpty;
  }

  /// The section to open on: the saved one when it has a panel. A saved
  /// personal or Overview section (one whose surface is a page, or is
  /// retired) starts on the workspace's Projects panel; one the Space cannot
  /// hold is resolved once it loads.
  Section _landing(Section s) =>
      panelSections.contains(s) ? s : Section.projects;

  /// [s] as the panel can show it: a personal section's surface is its page,
  /// so the panel shows the workspace's Projects panel instead. Every panel
  /// section is available in every Space.
  Section resolveSection(Section s) =>
      panelSections.contains(s) ? s : Section.projects;

  void setSection(Section s) {
    s = resolveSection(s);
    setSidebarCollapsed(false);
    if (section == s) {
      notifyListeners();
      return;
    }
    section = s;
    bulk.clear();
    prefs?.write(_sectionKey, s.name);
    notifyListeners();
  }

  /// Shows the open Space's own landing page (its Overview; My work in the
  /// user space). Not global Home: that is [showMyWork] / [goHome].
  void showHome() {
    _showHomePlace();
    // Home starts a fresh Back stack.
    navHistory.clear();
  }

  /// My work from anywhere. It is a global view, so no Space is switched.
  Future<void> goHome() async {
    clearSearch();
    showMyWork();
  }

  /// Shows My work over the open Space and starts a fresh Back stack.
  void showMyWork() {
    _showHomePlace();
    // A view over the open Space, not a page of it: never saved in the
    // session, so coming back to the Space restores its own page.
    _myWorkOver = inWorkspace;
    navHistory.clear();
    notifyListeners();
  }

  bool _myWorkOver = false;

  /// Home on its Inbox tab, from anywhere (palette, notifications, Today's
  /// Inbox card, deep links). No Space is switched.
  void showInbox() {
    final from = currentPlace;
    _myWorkTab = MyWorkTab.inbox;
    _showHomePlace();
    _myWorkOver = inWorkspace;
    // The page being left is where Back returns to (phone only).
    if (narrow && from != currentPlace && !from.isRoot) navHistory.push(from);
    if (!narrow) setSidebarCollapsed(true);
    notifyListeners();
  }

  /// The Home (Overview) of Space [id], opened from the phone's tab grid.
  Future<void> openSpaceHome(String id) async {
    if (id != currentSpaceId && !await switchSpace(id)) return;
    clearSearch();
    showHome();
    if (isUserSpaceMounted) showWorkspacePage(WorkspacePage.overview);
  }

  void _showHomePlace() {
    // Home is the personal view: any workspace page is left.
    session.workspacePage = null;
    _myWorkOver = false;
    _show(null);
  }

  /// The personal section whose page fills the main area (Inbox, Notes,
  /// Tasks, Calendar); null on Home, a tab and a panel-only section. The
  /// create action and the + menu follow it.
  Section? get personalPageSection => onInboxTab
      ? Section.inbox
      : switch (workspacePage) {
          WorkspacePage.notes => Section.notes,
          WorkspacePage.tasks => Section.tasks,
          WorkspacePage.calendar => Section.events,
          WorkspacePage.overview || WorkspacePage.myWork || null => null,
        };

  /// The main-area page of personal section [s] ([Section.notes], Tasks,
  /// Events -> Calendar, Inbox); null for Home and for the sections that only
  /// have a side panel (Search, Account, Settings, Projects).
  WorkspacePage? personalPageOf(Section? s) => switch (s) {
    Section.inbox => WorkspacePage.myWork,
    Section.notes => WorkspacePage.notes,
    Section.tasks => WorkspacePage.tasks,
    Section.events => WorkspacePage.calendar,
    _ => null,
  };

  /// The workspace page in the main pane (null: Home or a tab). Pages are not
  /// tabs, so a tab being active hides it; the session remembers the page, so
  /// the Home tab brings it back after any tab. The user's own Space has no
  /// Overview page: its pages are Home and the pages of its rail items.
  WorkspacePage? get workspacePage {
    if (activeTab != null) return null;
    // Every workspace, the user's own included: its Home tab shows the page
    // its session last had. Until one is chosen that is the Overview, except
    // in the user space, which lands on My work.
    if (inWorkspace) {
      if (_myWorkOver) return WorkspacePage.myWork;
      return session.workspacePage ??
          (isUserSpaceMounted ? WorkspacePage.myWork : WorkspacePage.overview);
    }
    // A fixed source with no catalog is one plain workspace.
    return session.workspacePage;
  }

  /// True when a catalog with a user space is open: every Space, the user's
  /// own included, is an ordinary workspace (its first tab and Home place show
  /// the workspace Overview). My work is the global Me view, [showMyWork].
  bool get inWorkspace {
    final c = catalog;
    return c != null && c.userSpaceId != null;
  }

  /// Shows workspace page [p] in the main pane: leaves any tab for Home's
  /// place (clearing the scope) and puts the page there. No tab is made.
  void showWorkspacePage(WorkspacePage p) {
    // The Notes page is switched off (workspaceListPages) and the Tasks page
    // can be (workspaceTasksPage): their routes land on the Overview.
    if ((!workspaceListPages && p == WorkspacePage.notes) ||
        (!workspaceTasksPage && p == WorkspacePage.tasks)) {
      p = WorkspacePage.overview;
    }
    final was = workspacePage;
    final from = currentPlace;
    _showHomePlace();
    session.workspacePage = p;
    // A pick belongs to the view it was made in, as a section or tab change
    // clears it.
    if (workspacePage != was) bulk.clear();
    // The page being left is where Back returns to (phone only).
    if (narrow && from != currentPlace && !from.isRoot) navHistory.push(from);
    notifyListeners();
  }

  /// Global Home (My work) fills the main pane over a workspace. Home belongs
  /// to no workspace, so the workspace's tab strip is not shown on it.
  bool get showsGlobalHome =>
      inWorkspace && activeTab == null && workspacePage == WorkspacePage.myWork;

  /// The tab strip's first tab: the open workspace's own page (the one its
  /// session last had, else its Overview), never global Home.
  Future<void> showWorkspaceHome() async {
    await activateTab(null);
    if (inWorkspace && workspacePage == WorkspacePage.myWork) {
      showWorkspacePage(WorkspacePage.overview);
    }
  }

  /// True when no document tab is focused: the main pane shows a page (Home
  /// or a workspace page).
  bool get atHome => activeTab == null;

  /// A press on a panel-only section's rail entry: shows the section, or
  /// folds the docked panel when that section is already the open one (a
  /// second press on the open item is how the rail folds its own panel, as it
  /// did on main). A folded panel keeps the section, so unfolding it later
  /// returns to where it was.
  void pressRail(Section s) {
    s = resolveSection(s);
    if (s == section && !sidebarCollapsed) {
      setSidebarCollapsed(true);
      return;
    }
    setSection(s);
  }

  /// A press on a personal section's rail entry: shows its page in the main
  /// pane and folds the docked side panel away, as [pressRailHome] does for
  /// Home. The page, not the panel, is the current place: the panel's own
  /// section is left as it is. The user space must be mounted;
  /// [openPersonalPage] mounts it first.
  void showPersonalPage(Section s) {
    // The Inbox is Home's third tab, a view over the open Space.
    if (s == Section.inbox) {
      showInbox();
      return;
    }
    final page = personalPageOf(s);
    if (page == null) return;
    // A personal page switched off (personalSections) lands on Home.
    if (personalSectionHidden(s)) {
      showMyWork();
      if (!narrow) setSidebarCollapsed(true);
      return;
    }
    showWorkspacePage(page);
    // The phone has no docked panel: nothing to fold, and no fold to write.
    if (!narrow) setSidebarCollapsed(true);
  }

  /// The page open in flight (see [openPersonalPage]): a second press waits
  /// for it instead of starting a switch of its own.
  Future<bool>? _pageOpen;

  /// [showPersonalPage] after opening the user space when another is mounted.
  /// False when it stayed put (the user kept editing unsaved changes).
  ///
  /// One open runs at a time: a press that lands while a switch is in flight
  /// waits for it and then opens its own page. Two unqueued presses would race
  /// two switches (two loads and, with drafts, two settle dialogs), the second
  /// arriving after the first's selection, so it saw the Space it was asking
  /// for and dropped the press.
  Future<bool> openPersonalPage(Section s) async {
    final pending = _pageOpen;
    if (pending != null) await pending;
    final opening = _openPersonalPageNow(s);
    _pageOpen = opening;
    try {
      return await opening;
    } finally {
      if (identical(_pageOpen, opening)) _pageOpen = null;
    }
  }

  Future<bool> _openPersonalPageNow(Section s) async {
    if (s == Section.inbox) {
      showInbox();
      return true;
    }
    final c = catalog;
    final id = c?.userSpaceId;
    if (id != null && !isUserSpaceMounted) {
      // False means "the user kept editing unsaved changes" or "the Space
      // changed to the one asked for in the meantime"; only the first stays
      // put, so re-check the mount before giving the press up.
      if (!await switchSpace(id) && !isUserSpaceMounted) return false;
    }
    showPersonalPage(s);
    return true;
  }

  /// A press on the rail's Home entry: shows Home and folds the docked side
  /// panel away (the same persisted pref as folding a section), so Home takes
  /// the whole width. Only a rail press folds; reaching Home any other way
  /// (the tab strip, the palette, a 'Go to' action, a keyboard shortcut)
  /// leaves the panel exactly as it is.
  void pressRailHome() {
    showMyWork();
    setSidebarCollapsed(true);
  }

  /// The open Space's state. Public members below forward to it.
  final WorkspaceSession session;

  /// Sessions mounted for Spaces other than the open one, by Space id: a tab
  /// that names another workspace reads its page state there. Mounted on first
  /// use and not loaded (the session lifecycle is a later step); the open
  /// Space is always [session], so it is never in this map.
  ///
  /// Idle ones are dropped together on a Space switch and when their Space is
  /// removed ([_dropIdleSessions], [removeSpace]); a later lookup mounts a
  /// fresh one. Dropping the reference is enough: a mounted session is never
  /// loaded, listened to or asked to save, so it holds no work in flight and
  /// nothing outside can read it. It is not disposed either, so a late async
  /// completion can never hit a disposed notifier; with no listener and no
  /// reference it is simply collected.
  final Map<String, WorkspaceSession> _sessions = {};

  /// What the Spaces other than the open one held when last read, by Space id
  /// (see [SpaceSnapshot], [CrossSpace.refreshOtherSpaces]). Home's Inbox and
  /// "Assigned to me" read these beside the open session.
  final Map<String, SpaceSnapshot> _others = {};
  Future<void>? _othersBusy;

  bool _disposed = false;

  /// Notifies for the cross-Space reads, which finish on their own time (a
  /// pass that ends after [dispose] must not notify).
  void _notifySpaces() {
    if (!_disposed) notifyListeners();
  }

  /// The ids of the sessions mounted for non-open Spaces.
  @visibleForTesting
  Set<String> get mountedSessionIds => _sessions.keys.toSet();

  /// Drops every session mounted for a Space other than the open one. Nothing
  /// displayed reads them (the main pane and the strip are the open session's),
  /// so a new lookup mounts a fresh one.
  void _dropIdleSessions() => _sessions.clear();

  /// The session that owns tab [t]: the one whose page state the tab reads.
  /// Home (null), and a tab saved before tabs carried a workspace, are the
  /// open Space's.
  WorkspaceSession sessionFor(DocTab? t) => sessionForWorkspace(t?.workspaceId);

  /// The session of workspace [workspaceId]: the open Space's when it is null,
  /// when there is no catalog (one fixed source), or when no such Space is on
  /// this device.
  WorkspaceSession sessionForWorkspace(String? workspaceId) {
    final c = catalog;
    final id = workspaceId;
    if (c == null || id == null || id == c.current) return session;
    if (!c.spaces.any((s) => s.id == id)) return session;
    return _sessions.putIfAbsent(id, () {
      final s = WorkspaceSession(c.sourceFor(id), workspaceId: id);
      s.beforeWrite = (src) => src.stamper = _stamper;
      return s;
    });
  }

  /// The session whose page state the main area reads: the one that owns the
  /// focused tab, or the open Space's on Home.
  WorkspaceSession get pageSession => sessionFor(activeTab);

  NoteSource get source => session.source;
  set source(NoteSource v) => session.source = v;

  /// The Spaces on this device; null when the app has just one fixed source.
  final SpaceCatalog? catalog;

  /// Injected time sources for the schedule; production uses the defaults.
  final DateTime Function() _schedulerClock;
  final SyncTimerFactory _schedulerTimer;

  /// Owns the foreground-only schedule. The clock and timer factory are
  /// injectable so tests can drive the AppState wiring with fake time and no
  /// real timers.
  late final SyncScheduler<NoteSource> syncScheduler =
      SyncScheduler<NoteSource>(
        clock: _schedulerClock,
        timer: _schedulerTimer,
        sync: _syncPass,
        source: () => session.source,
        connected: (src) => src is SpaceNoteSource && src.connected,
        stale: session.stale,
        syncing: () => session.syncing,
      );

  List<SpaceInfo> get spaces => catalog?.spaces ?? const [];
  String? get currentSpaceName => catalog?.currentInfo?.name;
  String? get currentSpaceId => catalog?.current;

  /// Whether the open workspace can keep a description (a catalog Space).
  bool get canDescribe => catalog?.currentInfo != null;

  /// The open workspace's description (empty when none).
  String get currentDescription => workspaceDescription(currentSpaceId);

  /// The description of workspace [id]: the one text the Overview's About card
  /// and the workspace settings dialog both read and write
  /// ([setWorkspaceDescription]).
  String workspaceDescription(String? id) {
    for (final s in catalog?.spaces ?? const <SpaceInfo>[]) {
      if (s.id == id) return s.description;
    }
    return '';
  }

  /// How workspace [id] looks (default colour from its id, no icon unless
  /// chosen).
  EntityLook workspaceLook(String id) {
    final sp = catalog?.spaces.where((s) => s.id == id).firstOrNull;
    return EntityLook(
      id,
      colour: sp == null || sp.color.isEmpty ? null : sp.color,
      icon: sp == null || sp.icon.isEmpty ? null : sp.icon,
    );
  }

  /// The open workspace's look (a source with no catalog has the one id
  /// `workspace`).
  EntityLook get currentWorkspaceLook =>
      workspaceLook(currentSpaceId ?? 'workspace');

  /// Sets workspace [id]'s colour and icon (null or empty for none). The
  /// values are kept locally even when the server write fails; that shows the
  /// "Not saved" notice.
  Future<void> setWorkspaceAppearance(
    String id, {
    String? colour,
    String? icon,
  }) async {
    final c = catalog;
    if (c == null) return;
    final err = await c.setAppearance(id, colour ?? '', icon ?? '');
    notifyListeners();
    if (err == 'read-only') {
      reportNotSaved('read-only');
    } else if (err != null) {
      reportNotSaved('colour and icon kept here only: $err');
    }
  }

  /// How project [project] looks: its folder note's colour and icon lines,
  /// else the default colour of its uid.
  EntityLook projectLook(Note project) =>
      EntityLook(project.uid, colour: project.color, icon: project.icon);

  /// [projectLook] of the project (or folder note) with uid [uid]; the
  /// default look of the uid when it is not in the tree.
  EntityLook projectLookOf(String uid) {
    final n = tree.find(uid)?.note;
    return n == null ? EntityLook(uid) : projectLook(n);
  }

  /// Saves the open workspace's description. The text is kept locally even
  /// when the server write fails; that shows the "Not saved" notice.
  ///
  /// The text goes to workspace [id] (the open one by default): an editor
  /// passes the workspace it started on, so a switch mid-edit never saves
  /// into another workspace.
  Future<void> setWorkspaceDescription(String text, {String? id}) async {
    final c = catalog;
    id ??= c?.current;
    if (c == null || id == null) return;
    final err = await c.setDescription(id, text);
    notifyListeners();
    if (err == 'read-only') {
      reportNotSaved('read-only');
    } else if (err != null) {
      reportNotSaved('description kept here only: $err');
    }
  }

  /// True when there is a catalog but no Space in it (a new install, or
  /// every Space deleted): the app shows the first-run screen.
  bool get noSpace => catalog != null && catalog!.current == null;

  /// Whether the user's own Space is the one open. False before the first
  /// Space exists, and for a fixed notes source with no catalog.
  bool get isUserSpaceMounted {
    final c = catalog;
    return c != null && c.userSpaceId != null && c.current == c.userSpaceId;
  }

  /// Opens the user space when another one is mounted, through the same guarded
  /// switch as every other Space change. False means the caller must stop.
  Future<bool> mountUserSpace() async {
    final id = catalog?.userSpaceId;
    if (id == null) return false;
    if (isUserSpaceMounted) return true;
    return switchSpace(id);
  }

  /// Opens another Space: fresh selection and filters, its own notes.
  /// Returns false when it stayed put (same Space, or the user chose to keep
  /// editing unsaved changes).
  Future<bool> switchSpace(String id) async {
    final c = catalog;
    if (c == null || id == c.current) return false;
    if (!c.spaces.any((s) => s.id == id)) return false;
    if (!await _settleDrafts(_allDraftUids())) return false;
    _drafts.clear();
    _taskDrafts.clear();
    _eventDrafts.clear();
    c.select(id);
    // Never on a hidden workspace: reaching one (search, inbox) shows it.
    if (c.spaces.any((s) => s.id == id && s.hidden)) {
      c.setHidden(id, hidden: false);
    }
    nav.clearPending();
    navHistory.clear();
    await _openCurrent();
    return true;
  }

  /// Resets the view state and loads the catalog's current Space (or the
  /// empty source when there is none).
  Future<void> _openCurrent() async {
    final c = catalog!;
    final id = c.current;
    // A selection belongs to the Space it was made in (the undo is reset
    // with the session).
    bulk.clear();
    // A new Space starts with its done columns capped again.
    nav.boardOpen.remove('done#all');
    // Sessions mounted for Spaces left in the background hold no loaded state
    // and nothing displays them: drop them all and mount again on demand.
    _dropIdleSessions();
    _stashOpenSpace();
    if (id != null) _others.remove(id);
    session.resetForOpen(
      id == null ? const EmptyNoteSource() : c.sourceFor(id),
      workspaceId: id,
    );
    session.peekUid = null;
    searchController.text = '';
    boardSearchController.text = '';
    _resetTabs();
    _restoreScopePending = true;
    await load();
    // Re-arm for the new source without pretending the app came back to the
    // foreground, and without awaiting a pass the load may have started.
    syncScheduler.sourceChanged();
  }

  /// Creates a Space and opens it. With [onServer] (and an account) the
  /// collection is created on the server too; otherwise it stays local.
  Future<void> createSpace(
    String name, {
    bool onServer = false,
    bool notes = true,
    String? colour,
    String? icon,
  }) async {
    final c = catalog;
    if (c == null || name.trim().isEmpty) return;
    final look = (colour ?? '').isNotEmpty || (icon ?? '').isNotEmpty;
    if (!(onServer && c.account != null)) {
      final info = c.add(name);
      if (look) await c.setAppearance(info.id, colour ?? '', icon ?? '');
      await switchSpace(info.id);
      return;
    }
    syncMessage = 'Creating on server…';
    notifyListeners();
    try {
      final info = await c.addOnServer(name, notes: notes);
      if (look) {
        final err = await c.setAppearance(info.id, colour ?? '', icon ?? '');
        if (err != null) reportNotSaved('colour and icon kept here only: $err');
      }
      await switchSpace(info.id);
    } catch (e) {
      syncMessage = 'Could not create on server: $e';
      notifyListeners();
    }
  }

  /// The signed-in account's user name, if any.
  String? get accountUser => catalog?.account?.user;
  bool get canSignIn => catalog != null;

  /// Signs in at the account level and adds a Space per collection.
  Future<void> signIn(String user, String password) async {
    final c = catalog;
    if (c == null) return;
    syncMessage = 'Signing in…';
    notifyListeners();
    try {
      final n = await c.signIn(user.trim(), password);
      syncMessage = n == 0
          ? 'Signed in; no new collections'
          : 'Signed in; added $n workspace${n == 1 ? '' : 's'}';
      if (c.userSpaceIssue != null)
        syncMessage = '$syncMessage; ${c.userSpaceIssue}';
      // The open Space may just have been linked to the server.
      final src = source;
      if (src is EmptyNoteSource && c.current != null) {
        await _openCurrent(); // the first Space came with the account
      } else if (src is SpaceNoteSource &&
          c.currentInfo?.onServer == true &&
          src.account == null) {
        source = c.sourceFor(c.current!);
        notifyListeners();
        await load();
        syncScheduler.sourceChanged();
      }
    } catch (e) {
      syncMessage = 'Could not sign in: $e';
    }
    notifyListeners();
  }

  /// True while [refreshSpaces] runs (the Refresh button's busy state).
  bool refreshingSpaces = false;

  /// The last Refresh's result line ("Added 1, 2 no longer on the server",
  /// "Up to date", or the error), shown in the Workspaces group header.
  String? spacesResult;

  /// Workspaces the last discovery did not find, minus the user space (which
  /// is never removed): what the one-step cleanup offers.
  List<SpaceInfo> get removableGone {
    final c = catalog;
    if (c == null) return const [];
    return [
      for (final s in c.spaces)
        if (c.gone.contains(s.id) && s.id != c.userSpaceId) s,
    ];
  }

  /// The last listing lacked every server-backed workspace: bulk removal is
  /// off, only a per-workspace Remove (with a warning) is offered.
  bool get goneSuspect => catalog?.massLoss ?? false;

  /// The open workspace's collection is not on the server.
  bool get currentIsGone {
    final c = catalog;
    return c != null && c.current != null && c.gone.contains(c.current);
  }

  /// Looks at the server again before anything is deleted: the workspaces
  /// still missing from a successful, complete listing (the user space never
  /// among them), or null when the check could not be made.
  Future<List<SpaceInfo>?> confirmGone() async {
    final c = catalog;
    if (c == null) return null;
    final still = await c.rescanGone();
    notifyListeners();
    if (still == null) return null;
    return [
      for (final s in c.spaces)
        if (still.contains(s.id) && s.id != c.userSpaceId) s,
    ];
  }

  /// Removes exactly the workspaces [ids] from this device (the open one
  /// first leaves for the user space). Returns how many went.
  Future<int> removeGoneSpaces(List<String> ids) async {
    final c = catalog;
    if (c == null || c.massLoss) return 0; // a mass loss is suspect: never bulk
    var n = 0;
    for (final id in ids) {
      if (!c.spaces.any((s) => s.id == id) || id == c.userSpaceId) continue;
      // A flag cleared since the list was shown (a sync saw the collection)
      // takes the workspace out of the removal.
      if (!c.gone.contains(id)) continue;
      final own = c.userSpaceId;
      if (id == currentSpaceId && own != null && own != id) {
        if (!await switchSpace(own)) continue;
      }
      await removeSpace(id);
      if (!c.spaces.any((s) => s.id == id)) n++;
    }
    return n;
  }

  /// Refresh workspaces: rescans the server for collections (adds new ones,
  /// marks the ones no longer there), then syncs the open workspace. Sets
  /// [spacesResult].
  Future<void> refreshSpaces() async {
    final c = catalog;
    if (c == null || c.account == null || refreshingSpaces) return;
    refreshingSpaces = true;
    spacesResult = null;
    notifyListeners();
    try {
      final n = await c.refresh();
      final g = c.gone.length;
      spacesResult = c.lastListingPartial
          ? 'Could not read every collection; no workspace was marked'
          : n == 0 && g == 0
          ? 'Up to date'
          : ['Added $n', '$g no longer on the server'].join(', ');
      if (c.userSpaceIssue != null) {
        spacesResult = '$spacesResult; ${c.userSpaceIssue}';
      }
      final cur = c.current;
      if (connected && cur != null) await sync();
    } catch (e) {
      spacesResult = 'Could not refresh: $e';
    }
    refreshingSpaces = false;
    notifyListeners();
  }

  /// Signs out. Account Spaces stay here as local copies.
  Future<void> signOut() async {
    final c = catalog;
    if (c == null || c.account == null) return;
    c.signOut();
    inboxView.reset();
    final cur = c.current;
    source = cur == null ? const EmptyNoteSource() : c.sourceFor(cur);
    syncMessage = null;
    syncing = false;
    session.syncAgain = false;
    await load();
    syncScheduler.sourceChanged();
  }

  /// Whether the open Space belongs to the account (its notes sync).
  bool get currentOnServer => catalog?.currentInfo?.onServer ?? false;

  /// Renames Space [id] (default: the open one) without switching to it; on
  /// the server too for an account Space.
  /// Returns null when done, else why not.
  Future<String?> renameSpace(String name, {String? id}) async {
    final c = catalog;
    id ??= c?.current;
    if (c == null || id == null) return 'No workspaces here';
    final err = await c.renameSpace(id, name);
    if (err == null) notifyListeners();
    return err;
  }

  /// What the server holds for the open account Space (its name there and
  /// item count); throws when it cannot be read.
  Future<({String name, int items})> serverCollectionOfCurrent() {
    final c = catalog, id = catalog?.current;
    if (c == null || id == null) throw StateError('No workspace open');
    return c.serverCollection(id);
  }

  /// Deletes the open account Space's collection from the server for
  /// everyone, then removes the Space here. Null when done, else the reason
  /// (the Space stays untouched).
  Future<String?> deleteCurrentFromServer({
    required String confirmName,
    bool keepBackup = true,
  }) async {
    final c = catalog, id = catalog?.current;
    if (c == null || id == null || !currentOnServer) {
      return 'No account workspace';
    }
    final err = await c.deleteOnServer(
      id,
      confirmName: confirmName,
      keepBackup: keepBackup,
    );
    if (err != null) return err;
    await deleteSpace();
    return null;
  }

  /// What deleting the open Space would lose beyond this device's copy:
  /// notes with unsaved edits plus notes not yet synced to the server.
  Future<int> unsyncedInCurrent() async {
    final src = source;
    // An account workspace counts its dirty entries even while the client is
    // down (unsyncedCount reads 0 then); a local one has no server copy.
    final synced = src is! SpaceNoteSource
        ? 0
        : catalog?.currentInfo?.onServer == true
        ? await src.localChangeCount()
        : await src.unsyncedCount();
    return _drafts.keys.where(dirtyFor).length +
        _taskDrafts.keys.where(dirtyTaskFor).length +
        _eventDrafts.keys.where(dirtyEventFor).length +
        synced;
  }

  /// Deletes the open Space from this device only (server notes are never
  /// touched). The nearest remaining Space opens, or the first-run screen
  /// shows when none is left.
  Future<void> deleteSpace() async {
    final id = catalog?.current;
    if (id != null) await removeSpace(id);
  }

  /// Unsynced work [removeSpace] would lose for Space [id] (see
  /// [unsyncedInCurrent]; another Space has no open drafts).
  Future<int> unsyncedIn(String id) async {
    final c = catalog;
    if (c == null || !c.spaces.any((s) => s.id == id)) return 0;
    return id == c.current
        ? unsyncedInCurrent()
        : await c.sourceFor(id).localChangeCount();
  }

  /// How many items (notes, tasks, events) this device holds for Space [id].
  Future<int> localItemsIn(String id) async {
    final c = catalog;
    if (c == null || !c.spaces.any((s) => s.id == id)) return 0;
    final src = id == c.current ? source : c.sourceFor(id);
    return src is SpaceNoteSource ? await src.localItemCount() : 0;
  }

  /// Hides Space [id] from the rail, or shows it again. Hiding the open Space
  /// first switches to the user space (or the first visible one), so the UI is
  /// never on a hidden workspace. Returns the id switched to, or null.
  Future<String?> setSpaceHidden(String id, {required bool hidden}) async {
    final c = catalog;
    if (c == null || id == c.userSpaceId) return null;
    String? to;
    if (hidden && c.current == id) {
      to =
          c.userSpaceId ??
          c.spaces.where((s) => s.id != id && !s.hidden).firstOrNull?.id;
      if (to == null || !await switchSpace(to)) return null;
    }
    c.setHidden(id, hidden: hidden);
    notifyListeners();
    return to;
  }

  /// Removes Space [id] from this device only (server data is never
  /// touched; no request is made). Removing the open Space opens the
  /// nearest remaining one; removing another leaves the open Space alone.
  Future<void> removeSpace(String id, {bool discardDrafts = false}) async {
    final c = catalog;
    if (c == null || c.userSpaceId == id || !c.spaces.any((s) => s.id == id)) {
      return;
    }
    final isCurrent = c.current == id;
    // A server delete has already destroyed the data: there is nothing left
    // to save, and asking here could leave the removed Space mounted.
    if (discardDrafts && isCurrent) {
      _drafts.clear();
      _taskDrafts.clear();
      _eventDrafts.clear();
    }
    final viewsKey = id == SpaceCatalog.planningId
        ? _viewsKey
        : '$_viewsKey.$id';
    // Open the neighbour first so nothing writes to the doomed Space after.
    final next = isCurrent ? c.neighbourOf(id) : c.current;
    if (!isCurrent) {
      // The open Space stays as it is.
    } else if (next != null) {
      if (!await switchSpace(next)) return;
    } else {
      if (!await _settleDrafts(_allDraftUids())) return;
      _drafts.clear();
      _taskDrafts.clear();
      _eventDrafts.clear();
    }
    prefs?.remove(viewsKey);
    prefs?.remove('$viewsKey.migrated');
    _removeSpacePrefs(id);
    // Its scope and recents go with it.
    if (_scopes.remove(id) != null) {
      prefs?.write(_scopeKey, jsonEncode(_scopes));
    }
    if (_recents.remove(id) != null) {
      prefs?.write(_recentsKey, jsonEncode(_recents));
    }
    await c.remove(id);
    // A session mounted for the removed Space keeps a source whose storage is
    // dead: drop it with the Space, and drop any of its tabs from the open
    // strip (their workspace is gone).
    _sessions.remove(id);
    // A removal makes only the tabs of that workspace stale. A full prune
    // would also judge the open Space's tabs against stores that may never
    // have loaded, and save away its strip. With no neighbour the open Space
    // is reset below, so nothing at all should be written under its dead key
    // or under 'default'.
    if (_tabsLoaded && !(isCurrent && next == null)) {
      _pruneTabs(keep: (t) => !_tabWorkspaceGone(t));
    }
    if (isCurrent && next == null) {
      navHistory.clear();
      await _openCurrent();
    }
    notifyListeners();
  }

  /// Per-Space pref keys are `<base>.<id>`; the Home card keys carry a slug
  /// before the id and the project tab keys a uid after it.
  static const _spacePrefBases = [
    'davdart.tabs.v1',
    'davdart.seen.v1',
    'davdart.palette.items.v1',
    'davdart.activetab.v1',
    'davdart.folders.collapsed.v1',
    'davdart.home.focus.v1', // dropped feature, may linger
    'davdart.home.cal.open.v1',
    'davdart.home.kind.v1',
    'davdart.home.hidden.v1.board',
    'davdart.home.hidden.v1.tasks',
    'davdart.home.card.collapsed.v1.tasks',
    'davdart.home.card.collapsed.v1.events',
  ];

  /// Removes every pref saved for Space [id]. Matches exact keys, so a Space
  /// whose id merely starts with [id] and a dot keeps its own.
  void _removeSpacePrefs(String id) {
    final p = prefs;
    if (p == null) return;
    final lookalikes = [
      for (final o in catalog?.spaces ?? const <SpaceInfo>[])
        if (o.id != id && o.id.startsWith('$id.')) o.id,
    ];
    for (final k in p.keys.toList()) {
      if (!k.startsWith('davdart.')) continue;
      final exact = [for (final b in _spacePrefBases) '$b.$id'].contains(k);
      final projTab = 'davdart.proj.tab.v1.$id.';
      final isProjTab =
          k.startsWith(projTab) &&
          !lookalikes.any((o) => k.startsWith('davdart.proj.tab.v1.$o.'));
      final calScale = 'davdart.cal.scale.v1.$id.';
      final isCalScale =
          k.startsWith(calScale) &&
          !lookalikes.any((o) => k.startsWith('davdart.cal.scale.v1.$o.'));
      if (exact || isProjTab || isCalScale) p.remove(k);
    }
  }

  /// Notes, tasks and events whose title or text contain [q]
  /// (case-insensitive), in the open Space only, or in every Space with
  /// [allSpaces] (tm 2026-11-25: Search is per Space for now). With
  /// [scopeUid] the open Space's matches are narrowed to that folder's
  /// subtree: notes inside it, tasks and events whose folder chain leads into
  /// it (loose ones are left out). Task hits have [SpaceHit.task] set, event
  /// hits [SpaceHit.event].
  Future<List<SpaceHit>> searchAllSpaces(
    String q, {
    bool allSpaces = false,
    String? scopeUid,
  }) async {
    final needle = q.trim().toLowerCase();
    final c = catalog;
    if (needle.isEmpty || c == null) return const [];
    final hits = <SpaceHit>[];
    final cur = c.current; // snapshot: the user may switch while we search
    final curNotes = List.of(notes);
    final curTasks = List.of(tasks);
    final curEvents = List.of(events);
    final scoped = scopeUid == null
        ? null
        : {for (final n in tree.descendants(scopeUid)) n.uid};
    for (final sp in List.of(c.spaces)) {
      if (!allSpaces && sp.id != cur) continue;
      List<Note> list = const [];
      List<Task> taskList = const [];
      List<Event> eventList = const [];
      if (sp.id == cur) {
        list = curNotes;
        taskList = curTasks;
        eventList = curEvents;
      } else {
        final other = c.sourceFor(sp.id);
        try {
          list = await other.load();
        } catch (_) {
          // one unreadable Space should not hide the others
        }
        try {
          taskList = await other.loadTasks();
        } catch (_) {
          // an unreadable task store never hides notes
        }
        try {
          eventList = await other.loadEvents();
        } catch (_) {
          // nor does an unreadable event store
        }
      }
      for (final n in list) {
        if (isViewNote(n) || isThreadNote(n) || isUpdate(n)) continue;
        if (sp.id == cur && scoped != null && !scoped.contains(n.uid)) {
          continue;
        }
        if (matchesSearch(
          needle,
          title: n.summary,
          description: n.description,
        )) {
          hits.add(SpaceHit(sp, n));
        }
      }
      for (final t in taskList) {
        if (sp.id == cur && scopeUid != null && !taskIsUnder(t, scopeUid)) {
          continue;
        }
        if (matchesSearch(
          needle,
          title: t.summary,
          description: t.description,
        )) {
          hits.add(SpaceHit.forTask(sp, t));
        }
      }
      for (final e in eventList) {
        if (sp.id == cur && scopeUid != null && !eventIsUnder(e, scopeUid)) {
          continue;
        }
        if (matchesSearch(
          needle,
          title: e.summary,
          description: e.description,
          location: e.location,
        )) {
          hits.add(SpaceHit.forEvent(sp, e));
        }
      }
    }
    return hits;
  }

  /// Opens a search hit: switches to its Space and selects the note.
  Future<void> openHit(SpaceHit h, {OpenMode? mode}) async {
    await openItemIn(h.space.id, h.note.uid, mode: mode);
  }

  /// Opens item [uid] of workspace [workspaceId]. An item of another workspace
  /// switches to that workspace first (the strip, the rail and the chip change
  /// with it) and opens as a tab in ITS strip: a page is never added to the
  /// strip of a workspace that does not own it. [mode] only applies inside the
  /// open workspace; across workspaces the item always opens as a tab.
  /// False when nothing opened.
  Future<bool> openItemIn(
    String workspaceId,
    String uid, {
    OpenMode? mode,
  }) async {
    if (catalog?.spaces.any((s) => s.id == workspaceId) != true) return false;
    final sameSpace = workspaceId == currentSpaceId;
    if (!sameSpace && !await switchSpace(workspaceId)) return false;
    if (_isTask(uid) && tasks.any((t) => t.uid == uid)) selectedTaskUid = uid;
    return openNote(uid, mode: sameSpace ? mode : OpenMode.main);
  }

  /// Where the old local saved views (and the done-marker of their one-time
  /// move into notes) are kept.
  final KeyValueStorage? prefs;
  static const _viewsKey = 'davdart.views.v1';

  /// The saved views of the open Space, read from its `kind-view` notes.
  List<SavedView> get savedViews => session.savedViews;

  String get _viewsKeyNow {
    final id = catalog?.current;
    return id == null || id == SpaceCatalog.planningId
        ? _viewsKey
        : '$_viewsKey.$id';
  }

  /// Moves the views of the old prefs key into notes (see
  /// [WorkspaceSession.migrateViews]).
  Future<void> _migrateViews(EditableNoteSource src) => session.migrateViews(
    src,
    prefs: () => prefs,
    viewsKey: () => _viewsKeyNow,
  );

  /// Backs the sidebar search box so applying a saved view shows its text.
  final searchController = TextEditingController();

  /// How the Inbox page was left; kept while the app runs, cleared on
  /// sign-out and disconnect.
  final InboxView inboxView = InboxView();

  /// Backs the Board's own search box (see [boardQuery]).
  final boardSearchController = TextEditingController();

  @override
  void dispose() {
    _disposed = true;
    // A pending autosave is dropped, not flushed: a save finishing after
    // this would notify a disposed notifier. The shell flushes on pause and
    // on leaving an item, so nothing normally waits here.
    for (final t in _autosaveTimers.values) {
      t.cancel();
    }
    syncScheduler.dispose();
    _agents?.dispose();
    nav.dispose();
    searchController.dispose();
    boardSearchController.dispose();
    session.removeListener(notifyListeners);
    session.dispose();
    super.dispose();
  }

  bool get hasFilter =>
      query.trim().isNotEmpty || tag != null || scopeUid != null;

  SavedView _current(String name, {String uid = ''}) => SavedView(
    name,
    view,
    query.trim(),
    [?tag],
    folderUid: scopeUid,
    uid: uid,
  );

  SavedView? _viewNamed(String name) {
    for (final v in savedViews) {
      if (v.name == name) return v;
    }
    return null;
  }

  /// Whether a view other than [except] already has this name (ignoring
  /// case and surrounding spaces).
  bool _viewNameTaken(String name, {String? except}) {
    final n = name.trim().toLowerCase();
    return savedViews.any(
      (v) => v.uid != except && v.name.trim().toLowerCase() == n,
    );
  }

  /// Saves the current view, search, tag and folder under a new [name].
  /// Returns null when done, else why not (an existing view's name is
  /// refused: use [updateView] to re-save it).
  Future<String?> saveView(String name) async {
    final n = name.trim();
    if (n.isEmpty) return 'Give the view a name';
    if (_viewNameTaken(n)) return 'A view with that name exists';
    if (!_canEditViews()) return 'This source is read-only';
    final uid = newUid(prefix: 'davdart-view');
    await _save(_current(n, uid: uid).toNote());
    return error;
  }

  /// Re-saves the current state into [v] (name unchanged).
  Future<void> updateView(SavedView v) async {
    if (!_canEditViews()) return;
    final note = _viewNotes[v.uid];
    if (note == null) return;
    await _save(_current(v.name, uid: v.uid).toSpec().writeTo(note.copyWith()));
  }

  /// Renames [v]. Returns null when done, else why not.
  Future<String?> renameView(SavedView v, String name) async {
    final n = name.trim();
    if (n.isEmpty) return 'Give the view a name';
    if (n == v.name) return null;
    if (_viewNameTaken(n, except: v.uid)) return 'A view with that name exists';
    if (!_canEditViews()) return 'This source is read-only';
    final note = _viewNotes[v.uid];
    if (note == null) return 'View not found';
    final spec = SavedView.fromNote(note)!.toSpec();
    final renamed = SavedViewSpec(
      uid: spec.uid,
      name: n,
      mode: spec.mode,
      search: spec.search,
      tags: spec.tags,
      folderUid: spec.folderUid,
    );
    await _save(renamed.writeTo(note.copyWith()));
    return error;
  }

  Map<String, Note> get _viewNotes => session.viewNotes;

  // Saved views are notes, so they are off in a Space with no VJOURNAL.
  bool _canEditViews() {
    if (editable) return true;
    error = 'Save failed: this source is read-only';
    notifyListeners();
    return false;
  }

  /// Shows what [v] saved, including its folder (if it still exists).
  void applyView(SavedView v) {
    view = v.view;
    query = v.query;
    searchController.text = v.query;
    tag = v.tags.cast<String?>().firstWhere(
      (t) => notes.any((n) => n.categories.contains(t)),
      orElse: () => null,
    );
    scopeUid = v.folderUid != null && tree.find(v.folderUid!) != null
        ? v.folderUid
        : null;
    if (v.uid.isNotEmpty) {
      final t = _owned(DocTab.view(v.uid));
      _pushHistory(t);
      _tabs.add(t);
      session.activePage = t;
      _saveTabs();
    }
    notifyListeners();
  }

  Future<void> deleteView(String name) async {
    final v = _viewNamed(name);
    if (v == null || !_canEditViews()) return;
    await _edit((src) => src.delete(v.uid));
  }

  // ---- Comments (build step 3: the Comments section on item pages) --------
  // Kept apart from the rest of the state: the thread notes come in through
  // [_setNotes] (one call), everything else is here.

  /// Who the comments written here are by (`tm` unless configured).
  String actorName = 'tm';

  List<Note> get _threadNotes => session.threadNotes;

  /// Comments on item [uid] (a note, task, event or project), oldest first.
  /// With [spaceId] they are read from that Space's snapshot (the Inbox page's
  /// preview of an item of another Space).
  List<Comment> commentsFor(String uid, {String? spaceId}) {
    final out = [
      for (final n
          in spaceId == null
              ? _threadNotes.where(isCommentNote)
              : _others[spaceId]?.comments ?? const <Note>[])
        Comment.fromNote(n),
    ].where((c) => c.targetUid == uid).toList();
    out.sort((a, b) {
      final c = (a.created ?? DateTime.utc(1970)).compareTo(
        b.created ?? DateTime.utc(1970),
      );
      return c != 0 ? c : a.uid.compareTo(b.uid);
    });
    return out;
  }

  /// True when [c] was written by the current actor (only those can be
  /// edited or deleted here).
  bool isOwnComment(Comment c) => c.author == (cleanName(actorName) ?? 'tm');

  /// Unsent comment text per target item, kept while the app runs so leaving
  /// the item (or its tab) does not throw away a half-written comment. It is
  /// not saved to storage.
  Map<String, String> get _commentDrafts => session.commentDrafts;

  String commentDraft(String uid) => _commentDrafts[uid] ?? '';

  void setCommentDraft(String uid, String text) {
    if (text.trim().isEmpty) {
      _commentDrafts.remove(uid);
    } else {
      _commentDrafts[uid] = text;
    }
  }

  /// Names an `@mention` can complete to: tm, claude, cod and every comment
  /// author seen so far.
  List<String> get mentionNames => {
    'tm',
    'claude',
    'cod',
    for (final n in _threadNotes)
      if (isCommentNote(n)) ?cleanName(Comment.fromNote(n).author),
  }.toList()..sort();

  String _titleOf(String uid) =>
      tree.find(uid)?.note.summary ??
      taskById(uid)?.summary ??
      _eventById(uid)?.summary ??
      uid;

  /// Adds a comment by [actorName] on [targetUid]; `@names` in it notify the
  /// recipients (one inbox item each, the author too when named). False if nothing was
  /// written. With [spaceId] the comment goes to that Space (not the open one)
  /// through its own source.
  Future<bool> addComment(
    String targetUid,
    String body, {
    String? spaceId,
  }) async {
    if (spaceId != null) return _addCommentInOther(spaceId, targetUid, body);
    final text = body.trim();
    if (text.isEmpty || !editable) return false;
    final who = cleanName(actorName) ?? 'tm';
    final now = DateTime.now().toUtc();
    final to = [for (final m in mentionsIn(text)) m];
    final uid = newUid();
    error = null;
    await _edit((src) async {
      await src.save(
        buildCommentNote(
          uid: uid,
          targetUid: targetUid,
          // Events live in another collection: point at them with the
          // target property instead of RELATED-TO.
          asParent: _eventById(targetUid) == null,
          author: who,
          authorKind: 'human',
          body: text,
          mentions: to,
          now: now,
        ),
      );
      await _notifyMentions(src, to, who, targetUid, uid, text);
    });
    return error == null;
  }

  Future<void> _notifyMentions(
    EditableNoteSource src,
    List<String> to,
    String who,
    String targetUid,
    String commentUid,
    String body,
  ) async {
    for (final r in to) {
      await src.save(
        buildInboxNote(
          uid: newUid(),
          title: '@$who mentioned you on "${_titleOf(targetUid)}"',
          body: body,
          recipient: r,
          from: who,
          reason: InboxReason.mention,
          targetUid: targetUid,
          commentUid: commentUid,
          now: DateTime.now().toUtc(),
        ),
      );
    }
  }

  Note? _commentNote(String id) {
    for (final n in _threadNotes) {
      if (n.uid == id && isCommentNote(n)) return n;
    }
    return null;
  }

  /// Changes the text of own comment [id]; names new in it are notified.
  Future<bool> editComment(String id, String body) async {
    final base = _commentNote(id);
    final text = body.trim();
    if (base == null || text.isEmpty || !editable) return false;
    final old = Comment.fromNote(base);
    if (!isOwnComment(old)) return false;
    if (text == old.body) return true;
    final all = {...old.mentions, for (final m in mentionsIn(text)) m}.toList();
    final fresh = [
      for (final m in all)
        if (!old.mentions.contains(m)) m,
    ];
    final now = DateTime.now().toUtc();
    // Start from the stored note so its etag, href and any properties
    // other writers added survive; only the text and mentions change.
    final edit = base.copyWith(description: text, lastModified: now);
    setExtraValues(edit.extraLines, commentMentionProperty, all);
    error = null;
    await _edit((src) async {
      await src.save(edit);
      await _notifyMentions(src, fresh, old.author, old.targetUid, id, text);
    });
    return error == null;
  }

  /// Deletes own comment [id]; open inbox items pointing at it are closed.
  Future<bool> deleteComment(String id) async {
    final base = _commentNote(id);
    if (base == null || !editable) return false;
    if (!isOwnComment(Comment.fromNote(base))) return false;
    error = null;
    await _edit((src) async {
      for (final n in _threadNotes) {
        if (isInboxNote(n) &&
            n.status?.toUpperCase() != 'FINAL' &&
            InboxItem.fromNote(n).commentUid == id) {
          await src.save(
            n.copyWith(status: 'FINAL', lastModified: DateTime.now().toUtc()),
          );
        }
      }
      await src.delete(id);
    });
    return error == null;
  }

  // ---- Activity ------------------------------------------------------------

  String? _revertOf;

  ActivityStamper get _stamper =>
      ActivityStamper(actor: () => meName, revertOf: () => _revertOf);

  final _trailCache = <String, (int, List<ActivityEntry>)>{};

  /// The item's own trail (newest first): what the app, the CLI and agents
  /// changed on it, read from the item itself. Only that item's lines are
  /// parsed, and only when they changed since the last call.
  List<ActivityEntry> activityFor(String uid, {int limit = 20}) {
    final item = findItem(uid);
    if (item == null) return const [];
    final lines = _extraLines(item);
    final sig = Object.hashAll([
      for (final l in lines)
        if (l.startsWith(activityProperty)) l,
    ]);
    final hit = _trailCache[uid];
    final es = hit != null && hit.$1 == sig
        ? hit.$2
        : (_trailCache[uid] = (
            sig,
            activityFeed([item], limit: activityTrailCap),
          )).$2;
    return es.take(limit).toList();
  }

  /// A project's feed: its own trail and everything under it, merged and
  /// newest first, at most [limit]. One pass over the items; call it only
  /// while the section is open.
  List<ActivityEntry> activityUnder(String uid, {int limit = 30}) {
    final kids = <String, List<String>>{};
    void add(String? parent, String child) {
      if (parent != null) (kids[parent] ??= []).add(child);
    }

    for (final n in notes) {
      add(n.parentUid, n.uid);
    }
    for (final t in tasks) {
      add(t.parentUid, t.uid);
    }
    for (final e in events) {
      add(e.parentUid, e.uid);
    }
    final uids = <String>{};
    final todo = [uid];
    while (todo.isNotEmpty) {
      final id = todo.removeLast();
      if (uids.add(id)) todo.addAll(kids[id] ?? const []);
    }
    return _withUpdates(
      activityFeed([...notes, ...tasks, ...events], uids: uids, limit: limit),
      uids.contains,
      limit,
    );
  }

  /// [feed] with a "posted an update" entry per status update whose project
  /// [keep]s, newest first, at most [limit]. The entry names the project, so
  /// a press opens it.
  List<ActivityEntry> _withUpdates(
    List<ActivityEntry> feed,
    bool Function(String parent) keep,
    int limit,
  ) {
    final extra = [
      for (final n in updateNotes)
        if (n.parentUid != null && keep(n.parentUid!))
          ActivityEntry(
            id: 'update-${n.uid}',
            time: n.created ?? n.dtstamp,
            actor: updateAuthor(n),
            actorKind: creatorKindOf(n.extraLines) ?? 'human',
            uid: n.parentUid!,
            itemKind: 'note',
            title: tree.find(n.parentUid!)?.note.summary ?? '',
            action: 'bulk',
            detail: 'posted an update: ${healthLabel(healthOf(n))}',
          ),
    ];
    if (extra.isEmpty) return feed;
    return ([
      ...feed,
      ...extra,
    ]..sort((a, b) => b.time.compareTo(a.time))).take(limit).toList();
  }

  /// Undoes activity entry [id]: puts back the old value of the fields it
  /// changed. When an item has changed since (a field no longer holds the
  /// value the entry set) nothing is written and the result carries the
  /// conflict; call again with [force] to override. Null when the entry or
  /// item is gone, or the entry cannot be reverted.
  Future<RevertResult?> revertActivity(
    ActivityEntry entry, {
    bool force = false,
  }) async {
    if (!entry.revertable || !editable) return null;
    final uid = entry.uid;
    final Object? raw =
        _taskById(uid) ?? _eventById(uid) ?? tree.find(uid)?.note;
    if (raw == null) return null;
    final now = activityItemData(raw);
    final conflict = [
      for (final c in entry.changes)
        if (activityFieldValue(now, c.field) != c.newValue)
          ActivityChange(c.field, activityFieldValue(now, c.field), c.newValue),
    ];
    if (conflict.isNotEmpty && !force) {
      return RevertResult(entry: entry, reverted: false, conflict: conflict);
    }
    final parent = entry.changes.where((c) => c.field == 'parent').firstOrNull;
    if (parent != null &&
        parent.oldValue != null &&
        !(raw is Task
            ? canMoveTask(uid, parent.oldValue)
            : raw is Note
            ? tree.canMove(uid, parent.oldValue)
            : true)) {
      reportNotSaved('the move is no longer possible');
      return RevertResult(entry: entry, reverted: false);
    }
    final Object copy = switch (raw) {
      Task t => t.copyWith(),
      Event e => e.copyWith(),
      _ => (raw as Note).copyWith(),
    };
    try {
      for (final c in entry.changes) {
        restoreActivityField(copy, c.field, c.oldValue);
      }
    } on ItemServiceException catch (e) {
      reportNotSaved(e.message);
      return RevertResult(entry: entry, reverted: false);
    }
    _revertOf = entry.id;
    try {
      final bool ok;
      if (copy is Task) {
        ok = await _taskEdit((src) => src.saveTask(copy));
      } else if (copy is Event) {
        ok = await _eventEdit((src) => src.saveEvent(copy));
      } else {
        error = null;
        await _edit((src) => src.save(copy as Note));
        ok = error == null;
      }
      final asg = entry.changes.where((x) => x.field == 'assignee').firstOrNull;
      if (ok && asg != null) {
        // Same inbox sync as a normal assignment.
        await _syncAssignInbox(
          uid,
          _titleOf(uid),
          assigneeOf(_extraLines(raw)),
          asg.oldValue,
        );
      }
      return RevertResult(entry: entry, reverted: ok, conflict: conflict);
    } finally {
      _revertOf = null;
    }
  }

  // ---- end Comments --------------------------------------------------------

  List<Note> get notes => session.notes;
  set notes(List<Note> v) => session.notes = v;
  NoteTree get tree => session.tree;
  set tree(NoteTree v) => session.tree = v;

  void _setNotes(List<Note> loaded) {
    session.applyNotes(loaded);
    _dropCaches(); // pruning below reads the index
    if (scopeUid != null && tree.find(scopeUid!) == null) scopeUid = null;
    // A panel section this Space cannot hold (a deleted project layer, a
    // reload) falls back to one it can.
    section = resolveSection(section);
    if (_tabsLoaded) _pruneTabs();
    _pruneSelection();
    if (peekUid != null && findItem(peekUid!) == null) peekUid = null;
    if (peekUid == null) peekCollapsed = false;
    _drafts.removeWhere((u, d) => !d.dirty && tree.find(u) == null);
  }

  // ======================================================================
  // INBOX (build step 4). Inbox items are VJOURNAL notes tagged `kind-inbox`
  // (see lib/src/inbox.dart). The app keeps its Space's notes in a local
  // store with its own sync, not behind an `ItemService` (that needs a
  // CalDavClient), so these methods read and write the same notes through
  // the note source and use the core builders and `InboxItem`, which keeps
  // the records identical to what the CLI and MCP write. Everything for the
  // inbox lives in this block (plus one stash in [_setNotes]).
  // ======================================================================

  /// The acting person: whose inbox the UI shows and who captures.
  static const defaultActor = 'tm';

  /// The inbox recipient of this app is the user's own name ([meName]), so
  /// assignments, mentions and capture can never address different people.
  String get inboxActor => meName;

  Map<String, Note> get _inboxNotes => session.inboxNotes;

  /// Open items for [inboxActor] in every Space (the open one and the others
  /// loaded as [SpaceSnapshot]s), newest first. Home's inbox is personal, so
  /// it is not limited to the Space in view; [inboxSpaceName] says where an
  /// item is.
  List<InboxItem> get inboxOpen =>
      [
        for (final n in [
          ..._inboxNotes.values,
          for (final s in _others.values) ...s.inbox.values,
        ])
          if (InboxItem.fromNote(n) case final i
              when !i.closed && i.recipient == inboxActor)
            i,
      ]..sort(
        (a, b) =>
            (b.created ?? DateTime(0)).compareTo(a.created ?? DateTime(0)),
      );

  /// Closed items for [inboxActor] in every Space, newest first (the Inbox
  /// page's Show closed).
  List<InboxItem> get inboxClosed =>
      [
        for (final n in [
          ..._inboxNotes.values,
          for (final s in _others.values) ...s.inbox.values,
        ])
          if (InboxItem.fromNote(n) case final i
              when i.closed && i.recipient == inboxActor)
            i,
      ]..sort(
        (a, b) =>
            (b.modified ?? DateTime(0)).compareTo(a.modified ?? DateTime(0)),
      );

  /// The count the rail badge shows.
  int get inboxCount => inboxOpen.length;

  /// The id of the Space item [uid] is in; null when it is unknown.
  String? inboxSpaceId(String uid) {
    final home = _inboxHome(uid);
    return home == null ? null : home.spaceId ?? currentSpaceId;
  }

  /// The name of the Space [item] is in, for its label; null when there is
  /// only one Space (the label would say nothing) or it is unknown.
  String? inboxSpaceName(InboxItem item) {
    if (!hasManySpaces) return null;
    final id = inboxSpaceId(item.uid);
    return id == null ? null : spaceName(id);
  }

  /// Whether [item] can be changed: an item of another Space is written
  /// through that Space's own source.
  bool inboxItemEditable(InboxItem item) {
    final home = _inboxHome(item.uid);
    return home != null && spaceWritable(home.spaceId);
  }

  /// Whether [item] is in the open Space (not another one).
  bool inboxInOpenSpace(InboxItem item) =>
      _inboxHome(item.uid)?.spaceId == null;

  /// True when [item]'s target (an item of its own Space) is still there.
  bool inboxHasTarget(InboxItem item) {
    final target = item.targetUid;
    if (target == null) return false;
    final id = _inboxHome(item.uid)?.spaceId;
    return id == null ? findItem(target) != null : _others[id]!.has(target);
  }

  /// Switches to the Space [item] is in (when another is open) so a step that
  /// works on the open Space (filing it as a task or note) lands there. False
  /// when it stayed put because the user kept editing unsaved changes.
  Future<bool> enterInboxSpace(InboxItem item) async {
    final id = _inboxHome(item.uid)?.spaceId;
    if (id == null) return true;
    return switchSpace(id);
  }

  /// Whether the Space can take inbox writes.
  bool get inboxEditable => source is EditableNoteSource && supportsNotes;

  static DateTime _utcNow() => DateTime.now().toUtc();

  static Note _withInboxProject(Note n, String? projectUid) {
    setExtraValues(n.extraLines, inboxProjectProperty, [projectUid]);
    return n;
  }

  /// The project folder in scope (or the one a scoped folder sits in), if any.
  String? get scopedProjectUid {
    final s = scopeUid;
    if (s == null) return null;
    if (projectIndex.isProject(s)) return s;
    return projectIndex.projectOf(s)?.uid;
  }

  /// The project [item] is filed under, or null (none, or no longer a
  /// project).
  Note? inboxProjectOf(InboxItem item) {
    final p = item.projectUid;
    if (p == null) return null;
    final other = _others[_inboxHome(item.uid)?.spaceId];
    if (other != null) {
      if (!other.projectIndex.isProject(p)) return null;
      return other.notes.where((n) => n.uid == p).firstOrNull;
    }
    if (!projectIndex.isProject(p)) return null;
    return tree.find(p)?.note;
  }

  /// Files item [uid] under project [projectUid], or takes it out of any
  /// project when that is null. False when it did not go through.
  Future<bool> setInboxProject(String uid, String? projectUid) async {
    final n = _inboxNotes[uid];
    if (n == null || !inboxEditable) return false;
    if (projectUid != null && !projectIndex.isProject(projectUid)) {
      return false;
    }
    error = null;
    await _save(
      _withInboxProject(n.copyWith(lastModified: _utcNow()), projectUid),
    );
    return error == null;
  }

  /// Captures [title] as an item for [inboxActor] (reason captured), filed
  /// under [projectUid], or by default the project in scope. A leading
  /// `@name ` addresses the text to [name] instead (see [sendInboxRequest]);
  /// `@me` and the user's own name are a plain capture of the text after
  /// them. True when it was written; false (with [error] set when a write
  /// failed) when nothing was, so the caller keeps what the user typed.
  Future<bool> captureInbox(
    String title, {
    String body = '',
    String? projectUid,
  }) async {
    final req = parseCapture(title);
    final toMe = req.to == 'me' || req.to == inboxActor;
    if (req.to != null && !toMe) {
      return sendInboxRequest(req.to!, req.text);
    }
    final t = req.to == null ? title.trim() : req.text;
    if (t.isEmpty) return false;
    if (!inboxEditable) {
      error = 'This workspace cannot take inbox items.';
      notifyListeners();
      return false;
    }
    final project = projectUid ?? scopedProjectUid;
    error = null;
    await _save(
      buildInboxNote(
        uid: newUid(),
        title: t,
        body: body,
        recipient: inboxActor,
        from: inboxActor,
        reason: InboxReason.captured,
        projectUid: project,
        now: DateTime.now().toUtc(),
      ),
    );
    return error == null;
  }

  /// Files [text] as an instruction for [recipient] (an agent or person): an
  /// inbox item from me, reason notify (a request: no target, which the CLI
  /// and MCP read as a standing instruction). It goes to the user's own Space
  /// whichever Space is open, so nobody has to navigate first. False when it
  /// could not be written (the reason is [error]).
  Future<bool> sendInboxRequest(String recipient, String text) async {
    final to = cleanName(recipient);
    final t = text.trim();
    if (to == null || t.isEmpty) return false;
    final c = catalog;
    final home = c?.userSpaceId;
    final note = buildInboxNote(
      uid: newUid(),
      title: t,
      body: '',
      recipient: to,
      from: inboxActor,
      reason: InboxReason.notify,
      now: DateTime.now().toUtc(),
    );
    if (c == null || home == null || home == c.current) {
      if (!inboxEditable) {
        error = 'This workspace cannot take inbox items.';
        notifyListeners();
        return false;
      }
      return _saveInboxNote(null, note);
    }
    if (c.spaces.where((s) => s.id == home).firstOrNull?.notes != true) {
      error = 'Your own workspace takes no notes, so it cannot hold requests.';
      notifyListeners();
      return false;
    }
    return _saveInboxNote(home, note);
  }

  /// Names a capture's leading `@` can complete to: people and agents known
  /// from comments and the agents roster, without me.
  List<String> get captureRecipients =>
      {...mentionNames, ...agentNames}.where((n) => n != inboxActor).toList()
        ..sort();

  /// Changes a captured item's title and text (before it is filed).
  Future<bool> editInboxItem(String uid, String title, String body) async {
    final home = _inboxHome(uid);
    final t = title.trim();
    if (home == null || t.isEmpty) return false;
    if (home.spaceId == null && !inboxEditable) return false;
    if (InboxItem.fromNote(home.note).reason != InboxReason.captured) {
      return false;
    }
    return _changeInboxNote(
      home.spaceId,
      home.note,
      (n) => n.copyWith(
        summary: t,
        description: body.trim(),
        lastModified: DateTime.now().toUtc(),
      ),
    );
  }

  /// Closes or reopens item [uid], in whichever Space it is: an item of
  /// another Space is written there without opening it.
  Future<void> _setInboxClosed(String uid, bool closed) async {
    final home = _inboxHome(uid);
    if (home == null || !spaceWritable(home.spaceId)) return;
    await _changeInboxNote(
      home.spaceId,
      home.note,
      (n) => n.copyWith(
        status: closed ? 'FINAL' : 'DRAFT',
        lastModified: DateTime.now().toUtc(),
      ),
    );
  }

  /// Deletes inbox item [uid] for good, in whichever Space it is. An item of
  /// another Space is read again from its own source first, and one that is
  /// already gone there counts as deleted. False when it is unknown or the
  /// write failed.
  Future<bool> deleteInboxItem(String uid) async {
    final home = _inboxHome(uid);
    if (home == null || !spaceWritable(home.spaceId)) return false;
    error = null;
    if (home.spaceId == null) {
      await _edit((src) => src.delete(uid));
      return error == null;
    }
    return _writeInOther(home.spaceId!, (src) async {
      final there = (await src.load()).where((n) => n.uid == uid);
      if (there.isNotEmpty) await src.delete(uid);
    });
  }

  /// Closes an item (kept for [inboxKeepDays] days, then purged by the core).
  Future<void> closeInboxItem(String uid) => _setInboxClosed(uid, true);

  Future<void> reopenInboxItem(String uid) => _setInboxClosed(uid, false);

  /// Archive: a captured item put away without filing; the same close.
  Future<void> archiveInboxItem(String uid) => closeInboxItem(uid);

  /// Files a captured item as a note titled like it, then closes it.
  Future<void> fileInboxAsNote(String uid) async {
    final n = _inboxHome(uid)?.note;
    if (n == null) return;
    if (_filing.contains(uid)) return;
    _filing.add(uid);
    try {
      error = null;
      if (!await enterInboxSpace(InboxItem.fromNote(n))) return;
      await addNote(n.summary, personal: true);
      if (error == null) await closeInboxItem(uid);
    } finally {
      _filing.remove(uid);
    }
  }

  /// Items being filed right now: a second press does nothing.
  Set<String> get _filing => session.filing;

  /// Files a captured item as a loose task (no dialog), then closes it. The
  /// Inbox page goes through the New task dialog instead and calls
  /// [closeInboxItem] when the task is made.
  Future<void> fileInboxAsTask(String uid) async {
    final n = _inboxHome(uid)?.note;
    if (n == null) return;
    if (!await enterInboxSpace(InboxItem.fromNote(n))) return;
    final made = await addTask(n.summary, personal: true);
    if (made != null) await closeInboxItem(uid);
  }

  /// Opens what an item points to (its target item); false when it has none
  /// or the target is gone.
  Future<bool> openInboxTarget(InboxItem item, {OpenMode? mode}) async {
    final target = item.targetUid;
    if (target == null || !inboxHasTarget(item)) return false;
    final id = _inboxHome(item.uid)?.spaceId;
    // An item of another Space opens in that Space (it is switched to, like
    // a search hit).
    return id == null ? openNote(target, mode: mode) : openItemIn(id, target);
  }

  /// Opens what [item] points to where it lives: switches to its Space, goes
  /// to the view of its kind (inside its project when it has one: the
  /// project's Board, Calendar or Notes; else the Space's Tasks, Calendar or
  /// Notes page) and shows it in the peek, like a click on a board card. On
  /// a phone it opens the item full screen. False when it opened nothing.
  Future<bool> openInboxTargetInContext(InboxItem item) async {
    final target = item.targetUid;
    if (target == null || !inboxHasTarget(item)) return false;
    final id = _inboxHome(item.uid)?.spaceId;
    // Settle an unsaved edit in the peek first: answering "keep editing"
    // leaves everything where it was.
    if (!await _settleDrafts([?peekUid])) return false;
    if (id != null) {
      if (catalog?.spaces.any((s) => s.id == id) != true) return false;
      if (!await switchSpace(id)) return false;
    }
    // Already open as a main tab: show that tab, no view change.
    if (_tabs.contains(_tabOf(target))) {
      select(target);
      return true;
    }
    final isTask = _isTask(target);
    final isEvent = _isEvent(target);
    // The view is where the item shows up: a note with a board status is a
    // Board card (like a task), only a note without one is in Notes alone
    // (the same test as [homeItemsIn]).
    final noteNode = tree.find(target)?.note;
    final onBoard = isTask || (noteNode != null && isCard(noteNode));
    final project = projectIndex.projectOf(target)?.uid;
    if (!narrow) {
      if (project != null) {
        openProjectTab(project);
        setProjectTab(
          project,
          isTask
              ? ProjectTab.tasks
              : onBoard
              ? ProjectTab.board
              : isEvent
              ? ProjectTab.calendar
              : ProjectTab.notes,
        );
      } else {
        // Loose: a task is on the Tasks page, a board note on the Space's
        // Board (its Overview, or Home in the user Space).
        showWorkspacePage(
          isTask
              ? WorkspacePage.tasks
              : onBoard
              ? WorkspacePage.overview
              : isEvent
              ? WorkspacePage.calendar
              : WorkspacePage.notes,
        );
      }
    }
    if (isTask && tasks.any((t) => t.uid == target)) selectedTaskUid = target;
    return openNote(target, mode: OpenMode.peek);
  }

  // ====================== end of INBOX block ============================

  /// Notes with this tag are folders: containers that may carry text (for
  /// example instructions for an agent). The `kind-` prefix is hidden from
  /// the tag list, like `status-`.
  static const folderTag = 'kind-folder';
  static bool isFolder(Note n) => isFolderNote(n);

  /// The folder whose notes Board and List show; null means the whole Space.
  String? get scopeUid => session.scopeUid;
  set scopeUid(String? v) => session.scopeUid = v;
  Note? get scope => scopeUid == null ? null : tree.find(scopeUid!)?.note;

  // --- The notes scope and views ---

  /// True for a note inside the Space's Projects container (a project, a
  /// folder or note in one) and for the container itself.
  bool inProjectsLayer(String uid) => projectIndex.inProjectsLayer(uid);

  // --- Personal layer ---
  //
  // Personal is the individual's own bucket: a folder tagged `kind-personal`
  // (created lazily) plus anything outside the Projects container. The
  // Personal sections (Notes, Tasks, Calendar) read only this layer; the
  // project scope belongs to project pages and does not narrow them.

  /// The whole-Space tree's top rows. A legacy Personal container is an
  /// ordinary folder here.
  List<NoteNode> get spaceTreeRoots => tree.roots;

  /// Open personal tasks (outside the projects layer), in task order.
  List<Task> personalOpenTasks([DateTime? now]) {
    final n = now ?? DateTime.now();
    return [
      for (final t in tasks)
        if (!t.isClosed && !inProjectsLayer(t.uid) && isMine(t)) t,
    ]..sort((a, b) => compareTasks(a, b, n));
  }

  /// The notes a page lists in [scopeUid]: its subtree in a project scope,
  /// and the Space's own (loose) notes in Personal scope. Folders are not
  /// notes here; the tree shows those.
  List<Note> get notesInScope {
    final scope = scopeUid;
    if (scope != null) {
      return [
        for (final n in tree.descendants(scope))
          if (!isFolderNote(n)) n,
      ];
    }
    return [
      for (final n in notes)
        if (!isFolderNote(n) && !inProjectsLayer(n.uid)) n,
    ];
  }

  /// Shows only what is inside folder [uid] (null: the whole Space). The
  /// scope is kept per Space, and a project opened this way is remembered as
  /// a recent one.
  void openFolder(String? uid) {
    if (uid != null && projectIndex.isProject(uid)) {
      // A project is its tab: panel and tab always agree.
      openProjectTab(uid);
      bulk.clear();
      return;
    }
    // A folder inside a project belongs to that project's tab.
    final owner = uid == null ? null : projectIndex.projectOf(uid)?.uid;
    if (owner != null && mainProjectUid != owner) openProjectTab(owner);
    final open = mainProjectUid;
    if (open != null &&
        (uid == null || !tree.descendants(open).any((n) => n.uid == uid))) {
      // The scope leaves the open project: so does the page.
      session.activePage = null;
      _saveTabs();
    }
    scopeUid = uid;
    // The pages now list another scope, so a pick of an item that is no
    // longer on screen would reach a bulk blind: the scope starts clean, as
    // a section or tab change does.
    bulk.clear();
    _persistScope();
    if (uid != null) {
      // A project, or a folder inside one, makes that project recent.
      final ix = projectIndex;
      final project = ix.isProject(uid) ? uid : ix.projectOf(uid)?.uid;
      if (project != null) _rememberProject(project);
    }
    final a = session.activePage;
    if (a != null && a.kind == TabKind.note) session.activePage = null;
    notifyListeners();
  }

  static const _scopeKey = 'davdart.scope.v1';
  static const _recentsKey = 'davdart.recents.v1';
  static const _pinsKey = 'davdart.pins.v1';

  /// How many projects a Space remembers as recent.
  static const recentsLimit = 5;

  /// The saved folder scope per Space id.
  Map<String, String> get _scopes => session.scopes;

  /// The projects opened most recently per Space id, newest first.
  Map<String, List<String>> get _recents => session.recents;

  /// Set on app start and on a Space switch: the next load brings back that
  /// Space's saved scope. A plain reload leaves the scope alone.
  bool get _restoreScopePending => session.restoreScopePending;
  set _restoreScopePending(bool v) => session.restoreScopePending = v;

  /// The tab a project's page opens on, remembered per project (Overview by
  /// default). Stored per Space, so the same projects in another Space do not
  /// share it.
  ProjectTab projectTab(String uid) =>
      switch (prefs?.read('davdart.proj.tab.v1.$_spaceKey.$uid')) {
        'board' => ProjectTab.board,
        'tasks' => ProjectTab.tasks,
        'notes' => ProjectTab.notes,
        'calendar' when projectCalendarTab => ProjectTab.calendar,
        _ => ProjectTab.overview,
      };

  void setProjectTab(String uid, ProjectTab tab) {
    if (tab == ProjectTab.calendar && !projectCalendarTab) {
      tab = ProjectTab.overview;
    }
    if (projectTab(uid) == tab) return;
    prefs?.write('davdart.proj.tab.v1.$_spaceKey.$uid', tab.name);
    notifyListeners();
  }

  /// The calendar's scale, remembered per Space and place ([place] is a
  /// project uid, or 'home'), so leaving the calendar and coming back keeps
  /// Day, Week, Month or Year (Month by default).
  /// The same choice kept in memory, for when there is no storage.
  Map<String, String> get _calScale => session.calScale;

  CalendarScale calendarScale(String place) {
    final v =
        prefs?.read('davdart.cal.scale.v1.$_spaceKey.$place') ??
        _calScale['$_spaceKey.$place'];
    for (final s in CalendarScale.values) {
      if (s.name == v) return s;
    }
    return CalendarScale.month;
  }

  void setCalendarScale(String place, CalendarScale scale) {
    if (calendarScale(place) == scale) return;
    _calScale['$_spaceKey.$place'] = scale.name;
    prefs?.write('davdart.cal.scale.v1.$_spaceKey.$place', scale.name);
    notifyListeners();
  }

  /// The day Home's calendar has picked (a plain UTC-flagged date): the grid
  /// circles it and the day card under the grid shows its items. Null until a
  /// day is picked, when the grid shows today. Reset on a Space switch, like
  /// the grid's own view state.
  DateTime? get homeDay => session.homeDay;

  /// The day a project's or the workspace's own Calendar has picked, kept here
  /// (not notifying) so the add menu and FAB can prefill it. Null when no such
  /// calendar is open or it has no pick yet (the add then falls back to today).
  DateTime? ownCalendarDay;
  Object? _ownCalendarOwner;

  /// [owner] (a calendar's State) publishes its picked [day].
  void publishOwnCalendarDay(Object owner, DateTime day) {
    _ownCalendarOwner = owner;
    ownCalendarDay = day;
  }

  /// Clears the pick, but only if [owner] still holds it: a calendar that is
  /// disposed after its replacement published leaves the new pick alone.
  void releaseOwnCalendarDay(Object owner) {
    if (!identical(_ownCalendarOwner, owner)) return;
    _ownCalendarOwner = null;
    ownCalendarDay = null;
  }

  set homeDay(DateTime? v) => session.homeDay = v;

  /// The Home Calendar's toolbar search and Filter: the grid's own view
  /// state. A project's or the workspace's Calendar keeps its filter to
  /// itself.
  CalendarFilter get homeCalendarFilter => session.homeCalendarFilter;
  set homeCalendarFilter(CalendarFilter v) => session.homeCalendarFilter = v;

  void setHomeCalendarFilter(CalendarFilter f) {
    homeCalendarFilter = f;
    notifyListeners();
  }

  /// Picks [day] on Home's calendar: the day card under the grid shows it.
  /// The grid's month arrows move it with [setHomeDay] too.
  void setHomeDay(DateTime day) {
    final d = wallDay(day);
    if (homeDay == d) return;
    homeDay = d;
    notifyListeners();
  }

  /// The tasks under project [uid] at any depth (no scope or filter applied);
  /// grouped once in the project index.
  List<Task> projectTasks(String uid) => projectIndex.tasksOf(uid);

  /// The Space's projects, the ones opened most recently first: the scope
  /// picker and the palette list them in this order.
  List<Note> get projectsByRecent {
    final rest = [...projectIndex.projects()];
    final recent = <Note>[];
    for (final uid in recentProjects) {
      final i = rest.indexWhere((p) => p.uid == uid);
      if (i >= 0) recent.add(rest.removeAt(i));
    }
    return [...recent, ...rest];
  }

  /// The project uids opened most recently in this Space, newest first (at
  /// most [recentsLimit]); the scope picker lists them first. Projects that
  /// were deleted or are no longer projects are left out.
  List<String> get recentProjects {
    final live = _liveProjects;
    return List.unmodifiable([
      for (final uid in _recents[_spaceKey] ?? const <String>[])
        if (live.contains(uid)) uid,
    ]);
  }

  /// The projects pinned to Today's dock, in pin order, each with its Space.
  List<DockKey> get pinnedProjects {
    _pins ??= () {
      final raw = prefs?.read(_pinsKey);
      final l = raw == null || raw.isEmpty ? const [] : _tryList(raw);
      return <DockKey>[
        for (final e in l)
          if (e is Map && e['s'] is String && e['u'] is String)
            (spaceId: e['s'] as String, uid: e['u'] as String),
      ];
    }();
    return List.unmodifiable(_pins!);
  }

  List<DockKey>? _pins;

  static List<Object?> _tryList(String raw) {
    try {
      final l = jsonDecode(raw);
      return l is List ? l : const [];
    } catch (_) {
      return const [];
    }
  }

  /// Whether project [uid] of the open Space is pinned.
  bool isProjectPinned(String uid) =>
      pinnedProjects.contains((spaceId: _spaceKey, uid: uid));

  /// Pins project [uid] of the open Space to the dock, or unpins it.
  void toggleProjectPin(String uid) {
    final k = (spaceId: _spaceKey, uid: uid);
    final l = [...pinnedProjects];
    if (!l.remove(k)) l.add(k);
    _pins = l;
    prefs?.write(
      _pinsKey,
      jsonEncode([
        for (final p in l) {'s': p.spaceId, 'u': p.uid},
      ]),
    );
    notifyListeners();
  }

  /// The Space id the per-Space prefs are keyed by ('default' without a
  /// catalog: folders, tags, Home focus and the scope share it).
  String get _spaceKey => catalog?.current ?? 'default';

  void _readScopePrefs() {
    final scopes = _jsonMap(prefs?.read(_scopeKey));
    _scopes
      ..clear()
      ..addAll({for (final e in scopes.entries) e.key: '${e.value}'});
    _recents.clear();
    for (final e in _jsonMap(prefs?.read(_recentsKey)).entries) {
      final v = e.value;
      if (v is! List) continue;
      _recents[e.key] = [
        for (final u in v)
          if (u is String && u.isNotEmpty) u,
      ];
    }
  }

  static Map<String, Object?> _jsonMap(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const {};
    try {
      final m = jsonDecode(raw);
      return m is Map
          ? {for (final e in m.entries) '${e.key}': e.value}
          : const {};
    } catch (_) {
      return const {};
    }
  }

  /// Writes this Space's folder scope (nothing when it is the whole Space).
  void _persistScope() {
    final uid = scopeUid;
    final key = _spaceKey;
    if (uid == null) {
      if (_scopes.remove(key) != null) {
        prefs?.write(_scopeKey, jsonEncode(_scopes));
      }
      return;
    }
    if (_scopes[key] == uid) return;
    _scopes[key] = uid;
    prefs?.write(_scopeKey, jsonEncode(_scopes));
  }

  /// Sets the scope to [uid] and saves it, doing nothing when it already is
  /// the scope. A page's own scope goes through here.
  void _scopeTo(String? uid) {
    if (uid == scopeUid) return;
    scopeUid = uid;
    _persistScope();
  }

  /// Brings back the Space's saved folder scope once its notes are loaded:
  /// the saved folder when it is still there, else Everything (null) for this
  /// session. A saved folder that is only missing because the Space is empty
  /// or offline stays saved, so a later load with it back restores it.
  void _restoreScope() {
    final saved = _scopes[_spaceKey];
    if (scopeUid != null && tree.find(scopeUid!) != null) {
      if (saved != scopeUid) _persistScope();
      return;
    }
    scopeUid = saved != null && tree.find(saved) != null ? saved : null;
  }

  /// The projects of this Space, by uid.
  Set<String> get _liveProjects => {
    for (final p in projectIndex.projects()) p.uid,
  };

  void _rememberProject(String uid) {
    // Projects that are gone or no longer projects give up their slot.
    final live = _liveProjects;
    final list = [
      for (final u in _recents[_spaceKey] ?? const <String>[])
        if (u != uid && live.contains(u)) u,
    ];
    list.insert(0, uid);
    _recents[_spaceKey] = list.take(recentsLimit).toList();
    prefs?.write(_recentsKey, jsonEncode(_recents));
  }

  /// Moves note, task or event [uid] and everything under it to Space [targetId],
  /// at its top level. Under a note go its sub-notes and every task whose
  /// parent chain leads to it; under a task go its sub-tasks. The items are
  /// copied into the other Space first, checked, and removed here only after
  /// that worked, so a failure leaves a duplicate, never a loss. The copies
  /// get new ids; earlier versions stay behind. A server Space syncs the new
  /// items the next time it is opened. Returns how many items moved, or null
  /// with [error] set. A repeating task or event with per-occurrence
  /// overrides is not moved (the overrides carry the old id). Tasks under an
  /// event go with it.
  Future<int?> moveToSpace(String uid, String targetId) => session.moveToSpace(
    uid,
    targetId,
    catalog: () => catalog,
    settleDrafts: _settleDrafts,
    setNotes: _setNotes,
    setTasks: _setTasks,
    setEvents: _setEvents,
    afterMove: _afterMove,
    thenSync: sync,
  );

  /// The shell half of a move that landed: the peek slot is closed when the
  /// move took the note it showed. (The session prunes the drafts itself.)
  void _afterMove() {
    if (peekUid != null && findItem(peekUid!) == null) _setPeek(null);
  }

  /// Adds a folder (a container note), optionally with text, and opens it
  /// unless [open] is off. Returns its uid (null when not saved).
  Future<String?> addFolder(
    String title, {
    String? parentUid,
    String text = '',
    bool open = true,
  }) async {
    // No folder chosen: it goes into General like any other loose item.
    var parent = parentUid;
    if (parent == null) {
      final (ok, general) = await _looseParent();
      if (!ok) return null;
      parent = general;
    }
    final n = _newFolder(title, parentUid: parent, text: text);
    if (n == null) return null;
    await _save(n);
    if (error != null) return null;
    if (open) openFolder(n.uid);
    return n.uid;
  }

  Note? _newFolder(
    String title, {
    String? parentUid,
    String text = '',
    List<String> tags = const [],
  }) {
    final t = title.trim();
    if (t.isEmpty) return null;
    final now = DateTime.now().toUtc();
    return Note(
      uid: newUid(),
      summary: t,
      description: text.trim(),
      categories: [folderTag, ...tags],
      parentUid: parentUid,
      created: now,
      lastModified: now,
    );
  }

  // --- Projects ---
  //
  // A project is a folder directly under a Projects container (a folder
  // tagged `kind-folder` and `kind-projects`). Derived from location; see
  // [ProjectIndex]. Opening a project is the ordinary folder scope.

  /// Projects, counts and progress of the open Space, derived on demand.
  ///
  /// Cached until the next notification, so a rebuild reads it once.
  ProjectIndex get projectIndex => session.projectIndex;

  void _dropCaches() {
    session.dropIndexCache();
    _unseenCache = null;
  }

  @override
  void notifyListeners() {
    _trackOpened();
    _dropCaches();
    super.notifyListeners();
  }

  // ---- Unseen items and recently opened items ----------------------------
  // Items created by someone else (an agent, the CLI, MCP: see
  // `createdByOther`) carry a quiet dot until opened or marked as read. The
  // seen set and the recent list live in this device's prefs, per Space.

  late final SeenStore _seenStore = SeenStore(prefs);
  late final RecentItems _recentItems = RecentItems(prefs);
  Set<String>? _unseenCache;
  String? _lastOpened;

  /// The uid of the item open on a full page, else the peek's, else null.
  String? get openItemUid {
    final u = mainItemUid ?? (hasPeek ? peekUid : null);
    return u != null && findItem(u) != null ? u : null;
  }

  /// Uids of the open Space's notes, tasks and events that someone else
  /// created and this device has not opened or marked as read.
  Set<String> get unseenUids => _unseenCache ??= _computeUnseen();

  Set<String> _computeUnseen() {
    final seen = _seenStore.of(_spaceKey);
    final out = <String>{};
    void scan(String uid, List<String> extra) {
      if (!seen.contains(uid) && createdByOther(extra, actorName)) out.add(uid);
    }

    for (final n in notes) {
      if (!isViewNote(n) && !isThreadNote(n)) scan(n.uid, n.extraLines);
    }
    for (final t in tasks) {
      scan(t.uid, t.extraLines);
    }
    for (final e in events) {
      scan(e.uid, e.extraLines);
    }
    return out;
  }

  bool isUnseen(String uid) => unseenUids.contains(uid);

  /// True when the rail button of [s] should carry the dot: an unseen item of
  /// that kind in the open Space (Projects: one inside a project).
  bool sectionHasUnseen(Section s) {
    final u = unseenUids;
    if (u.isEmpty) return false;
    switch (s) {
      case Section.notes:
        return u.any((id) => tree.find(id) != null);
      case Section.tasks:
        return u.any((id) => _taskById(id) != null);
      case Section.events:
        return u.any((id) => _eventById(id) != null);
      case Section.projects:
        final ix = projectIndex;
        return u.any((id) => ix.isProject(id) || ix.inProjectsLayer(id));
      default:
        return false;
    }
  }

  /// Opened items are seen and remembered for the palette. Runs inside
  /// [notifyListeners], so it never notifies itself.
  void _trackOpened() {
    final u = openItemUid;
    if (u == _lastOpened) return;
    _lastOpened = u;
    if (u == null) return;
    // Only items someone else made need a seen mark: browsing never fills it.
    final item = findItem(u);
    if (item != null && createdByOther(_extraLines(item), actorName)) {
      _markSeen([u]);
    }
    _recentItems.add(_spaceKey, u);
  }

  // What the Space has loaded so far: a partial load must never make the
  // seen set forget items that are merely not here yet.
  @visibleForTesting
  void debugMarkTasksUnloaded() => session.tasksLoaded = false;

  bool get _everythingLoaded => session.everythingLoaded;

  static List<String> _extraLines(Object item) => switch (item) {
    Note n => n.extraLines,
    Task t => t.extraLines,
    Event e => e.extraLines,
    _ => const <String>[],
  };

  bool _markSeen(Iterable<String> uids) {
    final space = _spaceKey;
    // Dead uids go first, so they never push live ones out of the cap; the
    // ones still showing a dot are kept whatever the cap says.
    return _seenStore.add(
      space,
      uids,
      alive: _everythingLoaded ? (u) => findItem(u) != null : null,
      keep: unseenUids,
    );
  }

  /// Clears the dot of [uid] ("Mark as read").
  void markSeen(String uid) {
    if (_markSeen([uid])) notifyListeners();
  }

  /// Clears every dot of the open Space ("Mark all as read").
  void markAllSeen() {
    final u = unseenUids;
    if (u.isNotEmpty && _markSeen(List.of(u))) notifyListeners();
  }

  /// The items last opened in this Space, newest first, without the ones that
  /// are gone and the one open now; at most [RecentItems.max].
  List<String> recentItemUids() {
    final open = openItemUid;
    return [
      for (final u in _recentItems.read(_spaceKey))
        if (u != open && findItem(u) != null) u,
    ].take(RecentItems.max).toList();
  }

  /// Adds a project folder under the Space's Projects container and opens
  /// it. The container (title "Projects") is created first when the Space
  /// has none; with several, the oldest is used. Returns the new project's
  /// uid, or null (empty title, read-only Space, failure).
  Future<String?> addProject(
    String title, {
    String text = '',
    String? colour,
    String? icon,
    bool open = true,
    List<String> tags = const [],
  }) async {
    if (title.trim().isEmpty || !editable) return null;
    final src = source;
    // A second call while one is running waits for it and re-reads the containers, so a
    // double submit never creates two containers.
    while (_projectsBusy != null) {
      await _projectsBusy;
    }
    if (session.stale(src)) return null;
    final done = Completer<void>();
    _projectsBusy = done.future;
    try {
      var container = projectIndex.containers().firstOrNull;
      if (container == null) {
        final c = _newFolder(projectsTitle, tags: [projectsTag])!;
        await _save(c);
        if (session.stale(src) || error != null) return null;
        // A sync may have landed a container meanwhile: the oldest wins.
        container =
            projectIndex.containers().firstOrNull ?? tree.find(c.uid)?.note;
        if (container == null) return null;
      }
      final n = _newFolder(
        title,
        parentUid: container.uid,
        text: text,
        tags: tags,
      )!;
      n.color = colour;
      n.icon = icon;
      await _save(n);
      if (session.stale(src) || error != null) return null;
      if (open) openFolder(n.uid);
      return n.uid;
    } finally {
      _projectsBusy = null;
      done.complete();
    }
  }

  Future<void>? get _projectsBusy => session.projectsBusy;
  set _projectsBusy(Future<void>? v) => session.projectsBusy = v;

  /// The name of the default project every workspace takes loose items into.
  static const generalTitle = 'General';

  /// The tag that makes a project the workspace's General one, so renaming
  /// it keeps it General.
  static const generalTag = 'kind-general';

  /// Whether a note, task, event or folder made with no parent is filed into
  /// General. True in the app; tests of unrelated mechanics pass false so
  /// their fixtures stay flat.
  final bool filesLooseIntoGeneral;

  /// The workspace's General project: the oldest tagged one when two devices
  /// each made one (no merge), or null.
  Note? get generalProject {
    for (final p in projectIndex.projects()) {
      if (p.categories.contains(generalTag)) return p;
    }
    return null;
  }

  /// What a create with no parent files under: `(true, General's uid)`; or
  /// `(true, null)` when it stays loose (the switch is off, or the workspace
  /// cannot hold folders); or `(false, null)` to abort (the workspace changed
  /// meanwhile, or General could not be made).
  Future<(bool, String?)> _looseParent() async {
    if (!filesLooseIntoGeneral || !editable) return (true, null);
    final src = source;
    final uid = await ensureGeneralProject();
    if (uid == null || session.stale(src)) return (false, null);
    return (true, uid);
  }

  /// The General project's uid, created (without opening it) when the
  /// workspace has none. Null in a read-only workspace or when the save
  /// fails. Concurrent calls share one create: a second waits, then finds it.
  Future<String?> ensureGeneralProject() async {
    if (!editable) return null;
    final src = source;
    // Not while the workspace is still loading: its own General may be in
    // the data that has not arrived yet.
    for (var i = 0; loading && i < 500; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    if (loading || session.stale(src)) return null;
    while (session.generalBusy != null) {
      await session.generalBusy;
    }
    if (session.stale(src)) return null;
    final existing = generalProject;
    if (existing != null) return existing.uid;
    final done = Completer<void>();
    session.generalBusy = done.future;
    try {
      final uid = await addProject(
        generalTitle,
        open: false,
        tags: const [generalTag],
      );
      if (uid == null || session.stale(src)) return null;
      // A sync may have landed one meanwhile: the oldest wins.
      return generalProject?.uid ?? uid;
    } finally {
      session.generalBusy = null;
      done.complete();
    }
  }

  /// Whether [uid] (a note, task or event) has no project above it.
  bool _isLoose(String uid) => projectIndex.projectOf(uid) == null;

  /// The items outside every project, for the Overview's "not in a project"
  /// card: notes, tasks and events; folders and containers are not counted.
  List<String> get looseItemUids => [
    for (final n in notes)
      if (!isFolderNote(n) && _isLoose(n.uid)) n.uid,
    for (final t in tasks)
      if (_isLoose(t.uid)) t.uid,
    for (final e in events)
      if (_isLoose(e.uid)) e.uid,
  ];

  /// What moves to reach every loose item: the loose items and the folders
  /// holding some, sitting at the top (no parent, a parent that is gone, or
  /// directly under a Projects container). Subtrees come along.
  List<String> get _looseRoots {
    final ix = projectIndex;
    bool top(String? parent) {
      if (parent == null) return true;
      final p = tree.find(parent)?.note;
      return p == null ? findItem(parent) == null : isProjectsContainer(p);
    }

    final loose = looseItemUids;
    return [
      for (final n in notes)
        if (!isProjectsContainer(n) &&
            !ix.isProject(n.uid) &&
            top(n.parentUid) &&
            (!isFolderNote(n) || loose.any((u) => ix.isUnder(u, n.uid))))
          n.uid,
      for (final t in tasks)
        if (top(t.parentUid) && _isLoose(t.uid)) t.uid,
      for (final e in events)
        if (top(e.parentUid) && _isLoose(e.uid)) e.uid,
    ];
  }

  /// Moves every item outside a project into General (created when needed),
  /// as one change with one Undo. Returns how many items moved; nothing is
  /// created when there is nothing to move. Undo also removes a General this
  /// call made, if it is empty again.
  Future<int> moveLooseToGeneral() async {
    if (!editable || _undoBatch != null || looseItemUids.isEmpty) return 0;
    final made = generalProject == null;
    final general = await ensureGeneralProject();
    if (general == null) return 0;
    final loose = looseItemUids;
    final batch = _undoBatch = [];
    var moved = 0;
    try {
      for (final uid in _looseRoots) {
        error = null;
        final mark = batch.length;
        final item = findItem(uid);
        final ok = switch (item) {
          Task _ => await setTaskParent(uid, general),
          Event _ => await setEventParent(uid, general),
          Note _ => await setNoteParent(uid, general),
          _ => false,
        };
        if (!ok || error != null) {
          if (batch.length > mark) batch.removeRange(mark, batch.length);
        } else if (batch.length > mark) {
          // A folder takes the loose items under it along.
          moved += item is Note && isFolderNote(item)
              ? loose.where((u) => projectIndex.isUnder(u, uid)).length
              : 1;
        }
      }
    } finally {
      _undoBatch = null;
    }
    if (batch.isNotEmpty) {
      _postUndo(
        'Moved $moved item${moved == 1 ? '' : 's'} to General',
        () async {
          await _undoAll(batch);
          final g = tree.find(general);
          final empty =
              g != null &&
              g.children.isEmpty &&
              !tasks.any((t) => t.parentUid == general) &&
              !events.any((e) => e.parentUid == general);
          if (made && empty) await deleteNote(general);
        },
      );
    } else if (made) {
      final g = tree.find(general);
      if (g != null && g.children.isEmpty) await deleteNote(general);
    }
    return moved;
  }

  bool get loading => session.loading;
  set loading(bool v) => session.loading = v;
  String? get error => session.error;
  set error(String? v) => session.error = v;

  /// The note shown in the side peek panel: a single slot, never a tab.
  /// Board and List clicks replace it; [promote] moves it to the main area.
  /// It is the state of the session that owns the focused tab.
  String? get peekUid => pageSession.peekUid;
  set peekUid(String? uid) => pageSession.peekUid = uid;

  /// The peek is folded away but keeps its note; expanding shows it again.
  bool get peekCollapsed => pageSession.peekCollapsed;
  set peekCollapsed(bool v) => pageSession.peekCollapsed = v;

  void setPeekCollapsed(bool v) {
    if (peekCollapsed == v) return;
    peekCollapsed = v;
    notifyListeners();
  }

  /// Sets the peek note. A dropped peek note loses its edit draft unless the
  /// note is also a main tab (one place per note, so the draft is shared).
  void _setPeek(String? uid) {
    final old = peekUid;
    peekUid = uid;
    if (uid != null) peekCollapsed = false;
    if (old != null && old != uid && !_tabs.contains(_tabOf(old))) {
      _drafts.remove(old);
      _taskDrafts.remove(old);
      _eventDrafts.remove(old);
    }
  }

  /// Board or list for the focused scope, read from the session that owns the
  /// focused tab.
  ViewMode get view => pageSession.view;
  set view(ViewMode v) => pageSession.view = v;
  String get query => session.query;
  set query(String v) => session.query = v;

  /// The Board's own toolbar search: the view's query, apart from the side
  /// panel's [query] (the Search panel reads that one), so typing on the
  /// Board narrows its cards alone and the panel's field stays its own.
  String get boardQuery => session.boardQuery;
  set boardQuery(String v) => session.boardQuery = v;
  String? get tag => session.tag;
  set tag(String? v) => session.tag = v;
  Set<String> get collapsed => session.collapsed;

  Future<void> load() async {
    final before = storageStatus;
    final shouldSync = await session.load(
      supportsNotes: () => supportsNotes,
      checkHeld: _checkHeld,
      // A section the collection cannot hold is never loaded or synced.
      beforeNotes: () => section = resolveSection(section),
      setNotes: _setNotes,
      loadTasks: _loadTasks,
      loadEvents: _loadEvents,
      migrateViews: _migrateViews,
      onLoaded: _onLoaded,
    );
    // Whether a store can save is only known once its load has opened the
    // backend, and a retried load can settle on a different answer than the
    // first (a lock timeout the holder has since released). The shell reads
    // the status in build, so a flip needs a notify of its own.
    if (storageStatus != before) notifyListeners();
    if (shouldSync) sync();
    // The other Spaces' inbox items and assignments show on Home too.
    if (catalog != null) unawaited(refreshOtherSpaces());
  }

  /// The shell half of a load: restores collapse, tag sections, tabs and
  /// scope from prefs.
  void _onLoaded() {
    _restoreCollapsed();
    _restoreTabs();
    if (_restoreScopePending) {
      _restoreScopePending = false;
      _restoreScope();
      // The active tab owns the scope: a project page reads its project,
      // Home has none. A stale project scope is dropped, while a loose
      // folder scope (the pages' own) stays saved.
      final activeProject = mainProjectUid;
      final savedScope = scopeUid;
      final staleProject =
          activeProject == null &&
          savedScope != null &&
          projectIndex.projectOf(savedScope) != null;
      if (activeProject != null && savedScope != activeProject) {
        scopeUid = activeProject;
        _persistScope();
      } else if (staleProject) {
        scopeUid = null;
        _persistScope();
      }
      // A restored view tab shows its view, not just its name in the strip.
      final at = activeTab;
      final saved = at != null && at.kind == TabKind.view
          ? _viewByUid(at.id)
          : null;
      if (saved != null) applyView(saved);
      // Home's own scope for this session: the loose folder scope coming
      // back with it, never a restored project page's project.
      _pageScopeOf(null)[null] = activeTab == null ? scopeUid : null;
      if (at != null) _pageScopeOf(at)[at] = scopeUid;
    }
  }

  /// Note actions (and saved views, which are notes) are off in a Space
  /// whose collection takes no VJOURNAL.
  bool get editable => source is EditableNoteSource && supportsNotes;

  /// Which sections the current Space's collection supports (VJOURNAL,
  /// VTODO, VEVENT); all of them without a catalog or for local Spaces.
  bool get supportsNotes => catalog?.currentInfo?.notes ?? true;

  /// Whether the open Space's stores save this session, for the shell's one
  /// standing storage notice. Notes, tasks and events each load their own
  /// store over the same backend and lock policy, so the worst of them wins: a
  /// Space without notes still reports what its tasks and events find.
  StorageStatus get storageStatus {
    final src = source;
    if (src is! SpaceNoteSource) return StorageStatus.ok;
    var worst = StorageStatus.ok;
    for (final store in <Object>[
      src.space.store,
      src.taskStore,
      src.eventStore,
    ]) {
      if (store is! StorageStatusSource) continue;
      final status = store.storageStatus;
      if (status == StorageStatus.readOnlyWaiting) return status;
      if (status == StorageStatus.unavailable) worst = status;
    }
    return worst;
  }

  ///
  /// A type also counts when the Space already holds items of it (a
  /// collection that does not advertise it but has some).
  bool get supportsTasks => (catalog?.currentInfo?.tasks ?? true) || _heldTasks;
  bool get supportsEvents =>
      (catalog?.currentInfo?.events ?? true) || _heldEvents;
  bool get _heldTasks => session.heldTasks;
  bool get _heldEvents => session.heldEvents;

  /// Notes the items stored locally for a type the collection does not
  /// advertise, so the type stays usable.
  Future<void> _checkHeld(NoteSource src) => session.checkHeld(
    src,
    components: () {
      final info = catalog?.currentInfo;
      return info == null ? null : (tasks: info.tasks, events: info.events);
    },
  );

  /// Sync state for the sidebar: null when there is no server.
  bool get syncing => session.syncing;
  set syncing(bool v) => session.syncing = v;
  String? get syncMessage => session.syncMessage;
  set syncMessage(String? v) => session.syncMessage = v;

  /// Older text saved by sync merges for [uid] (empty if none or read-only).
  Future<List<Revision>> revisionsFor(String uid) => session.revisionsFor(uid);

  bool get canConnect => session.canConnect;
  bool get connected => session.connected;
  String? get serverLabel => session.serverLabel;

  /// Collections [user] can see on the server, for the Connect dialog.
  Future<List<FoundCollection>> discoverCollections(
    String user,
    String password,
  ) => session.discoverCollections(user, password);

  Future<void> connect(
    String path,
    String user,
    String password, {
    bool replaceLocal = false,
  }) => session.connect(
    path,
    user,
    password,
    replaceLocal: replaceLocal,
    thenSync: () async {
      await sync();
      // The Space just became connectable: start its foreground schedule.
      syncScheduler.sourceChanged();
    },
  );

  Future<void> disconnect() async {
    inboxView.reset();
    await session.disconnect();
    syncScheduler.sourceChanged();
  }

  /// Syncs with the server (if connected), then reloads. Null means no pass
  /// started, so neither the last-pass time nor the backoff may be changed.
  Future<bool?> sync() => syncScheduler.run();

  /// One complete pass, including the `syncAgain` retry. The scheduler reads
  /// the outcome from the session so the existing messages stay untouched.
  Future<bool?> _syncPass() async {
    final ok = await _syncOpenSpace();
    // The same cadence reaches the other Spaces: items an agent filed there
    // arrive within one interval.
    if (ok != null && catalog != null) {
      unawaited(refreshOtherSpaces(sync: true));
    }
    return ok;
  }

  Future<bool?> _syncOpenSpace() async {
    var ok = true;
    String? failureMessage;
    // Unsent workspace properties (description, colour, icon) go out on every pass (the one retry
    // hook: sync, refresh, resume and start all run through here).
    // Without a pending one this adds no request and no await.
    if (catalog?.hasPending ?? false) {
      final readOnly = await catalog!.flushPending();
      if (readOnly.isNotEmpty) {
        reportNotSaved('read-only');
        notifyListeners();
      }
    }
    while (true) {
      final again = await session.syncPass(
        supportsNotes: () => supportsNotes,
        supportsTasks: () => supportsTasks,
        supportsEvents: () => supportsEvents,
        onNotes: (loaded) {
          _setNotes(loaded);
          _rebaseDrafts();
        },
        onTasks: (loaded) {
          _setTasks(loaded);
          _rebaseTaskDrafts();
        },
        onEvents: (loaded) {
          _setEvents(loaded);
          _rebaseEventDrafts();
        },
        clock: _clock,
      );
      if (again == null) return null;
      final cur = catalog?.current;
      if (cur != null && session.lastPassOk && !session.collectionMissing) {
        // The collection answered: whatever flagged it was transient.
        catalog?.clearGone(cur);
      }
      if (session.collectionMissing && cur != null) {
        // The collection answers 404: this workspace is not on the server.
        catalog!.markGone(cur);
        session.syncMessage =
            'Not found on the server (404). Refresh to check the server.';
        session.notifyListeners();
      }
      ok = ok && session.lastPassOk;
      if (!session.lastPassOk) failureMessage ??= session.syncMessage;
      if (!again) {
        // A retry that succeeds does not erase a failure the first loop
        // already reported: keep it for the backoff and the visible message.
        if (!ok &&
            failureMessage != null &&
            session.syncMessage != failureMessage) {
          session.syncMessage = failureMessage;
          session.notifyListeners();
        }
        return ok;
      }
    }
  }

  Future<void> _save(Note n) => _edit((src) => src.save(n));

  Future<void> _edit(Future<void> Function(EditableNoteSource) change) async {
    if (!await session.editNotes(change, apply: _setNotes)) return;
    notifyListeners();
    if (error == null && connected) sync();
  }

  /// Moves a note to another status (keeps the header and status tag in step).
  /// A null [status] clears it (removes the status line and tag).
  Future<void> setStatus(
    String uid,
    String? status, {
    bool undoable = true,
  }) async {
    final n = tree.find(uid)?.note;
    if (n == null) return;
    // Notes have no lifecycle: a card's status cannot be cleared, and
    // giving a plain note a status makes it a card (Undo reverts both).
    if (status == null && isCard(n)) return;
    final becomesCard =
        status != null && !isCard(n) && !isStructuralNote(n) && !isFolder(n);
    final before = PlanItem.fromNote(n).status;
    final beforeCats = List.of(n.categories);
    final beforeDesc = n.description;
    final copy = n.copyWith();
    if (becomesCard) copy.categories = [...copy.categories, cardTag];
    final p = PlanItem.fromNote(copy);
    if (status == null) {
      p.clearStatus();
    } else {
      p.setStatus(status);
    }
    await _save(p.apply());
    if (becomesCard && undoable && error == null) {
      _postUndo('Made "${n.summary}" a card ($status)', () async {
        final cur = tree.find(uid)?.note;
        if (cur == null) return;
        await _save(
          cur.copyWith(categories: beforeCats, description: beforeDesc),
        );
      });
    } else if (undoable && error == null && before != status) {
      _postUndo(
        status == null
            ? 'Cleared status of "${n.summary}"'
            : 'Moved "${n.summary}" to $status',
        () => _restoreItem(uid, setStatus: true, status: before),
      );
    }
  }

  /// Makes note [uid] a card ([toCard]: adds the card tag, and status
  /// backlog when it has none) or a plain note again (removes the tag; the
  /// status stays). Folders and system notes are left alone. Undo restores
  /// the tags and body as they were.
  Future<void> convertNote(
    String uid, {
    required bool toCard,
    bool undoable = true,
  }) async {
    final n = tree.find(uid)?.note;
    if (n == null || !editable || isStructuralNote(n) || isFolder(n)) return;
    if (isCard(n) == toCard) return;
    final beforeCats = List.of(n.categories);
    final beforeDesc = n.description;
    final copy = n.copyWith();
    if (toCard) {
      copy.categories = [...copy.categories, cardTag];
      final p = PlanItem.fromNote(copy);
      if (p.status == null) p.setStatus(cardDefaultStatus);
      p.apply();
    } else {
      copy.categories = [
        for (final c in copy.categories)
          if (c != cardTag) c,
      ];
      // Notes have no lifecycle: the status goes with the card.
      final p = PlanItem.fromNote(copy)..clearStatus();
      p.apply();
    }
    await _save(copy);
    if (undoable && error == null) {
      _postUndo(
        toCard ? 'Made "${n.summary}" a card' : 'Made "${n.summary}" a note',
        () async {
          final cur = tree.find(uid)?.note;
          if (cur == null) return;
          await _save(
            cur.copyWith(categories: beforeCats, description: beforeDesc),
          );
        },
      );
    }
  }

  /// Done and total of the tasks linked to card [uid] (its child tasks).
  CardTaskProgress cardProgress(String uid) => cardTaskProgress(uid, tasks);

  /// Sets a note's priority (`high`, `medium`, `low`; null clears it) in its
  /// body header; the other header lines stay.
  Future<void> setNotePriority(
    String uid,
    String? priority, {
    bool undoable = true,
  }) async {
    final n = tree.find(uid)?.note;
    if (n == null) return;
    final before = PlanItem.fromNote(n).fields['priority'];
    final beforeWord = PlanItem.fromNote(n).priorityWord;
    final copy = n.copyWith();
    final p = PlanItem.fromNote(copy)..setPriority(priority);
    await _save(p.apply());
    if (undoable && error == null && beforeWord != priority) {
      _postUndo(
        _priorityLabel(n.summary, priority),
        () => _restoreItem(uid, setPriority: true, priorityRaw: before),
      );
    }
  }

  /// Sets a card's due day (the `due` header line; null removes it), with Undo.
  Future<void> setNoteDue(String uid, DateTime? day) async {
    final n = tree.find(uid)?.note;
    if (n == null) return;
    final before = PlanItem.fromNote(n).fields['due'];
    final p = PlanItem.fromNote(n.copyWith())..setDue(day);
    if (p.fields['due'] == before) return;
    await _save(p.apply());
    if (error == null) {
      _postUndo(
        day == null
            ? 'Due date of "${n.summary}" cleared'
            : 'Due date of "${n.summary}" changed',
        () => _restoreItem(uid, setNoteDue: true, noteDueRaw: before),
      );
    }
  }

  /// Moves a task's or card's due date to the viewer's today, with Undo.
  Future<void> moveDueToToday(String uid, {DateTime? now}) async {
    final today = wallDay(wallNow(now ?? DateTime.now()));
    final t = _taskById(uid);
    if (t != null) {
      await setTaskDue(uid, dueOfDay(today, t.due));
    } else {
      await setNoteDue(uid, today);
    }
  }

  /// The one change Undo would revert, shown as a toast by the app shell.
  /// A newer change replaces it.
  BoardUndo? get pendingUndo => session.pendingUndo;
  set pendingUndo(BoardUndo? v) => session.pendingUndo = v;

  /// Set by the app shell: shows [u] as a toast with an Undo action.
  void Function(BoardUndo u)? onBoardUndo;

  /// While a bulk change runs: the item undos it collects (see
  /// [BulkActions]); null otherwise.
  List<Future<void> Function()>? _undoBatch;

  /// The picked items of a bulk action.
  final BulkSelection bulk = BulkSelection();

  void _bulkChanged() => notifyListeners();

  void _postUndo(String label, Future<void> Function() undo) {
    final batch = _undoBatch;
    if (batch != null) {
      batch.add(undo);
      return;
    }
    final u = BoardUndo(label, undo);
    pendingUndo = u;
    onBoardUndo?.call(u);
  }

  /// Runs [u] only while it is still the latest change.
  Future<void> undoBoard(BoardUndo u) async {
    if (!identical(pendingUndo, u)) return;
    pendingUndo = null;
    await u.undo();
  }

  static String _priorityLabel(String title, String? word) => word == null
      ? 'Priority of "$title" cleared'
      : 'Priority of "$title" set to ${word[0].toUpperCase()}${word.substring(1)}';

  /// Puts back only the status, priority, due date, start, parent, labels
  /// and/or rank of a note or task; its other fields stay as they are now.
  Future<void> _restoreItem(
    String uid, {
    bool setStatus = false,
    String? status,
    bool setPriority = false,
    String? priorityRaw,
    int? priorityInt,
    _TaskStatusState? taskState,
    bool setRank = false,
    double? rank,
    bool setDue = false,
    ICalDate? due,
    bool setStart = false,
    ICalDate? start,
    bool setParent = false,
    String? parentUid,
    bool setTags = false,
    List<String>? tags,
    bool setNoteDue = false,
    String? noteDueRaw,
  }) async {
    final t = _taskById(uid);
    if (t != null) {
      final copy = t.copyWith(
        priority: setPriority ? priorityInt : null,
        clearPriority: setPriority && priorityInt == null,
        due: setDue ? due : null,
        clearDue: setDue && due == null,
        dtstart: setStart ? start : null,
        clearStart: setStart && start == null,
        parentUid: setParent ? parentUid : null,
        clearParent: setParent && parentUid == null,
      );
      if (setTags) {
        copy.categories = [
          ...t.categories.where(
            (c) => c.startsWith('status-') || c.startsWith('kind-'),
          ),
          ...plainTags(tags ?? const []),
        ];
      }
      if (setStatus && taskState != null) {
        taskState.applyTo(copy);
        if (taskState.status == 'COMPLETED') {
          final blocker = taskCompletionBlocker(copy);
          if (blocker != null) {
            error = blocker;
            notifyListeners();
            return;
          }
        }
      }
      if (setRank) copy.rank = rank;
      await _taskEdit((src) => src.saveTask(copy));
      return;
    }
    final n = tree.find(uid)?.note;
    if (n == null) return;
    var copy = n.copyWith();
    final p = PlanItem.fromNote(copy);
    if (setStatus) {
      if (status == null) {
        p.clearStatus();
      } else {
        p.setStatus(status);
      }
    }
    if (setPriority) _setRawPriority(p, priorityRaw);
    if (setNoteDue) {
      if (noteDueRaw == null) {
        p.fields.remove('due');
      } else {
        p.fields['due'] = noteDueRaw;
      }
    }
    copy = p.apply();
    if (setParent) {
      // Like [moveNote]: a move that is no longer valid (the parent went away,
      // or a sync put the note under its own child) changes nothing, and the
      // shell's notice says why.
      if (!tree.canMove(uid, parentUid)) {
        reportNotSaved('the move is no longer possible');
        return;
      }
      copy.parentUid = parentUid;
    }
    if (setRank) copy.rank = rank;
    await _save(copy);
  }

  /// Puts the `priority` header line back to its exact raw text [raw] (null
  /// removes it), at its old place among the header lines.
  static void _setRawPriority(PlanItem p, String? raw) {
    final keys = p.fields.keys.toList();
    final had = p.fields.containsKey('priority');
    if (raw == null) {
      p.fields.remove('priority');
      return;
    }
    p.fields['priority'] = raw;
    if (!had) return;
    final copy = Map<String, String>.of(p.fields);
    p.fields
      ..clear()
      ..addAll({for (final k in keys) k: copy[k]!});
  }

  /// Changes a note's title and/or body text (the header lines stay).
  Future<void> updateNote(
    String uid, {
    String? title,
    String? text,
    List<String>? tags,
    bool setParent = false,
    String? parentUid,
    bool setLook = false,
    String? colour,
    String? icon,
    Map<String, String>? headerFields,
    String? headerStatus,
  }) async {
    final n = tree.find(uid)?.note;
    if (n == null) return;
    final t = title?.trim();
    if (t != null && t.isEmpty) return;
    // A move that is no longer valid (the parent went away, or a sync put
    // the note under its own child) is dropped; the rest of the edit saves.
    final move = setParent && tree.canMove(uid, parentUid);
    final copy = n.copyWith(
      summary: t,
      parentUid: move ? parentUid : null,
      clearParent: move && parentUid == null,
    );
    final p = PlanItem.fromNote(copy);
    if (text != null) p.text = text;
    if (headerFields != null) p.fields.addAll(headerFields);
    // A status typed in the body header, applied in this one write like the
    // menu's [setStatus]: a plain note becomes a card (with its Undo).
    final beforeStatus = PlanItem.fromNote(n).status;
    final beforeCats = List.of(n.categories);
    final becomesCard =
        headerStatus != null &&
        !isCard(n) &&
        !isStructuralNote(n) &&
        !isFolder(n);
    final statusChanged =
        headerStatus != null && (becomesCard || beforeStatus != headerStatus);
    if (statusChanged) {
      if (becomesCard) copy.categories = [...copy.categories, cardTag];
      p.setStatus(headerStatus);
    }
    if (setLook) {
      // Only a changed value is written (in place), so a rename-only save
      // leaves every extra line as it was.
      String? clean(String? v) => v == null || v.trim().isEmpty ? null : v;
      if (clean(copy.color) != clean(colour)) copy.color = colour;
      if (clean(copy.icon) != clean(icon)) copy.icon = icon;
    }
    if (tags != null) {
      // Status tags are managed by the status menu, not here.
      copy.categories = [
        ...copy.categories.where(
          (c) => c.startsWith('status-') || c.startsWith('kind-'),
        ),
        ...tags.where(
          (c) =>
              c.isNotEmpty &&
              !c.startsWith('status-') &&
              !c.startsWith('kind-'),
        ),
      ];
    }
    await _save(p.apply());
    if (statusChanged && error == null) {
      if (becomesCard) {
        _postUndo('Made "${n.summary}" a card ($headerStatus)', () async {
          final cur = tree.find(uid)?.note;
          if (cur == null) return;
          final back = cur.copyWith(categories: beforeCats);
          final bp = PlanItem.fromNote(back);
          if (beforeStatus == null) {
            bp.clearStatus();
          } else {
            bp.setStatus(beforeStatus);
          }
          back.categories = beforeCats;
          await _save(bp.apply());
        });
      } else {
        _postUndo(
          'Moved "${n.summary}" to $headerStatus',
          () => _restoreItem(uid, setStatus: true, status: beforeStatus),
        );
      }
    }
  }

  /// Sets the note body text of [uid] (its header fields stay), for the inline
  /// text of a project's About. False when the write did not go through (the
  /// reason is [error]), so the field can show it.
  Future<bool> setNoteText(String uid, String text) async {
    final n = tree.find(uid)?.note;
    if (n == null || !editable) return false;
    error = null;
    await updateNote(uid, text: text);
    return error == null;
  }

  /// Sets (or, with an empty [value], removes) the header field [key] of note
  /// [uid]: the project details (lead, team, start, due, members). False when
  /// the write did not go through (the reason is [error]).
  Future<bool> setNoteField(String uid, String key, String? value) async {
    final n = tree.find(uid)?.note;
    if (n == null || !editable) return false;
    final copy = n.copyWith();
    final p = PlanItem.fromNote(copy);
    final v = value?.trim() ?? '';
    if (v.isEmpty) {
      p.fields.remove(key);
    } else {
      p.setField(key, v);
    }
    error = null;
    await _save(p.apply());
    return error == null;
  }

  /// Moves note [uid] under [parentUid] (null: the top level). Returns false,
  /// changing nothing, when the Space is read-only, the note is already
  /// there, or the move would put it inside itself or one of its descendants.
  Future<bool> moveNote(String uid, String? parentUid) async {
    final node = tree.find(uid);
    if (node == null || !editable) return false;
    if (node.parent?.note.uid == parentUid) return false;
    if (!tree.canMove(uid, parentUid)) return false;
    error = null;
    await updateNote(uid, setParent: true, parentUid: parentUid);
    return error == null;
  }

  /// Deletes a note; its children (notes and tasks) move up to its parent so
  /// none are lost and none are left pointing at a note that is gone.
  Future<void> deleteNote(String uid) async {
    final node = tree.find(uid);
    if (node == null) return;
    final parent = node.note.parentUid;
    final kids = [for (final c in node.children) c.note.copyWith()];
    final kidTasks = [
      for (final k in tasks)
        if (k.parentUid == uid) k.copyWith(),
    ];
    if (kidTasks.isNotEmpty) {
      await _taskEdit((src) async {
        for (final k in kidTasks) {
          await src.saveTask(
            parent == null
                ? k.copyWith(clearParent: true)
                : k.copyWith(parentUid: parent),
          );
        }
      });
      if (error != null) return;
    }
    await _edit((src) async {
      for (final k in kids) {
        k.parentUid = parent;
        await src.save(k);
      }
      await src.delete(uid);
    });
    if (error == null) {
      _drafts.remove(uid);
      if (peekUid == uid) _setPeek(null);
      await _dropThread(uid);
    }
    notifyListeners();
  }

  /// A deleted item takes its comments with it and closes the inbox items
  /// that point at it, so nothing is left orphaned.
  Future<void> _dropThread(String uid) async {
    final comments = [
      for (final n in _threadNotes)
        if (isCommentNote(n) && Comment.fromNote(n).targetUid == uid) n.uid,
    ];
    // Open items pointing at it are closed; items filed under it (when it
    // was a project) are unassigned, open or closed.
    final items = [
      for (final n in _inboxNotes.values)
        if (InboxItem.fromNote(n) case final i
            when (!i.closed && i.targetUid == uid) || i.projectUid == uid)
          _withInboxProject(
            !i.closed && i.targetUid == uid
                ? n.copyWith(status: 'FINAL', lastModified: _utcNow())
                : n.copyWith(lastModified: _utcNow()),
            i.projectUid == uid ? null : i.projectUid,
          ),
    ];
    if (comments.isEmpty && items.isEmpty) return;
    await _edit((src) async {
      for (final c in comments) {
        await src.delete(c);
      }
      for (final i in items) {
        await src.save(i);
      }
    });
  }

  /// Deletes project [uid]. Its notes, tasks and events are kept: they move
  /// to the Personal container (a visible home, unlike the hidden Projects
  /// container the plain note delete would leave them in). Not a project:
  /// the plain [deleteNote]. Undo puts the folder back with its children
  /// under it again.
  Future<void> deleteProject(String uid) async {
    if (!projectIndex.isProject(uid)) return deleteNote(uid);
    final project = tree.find(uid)?.note.copyWith();
    if (project == null) return;
    // The children go to the workspace's top level.
    const String? home = null;
    error = null;
    final kidNotes = [
      for (final n in notes)
        if (n.parentUid == uid) n.copyWith(clearParent: true),
    ];
    final kidTasks = [
      for (final k in tasks)
        if (k.parentUid == uid) k.copyWith(clearParent: true),
    ];
    final kidEvents = [
      for (final k in events)
        if (k.parentUid == uid) k.copyWith(clearParent: true),
    ];
    // The originals, to put back when a later save fails.
    final origNotes = [
      for (final n in notes)
        if (n.parentUid == uid) n.copyWith(),
    ];
    final origTasks = [
      for (final k in tasks)
        if (k.parentUid == uid) k.copyWith(),
    ];
    Future<void> rollback(String message) async {
      await _edit((src) async {
        for (final k in origNotes) {
          await src.save(k);
        }
      });
      await _taskEdit((src) async {
        for (final k in origTasks) {
          await src.saveTask(k);
        }
      });
      error = message;
      notifyListeners();
    }

    if (kidNotes.isNotEmpty) {
      await _edit((src) async {
        for (final k in kidNotes) {
          await src.save(k);
        }
      });
      if (error != null) {
        final e = error!;
        error = null;
        await rollback(e);
        return;
      }
    }
    if (kidTasks.isNotEmpty) {
      await _taskEdit((src) async {
        for (final k in kidTasks) {
          await src.saveTask(k);
        }
      });
      if (error != null) {
        final e = error!;
        error = null;
        await rollback(e);
        return;
      }
    }
    if (kidEvents.isNotEmpty) {
      await _eventEdit((src) async {
        for (final k in kidEvents) {
          await src.saveEvent(k);
        }
      });
      if (error != null) {
        final e = error!;
        error = null;
        await rollback(e);
        return;
      }
    }
    // Items filed under the project are unassigned by the delete; Undo files
    // them again.
    final filed = [
      for (final i in _inboxNotes.values.map(InboxItem.fromNote))
        if (i.projectUid == uid) i.uid,
    ];
    // The project's own comment thread goes with it; Undo re-creates it.
    final thread = [
      for (final n in _threadNotes)
        if (isCommentNote(n) && Comment.fromNote(n).targetUid == uid)
          n.copyWith(),
    ];
    // Its status updates go with it too; Undo saves them again.
    final updates = [
      for (final n in updateNotes)
        if (n.parentUid == uid) n.copyWith(),
    ];
    await deleteNote(uid);
    if (error != null) return;
    if (updates.isNotEmpty) {
      await _edit((src) async {
        for (final n in updates) {
          await src.delete(n.uid);
        }
      });
      if (error != null) return;
    }
    // One Undo puts the folder and everything that was under it back. The
    // children went to the top level, so they are saved again under the
    // project rather than left there.
    // Only children still sitting at the top level come back, and as they are
    // now: a later edit, delete or move is left alone.
    final noteIds = {for (final k in kidNotes) k.uid};
    final taskIds = {for (final k in kidTasks) k.uid};
    final eventIds = {for (final k in kidEvents) k.uid};
    _postUndo('Deleted "${project.summary}"', () async {
      final backNotes = [
        for (final n in notes)
          if (noteIds.contains(n.uid) && n.parentUid == home) n,
      ];
      await _edit((src) async {
        if (tree.find(uid) == null) await src.save(project);
        for (final k in backNotes) {
          await src.save(k.copyWith(parentUid: uid));
        }
      });
      if (error != null) return;
      final have = {
        for (final n in _threadNotes) n.uid,
        for (final n in updateNotes) n.uid,
      };
      final lost = [
        for (final n in [...thread, ...updates])
          if (!have.contains(n.uid)) n,
      ];
      if (lost.isNotEmpty) {
        await _edit((src) async {
          for (final n in lost) {
            await src.save(n);
          }
        });
        if (error != null) return;
      }
      for (final id in filed) {
        // Only items still in no project: a later assignment is left alone.
        final n = _inboxNotes[id];
        if (n != null && InboxItem.fromNote(n).projectUid == null) {
          await setInboxProject(id, uid);
        }
      }
      final backTasks = [
        for (final k in tasks)
          if (taskIds.contains(k.uid) && k.parentUid == home) k,
      ];
      if (backTasks.isNotEmpty) {
        await _taskEdit((src) async {
          for (final k in backTasks) {
            await src.saveTask(k.copyWith(parentUid: uid));
          }
        });
        if (error != null) return;
      }
      final backEvents = [
        for (final k in events)
          if (eventIds.contains(k.uid) && k.parentUid == home) k,
      ];
      if (backEvents.isNotEmpty) {
        await _eventEdit((src) async {
          for (final k in backEvents) {
            await src.saveEvent(k.copyWith(parentUid: uid));
          }
        });
      }
    });
  }

  /// Adds a note (a child of [parentUid] if given) and selects it.
  Future<void> addNote(
    String title, {
    String? parentUid,
    String? status,
    bool inTab = false,
    bool personal = false,
    bool card = false,
  }) async {
    final t = title.trim();
    if (t.isEmpty) return;
    // Nothing loose under a Projects container (same rule as tasks/events),
    // and nothing at the top level: it goes into General.
    final pn = parentUid == null ? null : tree.find(parentUid)?.note;
    var parent = pn != null && isProjectsContainer(pn) ? null : parentUid;
    if (parent == null) {
      final (ok, general) = await _looseParent();
      if (!ok) return;
      parent = general;
    }
    final now = DateTime.now().toUtc();
    final n = Note(
      uid: newUid(),
      summary: t,
      parentUid: parent,
      categories: [if (card) cardTag],
      created: now,
      lastModified: now,
    );
    final st = status ?? (card ? cardDefaultStatus : null);
    if (st != null) {
      final p = PlanItem.fromNote(n)..setStatus(st);
      p.apply();
    }
    await _save(n);
    if (error == null) {
      if (inTab) {
        openNoteTab(n.uid);
      } else {
        await guarded(() => select(n.uid));
      }
    }
  }

  // --- Project status updates ---

  /// The open Space's status updates (`kind-update` notes), kept apart from
  /// [notes] so no list, board, search or inbox shows them as notes.
  List<Note> get updateNotes => session.updateNotes;

  /// Posts a status update on [projectUid] with [health] (`on-track`,
  /// `at-risk` or `off-track`) and [text], by [actorName]. One Undo removes
  /// it again. False when nothing was written.
  Future<bool> postUpdate(String projectUid, String health, String text) async {
    if (!editable || parseHealth(health) == null) return false;
    final who = cleanName(actorName) ?? 'tm';
    final now = DateTime.now().toUtc();
    final uid = newUid();
    final n = Note(
      uid: uid,
      summary: updateTitle,
      description: formatUpdateBody(health, text),
      parentUid: projectUid,
      categories: [updateTag],
      created: now,
      lastModified: now,
    );
    stampCreator(n.extraLines, who, 'human');
    error = null;
    await _save(n);
    if (error != null) return false;
    _postUndo('Posted status update', () => _edit((src) => src.delete(uid)));
    return true;
  }

  /// Who wrote update [n] (its recorded creator, else the viewer).
  String updateAuthor(Note n) => creatorOf(n.extraLines) ?? meName;

  /// Recent changes across the workspace's projects (every item in some
  /// project), newest first, at most [limit].
  List<ActivityEntry> workspaceActivity({int limit = 8}) {
    final ix = projectIndex;
    return _withUpdates(
      activityFeed([
        for (final n in notes)
          if (ix.projectOf(n.uid) != null) n,
        for (final t in tasks)
          if (ix.projectOf(t.uid) != null) t,
        for (final e in events)
          if (ix.projectOf(e.uid) != null) e,
      ], limit: limit),
      ix.isProject,
      limit,
    );
  }

  // --- Tasks ---
  //
  // Tasks (VTODO) live in the same server collection as the notes of a Space
  // but in their own store and sync engine. They load with the notes, sync in
  // the same pass ([sync]) and fail separately: a task problem is shown in
  // [taskError] and the sync message, never as [error], and never touches
  // the notes. A Space with no tasks behaves exactly as before.

  /// The open Space's tasks (all, including completed and cancelled).
  List<Task> get tasks => session.tasks;
  set tasks(List<Task> v) => session.tasks = v;

  /// A non-fatal task problem (unreadable store, failed task sync); null
  /// when fine. Notes are unaffected by it.
  String? get taskError => session.taskError;
  set taskError(String? v) => session.taskError = v;

  /// The task tag filter (not saved): Home's Board applies it to its task
  /// cards. The folder is the one Home scope ([scopeUid]), shared with
  /// notes, Day and Today.
  String? get taskTagFilter => session.taskTagFilter;
  set taskTagFilter(String? v) => session.taskTagFilter = v;

  void setTaskTagFilter(String? tag) {
    taskTagFilter = taskTagFilter == tag ? null : tag;
    notifyListeners();
  }

  /// True when [t] sits under [uid] (a folder, note or task) at any depth.
  bool taskIsUnder(Task t, String uid) =>
      projectIndex.isUnder(t.parentUid, uid);

  /// True when [e] sits under [uid] (a folder, note or task) at any depth.
  bool eventIsUnder(Event e, String uid) =>
      projectIndex.isUnder(e.parentUid, uid);

  /// Whether task [t] is in the open scope. With no scope (Personal) that is
  /// the loose, individual tasks only: nothing inside a project, and only
  /// those [isMine] says are the user's (project tasks join Personal later,
  /// when they are specifically assigned to the user).
  bool taskInScope(Task t) => scopeUid == null
      ? (!inProjectsLayer(t.uid) && isMine(t))
      : taskIsUnder(t, scopeUid!);

  /// Whether event [e] is in the open scope; Personal means loose events
  /// only, as for [taskInScope].
  bool eventInScope(Event e) => scopeUid == null
      ? (!inProjectsLayer(e.uid) && isMine(e))
      : eventIsUnder(e, scopeUid!);

  /// The events in the open scope, for Home Day and the Today cards.
  List<Event> get scopedEvents => [
    for (final e in events)
      if (eventInScope(e)) e,
  ];

  /// Tasks in the open scope, whatever the tag and status filters say (the
  /// project Overview counts and lists them).
  List<Task> get scopedTasks => [
    for (final t in tasks)
      if (taskInScope(t)) t,
  ];

  /// Tasks completed this week (from Monday; a cancelled one is not done):
  /// the Overview's done tile.
  List<Task> doneThisWeek([DateTime? now]) => doneThisWeekIn(scopeUid, now);

  /// Tasks completed this week in [scope] (a folder at any depth; null means
  /// the whole Space). The one counting rule behind the Overview's done tile
  /// and Home's Space-wide one.
  List<Task> doneThisWeekIn(String? scope, [DateTime? now]) {
    final n = now ?? DateTime.now();
    final today = wallDay(wallNow(n));
    final monday = today.subtract(Duration(days: today.weekday - 1));
    return [
      for (final t in tasks)
        if ((scope == null || taskIsUnder(t, scope)) &&
            t.isCompleted &&
            t.completed != null &&
            !wallDay(wallNow(t.completed!)).isBefore(monday))
          t,
    ];
  }

  /// Personal tasks past due: Home's Overdue tile. Project tasks count only
  /// once assigned to you (not built yet).
  List<Task> personalOverdue([DateTime? now]) {
    final n = now ?? DateTime.now();
    return [
      for (final t in personalOpenTasks(n))
        if (isTaskOverdue(t, n)) t,
    ];
  }

  /// Personal tasks completed this week (from Monday): Home's Done tile.
  List<Task> personalDoneThisWeek([DateTime? now]) => [
    for (final t in doneThisWeekIn(null, now))
      if (!inProjectsLayer(t.uid) && isMine(t)) t,
  ];

  /// Tasks after the Tasks view's tag filter and [scope]. A null scope is
  /// Personal (loose, mine only); [wholeSpace] ignores the scope entirely,
  /// as Home's workspace Board does.
  List<Task> filteredTasksIn({String? scope, bool wholeSpace = false}) => [
    for (final t in tasks)
      if ((taskTagFilter == null || t.categories.contains(taskTagFilter)) &&
          (wholeSpace ||
              (scope == null
                  ? !inProjectsLayer(t.uid) && isMine(t)
                  : taskIsUnder(t, scope))))
        t,
  ];

  /// Tasks after the Tasks view's tag filter and the open scope (the status
  /// filter is the caller's: see [TaskListFilter]).
  List<Task> get filteredTasks => filteredTasksIn(scope: scopeUid);

  /// The task a search hit asked for.
  String? get selectedTaskUid => session.selectedTaskUid;
  set selectedTaskUid(String? v) => session.selectedTaskUid = v;

  /// Tasks can be written only in a Space (the read-only dev feed rejects).
  bool get tasksEditable => source is SpaceNoteSource && supportsTasks;

  Future<void> _loadTasks(NoteSource src) => session.loadTasks(
    src,
    supportsTasks: () => supportsTasks,
    setTasks: _setTasks,
    dropCaches: _dropCaches,
  );

  void _setTasks(List<Task> loaded) {
    session.applyTasks(loaded);
    _dropCaches();
    _taskDrafts.removeWhere((u, _) => !tasks.any((t) => t.uid == u));
    if (selectedTaskUid != null && _taskById(selectedTaskUid!) == null) {
      selectedTaskUid = null;
    }
    if (peekUid != null && findItem(peekUid!) == null) _setPeek(null);
    if (_tabsLoaded) _pruneTabs();
    _pruneSelection();
    if (taskTagFilter != null && !taskTags.contains(taskTagFilter)) {
      taskTagFilter = null;
    }
    if (scopeUid != null && tree.find(scopeUid!) == null) scopeUid = null;
  }

  /// Drops picked items that no longer exist (deleted, moved to another
  /// Space, a sync that removed them). Callers notify.
  void _pruneSelection() {
    if (session.notesLoaded && session.tasksLoaded) {
      bulk.retain((u) => findItem(u) != null);
    }
  }

  Task? _taskById(String uid) => session.taskById(uid);

  Task? taskById(String uid) => _taskById(uid);

  Set<String> _allDraftUids() => {
    ..._drafts.keys,
    ..._taskDrafts.keys,
    ..._eventDrafts.keys,
  };

  /// The item (a [Note], a [Task] or an [Event]) with this uid, or null.
  /// Parents of tasks may be any of them.
  Object? findItem(String uid) => session.findItem(uid);

  /// The one "is this mine" seam Home and the Personal lists read: an item
  /// with no assignee is the user's own (so stored data needs no migration),
  /// and so is one assigned to [meName]; one assigned to anyone else is not.
  /// The inbox "For me" filter is separate: it means items addressed to me.
  bool isMine(Object item) => assignedToMe(_extraLines(item), meName);

  /// The user's own name: the one assignments to "me" use, and the inbox
  /// recipient of this app.
  String get meName => cleanName(actorName) ?? defaultActor;

  /// Items the open workspace holds that are explicitly assigned to
  /// [meName]: unlike [isMine], unassigned items are left out. A project's
  /// items are included, wherever they sit; Home's "Assigned to me" card
  /// reads this.
  List<Task> get assignedToMeTasks => [
    for (final t in tasks)
      if (!t.isClosed && assigneeOfItem(t) == meName) t,
  ]..sort((a, b) => compareTasks(a, b, DateTime.now()));

  /// Notes assigned to [meName], newest change first; the machinery notes
  /// (folders, saved views, comments and inbox items, the Personal
  /// container) are not items of the user's own list.
  List<Note> get assignedToMeNotes =>
      [
        for (final n in notes)
          if (!isFolder(n) &&
              !isViewNote(n) &&
              !isThreadNote(n) &&
              assigneeOfItem(n) == meName)
            n,
      ]..sort(
        (a, b) => (b.lastModified ?? b.dtstamp).compareTo(
          a.lastModified ?? a.dtstamp,
        ),
      );

  /// The next occurrence (today or later) of each event assigned to
  /// [meName], soonest first. Cancelled events, cancelled single instances of
  /// a recurring event and events whose next occurrence ended before today
  /// are left out. The window is a day boundary, not the current instant, so
  /// an instance that ended earlier today still shows (as Home's label reads
  /// the day): "waits on me" at the day's granularity. A recurring event
  /// expands the same way Home's calendar card does, so a row shows its next
  /// start, not the start of its series.
  ///
  /// [now] is the clock Home passes in, so the day boundary matches the
  /// labels rendered next to it.
  List<EventOccurrence> assignedToMeEvents([DateTime? now]) {
    final today = wallDay(wallNow(now ?? DateTime.now()));
    final out = <EventOccurrence>[];
    for (final e in events) {
      if (e.isCancelled || assigneeOfItem(e) != meName) continue;
      final next = _nextEventOccurrence(e, today);
      if (next != null) out.add(next);
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  /// The first occurrence of [e] that is not cancelled and ends [today] or
  /// later, or null when none is left. The window widens until one is found,
  /// so a sparse series (a yearly event far out) is not missed while a
  /// frequent one is not expanded farther than needed.
  static EventOccurrence? _nextEventOccurrence(Event e, DateTime today) {
    for (final days in const [7, 30, 366, 3660]) {
      final o = e
          .occurrences(today, today.add(Duration(days: days)))
          .where((o) => !o.isCancelled)
          .firstOrNull;
      if (o != null) return o;
    }
    return null;
  }

  /// Who [item] (a note, task or event) is assigned to, or null.
  String? assigneeOfItem(Object item) => assigneeOf(_extraLines(item));

  /// Names the Assignee picker offers: me, then every actor seen as a
  /// creator, comment author or assignee in the open Space, sorted.
  List<String> get assigneeNames {
    final out = <String>{meName};
    void scan(List<String> lines) {
      final c = creatorOf(lines), a = assigneeOf(lines);
      if (c != null) out.add(c);
      if (a != null) out.add(a);
    }

    for (final n in notes) {
      if (!isViewNote(n) && !isThreadNote(n)) scan(n.extraLines);
    }
    for (final t in tasks) {
      scan(t.extraLines);
    }
    for (final e in events) {
      scan(e.extraLines);
    }
    for (final n in _threadNotes) {
      if (isCommentNote(n)) {
        final c = cleanName(Comment.fromNote(n).author);
        if (c != null) out.add(c);
      }
    }
    return out.toList()..sort();
  }

  /// Assigns note, task or event [uid] to [name] (null or empty clears it),
  /// with Undo. Assigning opens an inbox item for the new assignee (reason
  /// assigned, from me, pointing at the item, in its project if any);
  /// assigning to [meName] opens one too, as a reminder. Changing or clearing
  /// closes the previous assignee's open one. False when nothing was written
  /// (the reason is [error]).
  Future<bool> setAssignee(
    String uid,
    String? name, {
    bool undoable = true,
    bool syncInbox = true,
  }) async {
    final item = findItem(uid);
    if (item == null || !editable) return false;
    String? next;
    try {
      next = validAssignee(name);
      if (next == 'me') next = meName;
    } on FormatException catch (e) {
      error = e.message;
      notifyListeners();
      return false;
    }
    final prev = assigneeOf(_extraLines(item));
    final title = _titleOf(uid);
    error = null;
    if (prev != next) {
      switch (item) {
        case Note n:
          final copy = n.copyWith();
          setAssigneeLine(copy.extraLines, next);
          await _save(copy);
        case Task t:
          final copy = t.copyWith();
          setAssigneeLine(copy.extraLines, next);
          await _taskEdit((src) => src.saveTask(copy));
        case Event e:
          final copy = e.copyWith();
          setAssigneeLine(copy.extraLines, next);
          await _eventEdit((src) => src.saveEvent(copy));
        default:
          return false;
      }
      if (error != null) return false;
    }
    // The same name again writes nothing, but runs the plan: it closes an
    // item left open for another name and duplicates, which is how a lost
    // close gets repaired. Nothing to undo then (no assignment changed).
    final inbox = syncInbox
        ? await _syncAssignInbox(uid, title, prev, next)
        : (<String>[], null, null);
    if (undoable && prev != next) {
      _postUndo(
        next == null ? 'Unassigned "$title"' : 'Assigned "$title" to @$next',
        // An exact restore: the previous assignee's items come back, and the
        // new assignee's reminder goes (the one made here, or the one that
        // was already open for them and kept, so it cannot outlive the
        // undo).
        () async {
          if (!await setAssignee(
            uid,
            prev,
            undoable: false,
            syncInbox: false,
          )) {
            return;
          }
          if (!inboxEditable) return;
          final now = _utcNow();
          await _edit((src) async {
            for (final id in inbox.$1) {
              final n = _inboxNotes[id];
              if (n != null) {
                await src.save(n.copyWith(status: 'DRAFT', lastModified: now));
              }
            }
            final made = inbox.$2;
            if (made != null && _inboxNotes.containsKey(made)) {
              await src.delete(made);
            }
            final kept = inbox.$3;
            if (kept != null) {
              final n = _inboxNotes[kept];
              if (n != null) {
                await src.save(n.copyWith(status: 'FINAL', lastModified: now));
              }
            }
          });
        },
      );
    }
    return error == null;
  }

  /// The inbox side of an assignment change (see [setAssignee]), following
  /// [planAssignInbox]. Returns the uids of the items it closed, of the one it
  /// opened and of the existing one it kept for the new assignee, for Undo.
  Future<(List<String>, String?, String?)> _syncAssignInbox(
    String uid,
    String title,
    String? prev,
    String? next,
  ) async {
    if (!inboxEditable) return (<String>[], null, null);
    final plan = planAssignInbox(
      items: [for (final n in _inboxNotes.values) InboxItem.fromNote(n)],
      targetUid: uid,
      prev: prev,
      next: next,
    );
    if (plan.isEmpty) return (plan.close, null, plan.kept);
    final me = meName;
    final now = _utcNow();
    final project = projectIndex.projectOf(uid)?.uid;
    final madeUid = plan.open ? newUid() : null;
    await _edit((src) async {
      for (final id in plan.close) {
        final n = _inboxNotes[id];
        if (n != null) {
          await src.save(n.copyWith(status: 'FINAL', lastModified: now));
        }
      }
      if (madeUid != null) {
        await src.save(
          buildInboxNote(
            uid: madeUid,
            title: assignNoticeTitle(
              actor: me,
              recipient: next!,
              itemTitle: title,
            ),
            body: '',
            recipient: next,
            from: me,
            reason: InboxReason.assigned,
            targetUid: uid,
            projectUid: project,
            now: now,
          ),
        );
      }
    });
    return (plan.close, madeUid, plan.kept);
  }

  // Selectors. [now] defaults to the current time (tests pass their own).

  /// Open tasks (not completed, not cancelled) in the open scope: overdue
  /// first, then by due date, priority, title.
  List<Task> openTasks([DateTime? now]) => scopeUid == null
      ? [
          for (final t in openTasksIn(null, now))
            if (taskInScope(t)) t,
        ]
      : openTasksIn(scopeUid, now);

  /// Open tasks in [scope] (a folder at any depth; null means the whole
  /// Space), ordered as [openTasks]. The one counting rule behind the
  /// Overview's tiles and Home's Space-wide ones.
  List<Task> openTasksIn(String? scope, [DateTime? now]) {
    final n = now ?? DateTime.now();
    return [
      for (final t in tasks)
        if (!t.isClosed && (scope == null || taskIsUnder(t, scope))) t,
    ]..sort((a, b) => compareTasks(a, b, n));
  }

  /// Open tasks past due in the open scope (see [isTaskOverdue] for how zoned
  /// times are treated), most overdue first.
  List<Task> overdueTasks([DateTime? now]) {
    final n = now ?? DateTime.now();
    return [
      for (final t in openTasks(n))
        if (isTaskOverdue(t, n)) t,
    ];
  }

  /// Open tasks due on the user's current day, not yet past due.
  List<Task> dueTodayTasks([DateTime? now]) {
    final n = now ?? DateTime.now();
    return [
      for (final t in openTasks(n))
        if (isTaskDueToday(t, n) && !isTaskOverdue(t, n)) t,
    ];
  }

  /// Completed tasks, latest completion first.
  List<Task> completedTasks() =>
      [
        for (final t in tasks)
          if (t.isCompleted) t,
      ]..sort(
        (a, b) => (b.completed ?? b.lastModified ?? DateTime(0)).compareTo(
          a.completed ?? a.lastModified ?? DateTime(0),
        ),
      );

  /// Tasks directly under [parentUid] (a note or a task). Null gives the top
  /// level: no parent, or a parent that does not exist (a missing parent
  /// falls back to the top level, as for notes). Open tasks first.
  List<Task> tasksByParent(String? parentUid, [DateTime? now]) {
    final n = now ?? DateTime.now();
    bool top(Task t) => t.parentUid == null || findItem(t.parentUid!) == null;
    return [
      for (final t in tasks)
        if (parentUid == null ? top(t) : t.parentUid == parentUid) t,
    ]..sort((a, b) {
      if (a.isClosed != b.isClosed) return a.isClosed ? 1 : -1;
      return compareTasks(a, b, n);
    });
  }

  /// Tags used on tasks (without the `status-`/`kind-` markers), sorted.
  List<String> get taskTags => ({
    for (final t in tasks)
      for (final c in t.categories)
        if (!c.startsWith('status-') && !c.startsWith('kind-')) c,
  }.toList()..sort());

  /// The user-facing tags of [t] (no `status-`/`kind-` markers).
  List<String> taskTagsOf(Task t) => plainTags(t.categories);

  /// The user-facing tags of [n] (no `status-`/`kind-` markers).
  List<String> noteTagsOf(Note n) => plainTags(n.categories);

  /// Sets a note's labels, with Undo (the board card's labels picker).
  Future<bool> updateNoteTags(String uid, List<String> tags) async {
    final n = tree.find(uid)?.note;
    if (n == null || !editable) return false;
    final before = plainTags(n.categories);
    await updateNote(uid, tags: tags);
    if (error != null) return false;
    if (!listEquals(before, plainTags(tags))) {
      _postUndo(
        'Labels of "${n.summary}" changed',
        () => _restoreNoteTags(uid, before),
      );
    }
    return true;
  }

  Future<void> _restoreNoteTags(String uid, List<String> tags) async {
    final n = tree.find(uid)?.note;
    if (n == null) return;
    await updateNote(uid, tags: tags);
  }

  /// Moves note [uid] under [parentUid] (null: the top level), with Undo (the
  /// belongs-to row). False when the Space is read-only, the note is already
  /// there, or the move would put it inside itself or a descendant.
  Future<bool> setNoteParent(String uid, String? parentUid) async {
    final n = tree.find(uid)?.note;
    if (n == null || !editable) return false;
    final before = n.parentUid;
    if (before == parentUid) return true;
    if (!await moveNote(uid, parentUid)) return false;
    _postUndo(
      'Moved "${n.summary}"',
      () => _restoreItem(uid, setParent: true, parentUid: before),
    );
    return true;
  }

  /// Title of the nearest folder above item [uid], or null at the top level.
  String? folderNameOf(String uid) {
    var cur = switch (findItem(uid)) {
      Task t => t.parentUid,
      Note n => n.parentUid,
      _ => null,
    };
    for (var i = 0; cur != null && i <= tasks.length + notes.length; i++) {
      final item = findItem(cur);
      if (item is Note && AppState.isFolder(item)) return item.summary;
      cur = item is Task
          ? item.parentUid
          : item is Note
          ? item.parentUid
          : null;
    }
    return null;
  }

  bool isOverdue(Task t, [DateTime? now]) =>
      isTaskOverdue(t, now ?? DateTime.now());

  /// Why task [uid] cannot be completed, or null when it can.
  String? taskCompletionBlockerFor(String uid) {
    final t = _taskById(uid);
    return t == null ? null : taskCompletionBlocker(t);
  }

  /// True when task [uid] may sit under [parentUid] (null: the top level):
  /// the parent exists as a note or a task and is not the task itself or
  /// one of its descendants.
  bool canMoveTask(String uid, String? parentUid) {
    if (_taskById(uid) == null) return false;
    if (parentUid == null) return true;
    if (parentUid == uid || findItem(parentUid) == null) return false;
    // Walk up from the new parent through tasks and notes: meeting the task
    // itself would make a loop.
    var cur = parentUid;
    for (var i = 0; i <= tasks.length + notes.length; i++) {
      if (cur == uid) return false;
      final t = _taskById(cur);
      final next = t != null ? t.parentUid : tree.find(cur)?.note.parentUid;
      if (next == null) return true;
      cur = next;
    }
    return false;
  }

  /// Saves, reloads the tasks and syncs. False (with [error] set when the
  /// cause is the Space) if nothing was saved.
  Future<bool> _taskEdit(
    Future<void> Function(SpaceNoteSource src) change,
  ) async {
    final r = await session.editTasks(change, apply: _setTasks);
    if (r.stale) return r.ok;
    notifyListeners();
    if (r.ok && connected) sync();
    return r.ok;
  }

  /// Adds a task and returns its uid, or null (empty title, read-only Space,
  /// failure). [tags] never carry `status-`/`kind-` markers.
  Future<String?> addTask(
    String title, {
    String? description,
    String? parentUid,
    ICalDate? due,
    int? priority,
    List<String> tags = const [],
    bool personal = false,
    String? assignee,
    bool assignToMe = true,
  }) async {
    final t = title.trim();
    if (t.isEmpty) return null;
    // [personal] (a global create, the Inbox's File as) skips the open scope
    // and files into General.
    var parent = personal && parentUid == null
        ? null
        : _parentOrScope(parentUid);
    if (parent == null) {
      final (ok, general) = await _looseParent();
      if (!ok) return null;
      parent = general;
    }
    final now = DateTime.now().toUtc();
    final task = Task(
      uid: newUid(),
      summary: t,
      description: description ?? '',
      status: 'NEEDS-ACTION',
      due: due,
      priority: priority,
      parentUid: parent,
      categories: plainTags(tags),
      created: now,
      lastModified: now,
    );
    // A task made in the app is assigned to its creator unless [assignee] says
    // otherwise (or [assignToMe] is off: left unassigned). The line is written
    // with the task, so no inbox reminder is opened for the creator's own task.
    final who = assignee ?? (assignToMe ? meName : null);
    if (who != null) setAssigneeLine(task.extraLines, who);
    final saved = await _taskEdit((src) => src.saveTask(task));
    if (saved && parent != null) {
      _lastTaskParent = (space: currentSpaceId ?? '', uid: parent);
    }
    return saved ? task.uid : null;
  }

  /// The parent (a project, folder, card or note) the last task made in the
  /// app was filed under: the default destination of "New task" in the My work
  /// Tasks view. Kept for the session only.
  ({String space, String uid})? _lastTaskParent;

  /// The last task parent when it was in Space [spaceId] (and still exists
  /// there), else null: a parent never carries over to another Space.
  String? lastTaskParentIn(String? spaceId) {
    final l = _lastTaskParent;
    if (l == null || l.space != (spaceId ?? '')) return null;
    return findItem(l.uid) == null ? null : l.uid;
  }

  /// Whether the main pane shows Home (Today, My issues or Inbox), the page the
  /// header switcher belongs to.
  bool get showsMyWork =>
      !noSpace &&
      !mainIsPage &&
      activeTab == null &&
      mainProjectUid == null &&
      (workspacePage == null || workspacePage == WorkspacePage.myWork);

  /// Whether the main pane shows a workspace page (Overview, Tasks, Calendar,
  /// Notes), the page its header switcher belongs to.
  bool get showsWorkspaceSwitcher =>
      !noSpace &&
      !mainIsPage &&
      activeTab == null &&
      mainProjectUid == null &&
      workspacePage != null &&
      workspacePage != WorkspacePage.myWork;

  /// A Due bucket the Today page's counts ask My issues to show: the next
  /// My issues view opens grouped by Due and filtered to it, then forgets it.
  DueBucket? takeMyIssuesDue() {
    final b = _myIssuesDue;
    _myIssuesDue = null;
    return b;
  }

  DueBucket? _myIssuesDue;

  /// Opens Home on My issues, filtered to [due] when given.
  void showMyIssues({DueBucket? due}) {
    _myIssuesDue = due;
    if (_myWorkTab == MyWorkTab.tasks && due != null) {
      // The view is already up: remount it so it takes the filter.
      _myIssuesKey++;
    }
    _myWorkTab = MyWorkTab.tasks;
    inboxDetailUid = null;
    notifyListeners();
  }

  /// Changes when My issues must start over with a new Due filter.
  int get myIssuesKey => _myIssuesKey;
  int _myIssuesKey = 0;

  /// Which part of Home shows: the Today page or the Tasks view.
  MyWorkTab get myWorkTab => _myWorkTab;
  MyWorkTab _myWorkTab = MyWorkTab.today;
  void setMyWorkTab(MyWorkTab tab) {
    if (_myWorkTab == tab) return;
    _myWorkTab = tab;
    inboxDetailUid = null;
    notifyListeners();
  }

  /// [parentUid] when it exists, else the open scope folder (new items go
  /// under the scope, so a project's items stay in the project).
  /// Where a new item with [parentUid] is saved: that item, else the open
  /// project or folder scope, else the top level.
  String? parentOrScope(String? parentUid) => _parentOrScope(parentUid);

  String? _parentOrScope(String? parentUid) {
    if (parentUid != null && findItem(parentUid) != null) {
      // A Projects container takes no loose items (they would be invisible).
      final pn = tree.find(parentUid)?.note;
      return pn != null && isProjectsContainer(pn) ? null : parentUid;
    }
    if (parentUid == null && scopeUid != null) {
      final sc = tree.find(scopeUid!)?.note;
      // A Projects container is no place for loose items: they would be
      // invisible on the Projects panel. Treat it as no scope.
      if (sc != null && !isProjectsContainer(sc)) return scopeUid;
    }
    return null;
  }

  /// Changes a task. Only what is passed changes; [setParent], [setDue],
  /// [setStart] and [setPriority] say that a null value means "clear". A
  /// parent move that is not valid (see [canMoveTask]) is dropped and the rest
  /// saves. Returns false when nothing was saved.
  Future<bool> updateTask(
    String uid, {
    String? title,
    String? description,
    List<String>? tags,
    bool setParent = false,
    String? parentUid,
    bool setDue = false,
    ICalDate? due,
    bool setStart = false,
    ICalDate? start,
    bool setPriority = false,
    int? priority,
  }) async {
    final t = _taskById(uid);
    if (t == null) return false;
    final sum = title?.trim();
    if (sum != null && sum.isEmpty) return false;
    final move = setParent && canMoveTask(uid, parentUid);
    final copy = t.copyWith(
      summary: sum,
      description: description,
      parentUid: move ? parentUid : null,
      clearParent: move && parentUid == null,
      due: setDue ? due : null,
      clearDue: setDue && due == null,
      dtstart: setStart ? start : null,
      clearStart: setStart && start == null,
      priority: setPriority ? priority : null,
      clearPriority: setPriority && priority == null,
    );
    if (tags != null) {
      copy.categories = [
        ...t.categories.where(
          (c) => c.startsWith('status-') || c.startsWith('kind-'),
        ),
        ...plainTags(tags),
      ];
    }
    return _taskEdit((src) => src.saveTask(copy));
  }

  /// Completes ([done] true) or reopens task [uid]. A repeating task cannot
  /// be completed yet ([taskCompletionBlockerFor] says why): this returns
  /// false and changes nothing. Reopening is always allowed.
  /// Posts an Undo that restores the previous status and completion stamp
  /// unless [undoable] is false. (A repeating task is never completed here,
  /// so no recurrence is advanced and there is nothing more to restore.)
  Future<bool> setTaskDone(
    String uid,
    bool done, {
    bool undoable = true,
  }) async {
    final t = _taskById(uid);
    if (t == null) return false;
    if (done && taskCompletionBlocker(t) != null) return false;
    // Reopening also applies to a cancelled task.
    if (done ? t.isCompleted : !t.isClosed) return false;
    final beforeState = _TaskStatusState(t);
    final title = t.summary;
    final copy = t.copyWith();
    if (done) {
      copy.complete(DateTime.now());
    } else {
      copy.reopen();
    }
    final setState = _TaskStatusState(copy);
    final ok = await _taskEdit((src) => src.saveTask(copy));
    if (ok && undoable) {
      _postUndo(done ? 'Completed "$title"' : 'Reopened "$title"', () async {
        final cur = _taskById(uid);
        if (cur == null) {
          reportNotSaved('Undo skipped: "$title" no longer exists');
        } else if (!_sameStatusState(cur, setState)) {
          reportNotSaved('Undo skipped: "$title" changed since');
        } else {
          await _restoreItem(uid, setStatus: true, taskState: beforeState);
        }
      });
    }
    return ok;
  }

  /// Whether [t] still has the status and completion stamp [s] recorded.
  static bool _sameStatusState(Task t, _TaskStatusState s) =>
      t.status == s.status && t.completed == s.completed;

  /// Flips completion: complete an open task, reopen a closed one.
  Future<bool> toggleTask(String uid) async {
    final t = _taskById(uid);
    return t == null ? false : setTaskDone(uid, !t.isClosed);
  }

  /// Moves a task to a board status word (`todo`, `doing`, `done`, ...);
  /// `done` follows the same repeating-task rule as [setTaskDone].
  Future<bool> setTaskStatus(
    String uid,
    String word, {
    bool undoable = true,
  }) async {
    final t = _taskById(uid);
    if (t == null) return false;
    if (word == 'done' && taskCompletionBlocker(t) != null) return false;
    final before = t.boardStatus;
    final beforeState = _TaskStatusState(t);
    final title = t.summary;
    final copy = t.copyWith()..setBoardStatus(word, DateTime.now());
    final ok = await _taskEdit((src) => src.saveTask(copy));
    if (ok && undoable && before != word) {
      _postUndo(
        'Moved "$title" to $word',
        () => _restoreItem(uid, setStatus: true, taskState: beforeState),
      );
    }
    return ok;
  }

  /// Sets a task's priority (a [priority] of null clears it), with Undo.
  Future<bool> setTaskPriority(String uid, int? priority) async {
    final t = _taskById(uid);
    if (t == null) return false;
    final before = t.priority;
    final title = t.summary;
    final ok = await updateTask(uid, setPriority: true, priority: priority);
    if (ok && before != priority) {
      _postUndo(
        _priorityLabel(title, _priorityWordOf(priority)),
        () => _restoreItem(uid, setPriority: true, priorityInt: before),
      );
    }
    return ok;
  }

  static String? _priorityWordOf(int? p) {
    if (p == null || p <= 0) return null;
    return p <= 4
        ? 'high'
        : p == 5
        ? 'medium'
        : 'low';
  }

  /// Sets a task's due date (null clears it), with Undo.
  Future<bool> setTaskDue(String uid, ICalDate? due) async {
    final t = _taskById(uid);
    if (t == null) return false;
    final before = t.due;
    final title = t.summary;
    final ok = await updateTask(uid, setDue: true, due: due);
    if (ok && before != due) {
      _postUndo(
        due == null
            ? 'Due date of "$title" cleared'
            : 'Due date of "$title" changed',
        () => _restoreItem(uid, setDue: true, due: before),
      );
    }
    return ok;
  }

  /// Sets when a task starts (null clears it), with Undo.
  Future<bool> setTaskStart(String uid, ICalDate? start) async {
    final t = _taskById(uid);
    if (t == null) return false;
    final before = t.dtstart;
    final dueBefore = t.due;
    final title = t.summary;
    // A start after the due date carries the due date along, as an event's
    // end follows its start.
    final dueNow = dueAfterStart(dueBefore, start);
    final moveDue = dueNow != dueBefore;
    final ok = await updateTask(
      uid,
      setStart: true,
      start: start,
      setDue: moveDue,
      due: moveDue ? dueNow : null,
    );
    if (ok && before != start) {
      _postUndo(
        start == null
            ? 'Start date of "$title" cleared'
            : 'Start date of "$title" changed',
        () => _restoreItem(
          uid,
          setStart: true,
          start: before,
          setDue: moveDue,
          due: dueBefore,
        ),
      );
    }
    return ok;
  }

  /// Moves a task under another note or task (null is the top level), with
  /// Undo. A move [canMoveTask] rejects changes nothing and returns false.
  Future<bool> setTaskParent(String uid, String? parentUid) async {
    final t = _taskById(uid);
    if (t == null) return false;
    if (!canMoveTask(uid, parentUid)) return false;
    final before = t.parentUid;
    final title = t.summary;
    final ok = await updateTask(uid, setParent: true, parentUid: parentUid);
    if (ok && before != parentUid) {
      _postUndo(
        parentUid == null
            ? 'Moved "$title" to the top level'
            : 'Moved "$title"',
        () => _restoreItem(uid, setParent: true, parentUid: before),
      );
    }
    return ok;
  }

  /// Sets a task's labels, with Undo.
  Future<bool> setTaskTags(String uid, List<String> tags) async {
    final t = _taskById(uid);
    if (t == null) return false;
    final before = plainTags(t.categories);
    final title = t.summary;
    final ok = await updateTask(uid, tags: tags);
    if (ok && !listEquals(before, plainTags(tags))) {
      _postUndo(
        'Labels of "$title" changed',
        () => _restoreItem(uid, setTags: true, tags: before),
      );
    }
    return ok;
  }

  /// Drops a Home board card into [column]. With [index] (the insertion
  /// point among the column's other cards, in shown order) the card is placed
  /// there by writing a manual rank ([planRanks]: normally one write; more
  /// only when ranks must be given to unranked cards above or the column is
  /// re-spread). Without it only the status changes and the card's old rank
  /// is dropped so it does not jump to an arbitrary place. A card already in
  /// [column] with no [index] is left alone.
  Future<void> placeBoardItem(
    String uid,
    String column, {
    int? index,
    bool wholeSpace = false,
  }) async {
    String? from;
    final others = <(String, double?)>[];
    final byUid = <String, BoardItem>{};
    for (final (name, items) in homeColumns(
      all: true,
      wholeSpace: wholeSpace,
    )) {
      for (final i in items) {
        byUid[i.uid] = i;
        if (i.uid == uid) from = name;
        if (name == column && i.uid != uid) others.add((i.uid, i.rank));
      }
    }
    final moved = byUid[uid];
    if (moved == null) return;
    final plan = index == null
        ? const <String, double>{}
        : planRanks(others, index, uid);
    final changed = from != column;
    if (!changed && index == null) return;
    final now = DateTime.now();
    final title = moved.isTask ? moved.task!.summary : moved.note!.summary;
    final beforeStatus = moved.isTask
        ? moved.task!.boardStatus
        : PlanItem.fromNote(moved.note!).status;
    final beforeState = moved.isTask ? _TaskStatusState(moved.task!) : null;
    final beforeRanks = <String, double?>{
      for (final id in {uid, ...plan.keys})
        if (byUid[id] != null) id: byUid[id]!.rank,
    };
    final noteSaves = <Note>[], taskSaves = <Task>[];
    for (final id in {uid, ...plan.keys}) {
      final item = byUid[id];
      if (item == null) continue;
      final status = id == uid && changed;
      final double? rank = plan.containsKey(id)
          ? plan[id]
          : (status ? null : item.rank);
      if (item.isTask) {
        final copy = item.task!.copyWith();
        if (status) {
          if (column == 'done' && taskCompletionBlocker(copy) != null) return;
          copy.setBoardStatus(column, now);
        }
        copy.rank = rank;
        taskSaves.add(copy);
      } else {
        var copy = item.note!.copyWith();
        if (status) copy = (PlanItem.fromNote(copy)..setStatus(column)).apply();
        copy.rank = rank;
        noteSaves.add(copy);
      }
    }
    if (noteSaves.isNotEmpty) {
      await _edit((src) async {
        for (final n in noteSaves) {
          await src.save(n);
        }
      });
    }
    if (taskSaves.isNotEmpty) {
      await _taskEdit((src) async {
        for (final t in taskSaves) {
          await src.saveTask(t);
        }
      });
    }
    if (error == null) {
      _postUndo(
        changed ? 'Moved "$title" to $column' : 'Moved "$title" in $column',
        () => _restorePlacement(
          uid,
          changed: changed,
          status: beforeStatus,
          taskState: beforeState,
          ranks: beforeRanks,
        ),
      );
    }
  }

  /// Undo of [placeBoardItem]: the moved card's status and the rank of every
  /// card the drop wrote. Cards deleted meanwhile are skipped.
  Future<void> _restorePlacement(
    String uid, {
    required bool changed,
    required String? status,
    required _TaskStatusState? taskState,
    required Map<String, double?> ranks,
  }) async {
    final noteSaves = <Note>[], taskSaves = <Task>[];
    for (final e in ranks.entries) {
      final id = e.key;
      final isMoved = id == uid;
      final t = _taskById(id);
      if (t != null) {
        final copy = t.copyWith();
        if (isMoved && changed && taskState != null) {
          taskState.applyTo(copy);
          if (taskState.status == 'COMPLETED' &&
              taskCompletionBlocker(copy) != null) {
            error = taskCompletionBlocker(copy);
            notifyListeners();
            return;
          }
        }
        copy.rank = e.value;
        taskSaves.add(copy);
        continue;
      }
      final n = tree.find(id)?.note;
      if (n == null) continue;
      var copy = n.copyWith();
      if (isMoved && changed) {
        final p = PlanItem.fromNote(copy);
        if (status == null) {
          p.clearStatus();
        } else {
          p.setStatus(status);
        }
        copy = p.apply();
      }
      copy.rank = e.value;
      noteSaves.add(copy);
    }
    if (noteSaves.isNotEmpty) {
      await _edit((src) async {
        for (final n in noteSaves) {
          await src.save(n);
        }
      });
    }
    if (taskSaves.isNotEmpty) {
      await _taskEdit((src) async {
        for (final t in taskSaves) {
          await src.saveTask(t);
        }
      });
    }
  }

  /// Deletes a task; its sub-tasks and sub-notes move up to its parent so
  /// none are lost.
  Future<bool> deleteTask(String uid) async {
    final t = _taskById(uid);
    if (t == null) return false;
    final parent = t.parentUid;
    final kidTasks = [
      for (final k in tasks)
        if (k.parentUid == uid) k.copyWith(),
    ];
    final kidNotes = [
      for (final n in notes)
        if (n.parentUid == uid) n.copyWith(),
    ];
    final ok = await _taskEdit((src) async {
      for (final k in kidTasks) {
        await src.saveTask(
          parent == null
              ? k.copyWith(clearParent: true)
              : k.copyWith(parentUid: parent),
        );
      }
      for (final k in kidNotes) {
        await src.save(
          parent == null
              ? k.copyWith(clearParent: true)
              : k.copyWith(parentUid: parent),
        );
      }
      await src.deleteTask(uid);
    });
    if (ok) {
      _taskDrafts.remove(uid);
      await _dropThread(uid);
      if (kidNotes.isNotEmpty && source is SpaceNoteSource) {
        try {
          _setNotes(await (source as SpaceNoteSource).load());
        } catch (_) {}
      }
      notifyListeners();
    }
    return ok;
  }

  // Task drafts: one per task being edited, like the note drafts.

  Map<String, TaskDraft> get _taskDrafts => session.taskDrafts;

  List<TaskDraft> get taskDrafts => List.unmodifiable(_taskDrafts.values);
  TaskDraft? taskDraftFor(String uid) => _taskDrafts[uid];
  bool dirtyTaskFor(String uid) => _taskDrafts[uid]?.dirty ?? false;

  /// Gives the area showing [uid] the focus, so the edit keys act on it.
  void _focusEditor(String uid) =>
      nav.focusArea(uid == mainItemUid ? NavArea.main : NavArea.peek);

  /// Opens the text buffer of task [uid] (no-op if read-only or unknown) and
  /// focuses one of its inline fields: the title, or the description with
  /// [focusBody] (a tap on the value it edits). It stays open until the page
  /// leaves it, so typing survives a sync; [saveTaskDraft] keeps its text.
  /// Edit keys act on the focused area: the area that shows [uid] takes the
  /// focus when its edit starts.
  void startTaskEdit(String uid, {bool focusBody = false}) {
    final t = _taskById(uid);
    if (t == null || !tasksEditable) return;
    if (!_taskDrafts.containsKey(uid)) {
      final d = TaskDraft(uid: uid, title: t.summary, body: t.description);
      _taskDrafts[uid] = d;
      _watchDraft(uid, d);
    }
    // The field the page builds next opens and takes the focus (a tap on the
    // value, or `e` on the item).
    taskTextIntent = (uid: uid, body: focusBody);
    _focusEditor(uid);
    notifyListeners();
  }

  /// The task text field a tap on a value (or `e`) asked to open, waiting for
  /// the page to build it; null when none is waiting.
  ({String uid, bool body})? taskTextIntent;

  /// Whether the field of task [uid] is the one the last tap asked for.
  bool taskTextTargets(String uid, {required bool body}) =>
      taskTextIntent?.uid == uid && taskTextIntent!.body == body;

  /// The field the intent named has opened: the next build does not open it
  /// again.
  void clearTaskTextIntent() => taskTextIntent = null;

  /// Saves the open text buffer of task [uid] (the typing pause, a blur, a
  /// picker opening, the page going away) and says why when it cannot.
  Future<bool> commitTaskText(String uid) async {
    final ok = await flushEdit(uid);
    if (!ok) reportNotSaved(_notSavedReason(uid));
    return ok;
  }

  /// Saves the text buffer of task [uid]: only the field that changed, so a
  /// value written elsewhere (a pick, an undo, a sync) is never put back by
  /// this save. Text typed while the save runs stays as the draft, still
  /// dirty. False if nothing was saved.
  Future<bool> saveTaskDraft(String uid, {bool stay = false}) async {
    final d = _taskDrafts[uid];
    if (d == null || d.titleEmpty) return false;
    final title = d.titleDirty ? d.titleController.text : null;
    final body = d.bodyDirty ? d.bodyController.text : null;
    if (title == null && body == null) {
      if (!stay) _taskDrafts.remove(uid);
      notifyListeners();
      return true;
    }
    final ok = await updateTask(uid, title: title, description: body);
    if (!ok) return false;
    if (_taskDrafts[uid] == d) {
      d.markSaved(title: title, body: body);
      if (!d.dirty && !stay) _taskDrafts.remove(uid);
    }
    notifyListeners();
    return true;
  }

  // --- Events ---
  //
  // Events (VEVENT) live in the same server collection as the notes and tasks
  // of a Space, sync in the same pass ([sync]) and fail separately: an event
  // problem is shown in [eventError] and the sync message, never as [error],
  // and never touches notes or tasks. Times are wall-clock fields (no time
  // zone database): "now" is the user's local clock read the same way. A
  // Space with no events behaves exactly as before.

  /// The open Space's events.
  List<Event> get events => session.events;
  set events(List<Event> v) => session.events = v;

  /// A non-fatal event problem (unreadable store, failed event sync); null
  /// when fine.
  String? get eventError => session.eventError;
  set eventError(String? v) => session.eventError = v;

  /// Events can be written only in a Space (the read-only dev feed rejects).
  bool get eventsEditable => source is SpaceNoteSource && supportsEvents;

  Future<void> _loadEvents(NoteSource src) => session.loadEvents(
    src,
    supportsEvents: () => supportsEvents,
    setEvents: _setEvents,
    dropCaches: _dropCaches,
  );

  void _setEvents(List<Event> loaded) {
    session.applyEvents(loaded);
    _dropCaches();
    // An edit with unsaved text outlives its event (deleted elsewhere, e.g.
    // by a sync): it stays, and [orphanDraftNotice] says so.
    _eventDrafts.removeWhere(
      (u, d) => !d.dirty && !events.any((e) => e.uid == u),
    );
    if (peekUid != null && findItem(peekUid!) == null) _setPeek(null);
    if (_tabsLoaded) _pruneTabs();
  }

  static const _goneNote =
      'This note was deleted elsewhere. Your edit is kept.';

  bool _noteGone(NoteDraft d) => tree.find(d.uid) == null;
  bool _eventGone(EventDraft d) => !events.any((e) => e.uid == d.uid);

  /// Dirty note and event edits whose item is gone (deleted elsewhere, e.g.
  /// by a sync). They are kept so the text is not lost; saving one returns
  /// false and [discardOrphanDrafts] drops them.
  int get orphanDraftCount =>
      _drafts.values.where((d) => d.dirty && _noteGone(d)).length +
      _eventDrafts.values.where((d) => d.dirty && _eventGone(d)).length;

  /// A notice while [orphanDraftCount] is above zero; null otherwise.
  String? get orphanDraftNotice {
    final n = orphanDraftCount;
    if (n == 0) return null;
    return n == 1
        ? 'An item you are editing was deleted elsewhere. Your unsaved edit is kept.'
        : '$n items you are editing were deleted elsewhere. Your unsaved edits are kept.';
  }

  /// Drops the kept edits of deleted items.
  void discardOrphanDrafts() {
    _drafts.removeWhere((_, d) => _noteGone(d));
    _eventDrafts.removeWhere((_, d) => _eventGone(d));
    if (error == _goneNote) error = null;
    notifyListeners();
  }

  Event? _eventById(String uid) => session.eventById(uid);

  Event? eventById(String uid) => _eventById(uid);

  /// Tags used on events (without the `status-`/`kind-` markers), sorted.
  List<String> get eventTags =>
      ({for (final e in events) ...plainTags(e.categories)}.toList()..sort());

  List<String> eventTagsOf(Event e) => plainTags(e.categories);

  /// Saves, reloads the events and syncs. False (with [error] set when the
  /// cause is the Space) if nothing was saved.
  Future<bool> _eventEdit(
    Future<void> Function(SpaceNoteSource src) change,
  ) async {
    final r = await session.editEvents(change, apply: _setEvents);
    if (r.stale) return r.ok;
    notifyListeners();
    if (r.ok && connected) sync();
    return r.ok;
  }

  /// Adds an event and returns its uid, or null (empty title, read-only
  /// Space, failure). [start] and [end] are wall-clock fields; for an
  /// [allDay] event only their dates count and [end] is the last day,
  /// inclusive (default: [start]'s day). A timed event without [end] has no
  /// end. A new timed event is a floating time (no zone).
  Future<String?> addEvent(
    String title, {
    required DateTime start,
    DateTime? end,
    bool allDay = false,
    String location = '',
    String? description,
    String? parentUid,
    List<String> tags = const [],
    bool personal = false,
  }) async {
    final t = title.trim();
    if (t.isEmpty) return null;
    // [personal] (a global create, the Inbox's File as) skips the open scope
    // and files into General.
    var parent = personal && parentUid == null
        ? null
        : _parentOrScope(parentUid);
    if (parent == null) {
      final (ok, general) = await _looseParent();
      if (!ok) return null;
      parent = general;
    }
    final now = DateTime.now().toUtc();
    final first = allDay ? wallDay(start) : start;
    ICalDate? last;
    if (allDay) {
      final day = end == null ? first : wallDay(end);
      last = eventDate(
        (day.isBefore(first) ? first : day).add(const Duration(days: 1)),
        allDay: true,
      );
    } else if (end != null && end.isAfter(start)) {
      last = eventDate(end);
    }
    final event = Event(
      uid: newUid(),
      summary: t,
      description: description ?? '',
      location: location.trim(),
      categories: plainTags(tags),
      parentUid: parent,
      dtstart: eventDate(first, allDay: allDay),
      dtend: last,
      created: now,
      lastModified: now,
    );
    return await _eventEdit((src) => src.saveEvent(event)) ? event.uid : null;
  }

  /// Changes an event (a recurring one: the whole series; overrides, EXDATEs
  /// and other lines follow a changed start). Only what is passed changes;
  /// [setStatus] says that a null [status] means "clear"; [setWhen] applies
  /// [allDay], [start] and [end] (all-day end inclusive, see [addEvent]) and
  /// keeps the zone flavour of the old value (a UTC event is written back as UTC;
  /// [start] and [end] are local). A new start moves EXDATE, RDATE and the
  /// overrides by the same amount. Returns false when nothing was
  /// saved.
  Future<bool> updateEvent(
    String uid, {
    String? title,
    String? description,
    String? location,
    List<String>? tags,
    bool setStatus = false,
    String? status,
    bool setWhen = false,
    bool allDay = false,
    DateTime? start,
    DateTime? end,
    bool setRrule = false,
    String? rrule,
  }) async {
    final e = _eventById(uid);
    if (e == null) return false;
    final sum = title?.trim();
    if (sum != null && sum.isEmpty) return false;
    var copy = e.copyWith(
      summary: sum,
      description: description,
      location: location?.trim(),
      status: setStatus ? status : null,
      clearStatus: setStatus && status == null,
      rrule: setRrule ? rrule : null,
      clearRrule: setRrule && (rrule == null || rrule.isEmpty),
      // No rule left: its exceptions and changed occurrences go with it.
      exdates: setRrule && (rrule == null || rrule.isEmpty) ? [] : null,
      rdates: setRrule && (rrule == null || rrule.isEmpty) ? [] : null,
      siblingLines: setRrule && (rrule == null || rrule.isEmpty) ? [] : null,
    );
    if (setWhen && start != null) {
      final first = allDay ? wallDay(start) : start;
      var last = end ?? first;
      if (last.isBefore(first)) last = first;
      final from = eventDate(first, allDay: allDay, like: e.dtstart);
      final old = e.startWall;
      final hasExtras =
          copy.exdates.isNotEmpty ||
          copy.rdates.isNotEmpty ||
          copy.siblingLines.isNotEmpty;
      if (hasExtras && old != null) {
        if (allDay != e.allDay) {
          error =
              'A repeating event with excluded or changed occurrences '
              'cannot switch between all day and timed.';
          notifyListeners();
          return false;
        }
        // Keep EXDATE, RDATE and the overrides on the same instances: move
        // them by the same amount as the start (their lengths stay).
        final delta = first.difference(old);
        if (delta != Duration.zero) {
          copy = copy.copyWith(
            exdates: [for (final l in copy.exdates) shiftDateLine(l, delta)],
            rdates: [for (final l in copy.rdates) shiftDateLine(l, delta)],
            siblingLines: shiftSiblingLines(copy.siblingLines, delta),
          );
        }
      }
      if (allDay) {
        copy = copy.copyWith(
          dtstart: from,
          dtend: eventDate(
            wallDay(last).add(const Duration(days: 1)),
            allDay: true,
          ),
          clearDuration: true,
        );
      } else if (last == first) {
        copy = copy.copyWith(
          dtstart: from,
          clearEnd: true,
          clearDuration: true,
        );
      } else {
        copy = copy.copyWith(
          dtstart: from,
          dtend: eventDate(last, like: e.dtend ?? e.dtstart),
          clearDuration: true,
        );
      }
    }
    if (tags != null) {
      copy.categories = [
        ...e.categories.where(
          (c) => c.startsWith('status-') || c.startsWith('kind-'),
        ),
        ...plainTags(tags),
      ];
    }
    return _eventEdit((src) => src.saveEvent(copy));
  }

  /// Deletes an event (the whole series); tasks under it move up to its
  /// parent so none are lost.
  Future<bool> deleteEvent(String uid) async {
    final e = _eventById(uid);
    if (e == null) return false;
    final parent = e.parentUid;
    final kidTasks = [
      for (final k in tasks)
        if (k.parentUid == uid) k.copyWith(),
    ];
    final ok = await _eventEdit((src) async {
      for (final k in kidTasks) {
        await src.saveTask(
          parent == null
              ? k.copyWith(clearParent: true)
              : k.copyWith(parentUid: parent),
        );
      }
      await src.deleteEvent(uid);
    });
    if (ok) {
      _eventDrafts.remove(uid);
      await _dropThread(uid);
      if (kidTasks.isNotEmpty && source is SpaceNoteSource) {
        try {
          _setTasks(await (source as SpaceNoteSource).loadTasks());
        } catch (_) {}
      }
      notifyListeners();
    }
    return ok;
  }

  // Event drafts: one per event being edited, like the task drafts.

  Map<String, EventDraft> get _eventDrafts => session.eventDrafts;

  List<EventDraft> get eventDrafts => List.unmodifiable(_eventDrafts.values);
  EventDraft? eventDraftFor(String uid) => _eventDrafts[uid];
  bool dirtyEventFor(String uid) => _eventDrafts[uid]?.dirty ?? false;

  /// The all-day flag, start and end an event edit shows (for an all-day
  /// event the end is the last day, inclusive).
  EventWhen _eventWhen(Event e) => eventWhenOf(e);

  /// The text field of an event a tap (or `e`) asks to open.
  void startEventEdit(
    String uid, {
    bool focusBody = false,
    bool focusLocation = false,
  }) {
    final e = _eventById(uid);
    if (e == null || !eventsEditable) return;
    if (!_eventDrafts.containsKey(uid)) {
      final d = EventDraft(
        uid: uid,
        title: e.summary,
        location: e.location,
        body: e.description,
      );
      _eventDrafts[uid] = d;
      _watchDraft(uid, d);
    }
    eventTextIntent = (uid: uid, body: focusBody, location: focusLocation);
    _focusEditor(uid);
    notifyListeners();
  }

  /// The event text field a tap on a value (or `e`) asked to open, waiting for
  /// the page to build it; null when none is waiting.
  ({String uid, bool body, bool location})? eventTextIntent;

  /// Whether the field of event [uid] is the one the last tap asked for.
  bool eventTextTargets(
    String uid, {
    bool body = false,
    bool location = false,
  }) {
    final intent = eventTextIntent;
    if (intent == null || intent.uid != uid || intent.body != body) {
      return false;
    }
    return intent.location == location;
  }

  /// The field the intent named has opened: the next build does not open it
  /// again.
  void clearEventTextIntent() => eventTextIntent = null;

  /// Saves the open text buffer of event [uid] (the typing pause, a blur, a
  /// picker opening, the page going away) and says why when it cannot.
  Future<bool> commitEventText(String uid) async {
    final ok = await flushEdit(uid);
    if (!ok) reportNotSaved(_notSavedReason(uid));
    return ok;
  }

  /// Saves the text buffer of event [uid]: only the field that changed, so a
  /// value written elsewhere (a pick, an undo, a sync) is never put back by
  /// this save. Text typed while the save runs stays as the draft, still
  /// dirty. False if nothing was saved.
  Future<bool> saveEventDraft(String uid, {bool stay = false}) async {
    const gone = 'This event was deleted elsewhere. Your edit is kept.';
    final d = _eventDrafts[uid];
    if (d == null || d.titleEmpty) return false;
    // The event is gone (deleted meanwhile, e.g. by a sync): nothing to save
    // to. The draft stays, so the text is not lost.
    if (_eventGone(d)) {
      error = gone;
      notifyListeners();
      return false;
    }
    final title = d.titleDirty ? d.titleController.text : null;
    final location = d.locationDirty ? d.locationController.text : null;
    final body = d.bodyDirty ? d.bodyController.text : null;
    if (title == null && location == null && body == null) {
      if (!stay) _eventDrafts.remove(uid);
      notifyListeners();
      return true;
    }
    final ok = await updateEvent(
      uid,
      title: title,
      location: location,
      description: body,
    );
    if (!ok) return false;
    // Deleted while this save ran: the reload has no event, so nothing was
    // written. Keep the draft, so the text is not lost.
    if (_eventGone(d)) {
      error = gone;
      notifyListeners();
      return false;
    }
    if (_eventDrafts[uid] == d) {
      d.markSaved(title: title, location: location, body: body);
      if (!d.dirty && !stay) _eventDrafts.remove(uid);
    }
    notifyListeners();
    return true;
  }

  /// Sets an event's status (null clears it), with Undo.
  Future<bool> setEventStatus(String uid, String? status) async {
    final e = _eventById(uid);
    if (e == null) return false;
    final before = e;
    final ok = await updateEvent(uid, setStatus: true, status: status);
    if (ok && before.status != status) {
      _postUndo(
        status == null
            ? 'Status of "${before.summary}" cleared'
            : 'Status of "${before.summary}" set to '
                  '${eventStatusName(status)}',
        () => _restoreEvent(before, status: true),
      );
    }
    return ok;
  }

  /// Moves an event under another note, folder or project (null: the top
  /// level), with Undo.
  Future<bool> setEventParent(String uid, String? parentUid) async {
    final e = _eventById(uid);
    if (e == null) return false;
    if (parentUid != null && findItem(parentUid) == null) return false;
    final before = e;
    final ok = await _eventEdit(
      (src) => src.saveEvent(
        e.copyWith(parentUid: parentUid, clearParent: parentUid == null),
      ),
    );
    if (ok && before.parentUid != parentUid) {
      _postUndo(
        parentUid == null
            ? 'Moved "${before.summary}" to the top level'
            : 'Moved "${before.summary}"',
        () => _restoreEvent(before, parent: true),
      );
    }
    return ok;
  }

  /// Sets an event's labels, with Undo.
  Future<bool> setEventTags(String uid, List<String> tags) async {
    final e = _eventById(uid);
    if (e == null) return false;
    final before = e;
    final beforeTags = plainTags(e.categories);
    final ok = await updateEvent(uid, tags: tags);
    if (ok && !listEquals(beforeTags, plainTags(tags))) {
      _postUndo(
        'Labels of "${before.summary}" changed',
        () => _restoreEvent(before, tags: true),
      );
    }
    return ok;
  }

  /// Moves an event to [when] (all day, start and end), with Undo. The guard
  /// on a repeating event whose occurrences were changed separately stays: it
  /// cannot switch between all day and timed.
  Future<bool> setEventWhen(
    String uid,
    EventWhen when, {
    bool undoable = true,
  }) async {
    final e = _eventById(uid);
    if (e == null) return false;
    final before = e;
    final had = _eventWhen(e);
    if (had == when) return true;
    final ok = await updateEvent(
      uid,
      setWhen: true,
      allDay: when.allDay,
      start: when.start,
      end: when.end,
    );
    if (ok && undoable) {
      _postUndo(
        'When of "${before.summary}" changed',
        () => _restoreEvent(before, when: true),
      );
    }
    return ok;
  }

  /// Sets an event's repeat rule (null: no repeat), with Undo. Clearing a rule
  /// also drops its excluded and changed occurrences, which the Undo puts
  /// back.
  Future<bool> setEventRrule(String uid, String? rrule) async {
    final e = _eventById(uid);
    if (e == null) return false;
    final before = e;
    final had = before.rrule ?? '';
    final next = rrule ?? '';
    if (had == next) return true;
    final ok = await updateEvent(uid, setRrule: true, rrule: rrule);
    if (ok) {
      _postUndo(
        next.isEmpty
            ? 'Repeat of "${before.summary}" cleared'
            : 'Repeat of "${before.summary}" changed',
        () => _restoreEvent(before, rrule: true),
      );
    }
    return ok;
  }

  /// Puts back the picked fields of event [before]: its status, labels, when
  /// (start, end and the occurrences moved with them) or its repeat rule
  /// (with the occurrences it had). The event's text and its other fields
  /// stay as they are now.
  Future<void> _restoreEvent(
    Event before, {
    bool status = false,
    bool tags = false,
    bool when = false,
    bool rrule = false,
    bool parent = false,
  }) async {
    final now = _eventById(before.uid);
    if (now == null) return;
    var copy = now.copyWith(
      status: status ? before.status : null,
      clearStatus: status && before.status == null,
      parentUid: parent ? before.parentUid : null,
      clearParent: parent && before.parentUid == null,
      rrule: rrule ? before.rrule : null,
      clearRrule: rrule && (before.rrule == null || before.rrule!.isEmpty),
      exdates: when || rrule ? before.exdates : null,
      rdates: when || rrule ? before.rdates : null,
      siblingLines: when || rrule ? List.of(before.siblingLines) : null,
    );
    if (when) {
      copy = copy.copyWith(
        dtstart: before.dtstart,
        clearStart: before.dtstart == null,
        dtend: before.dtend,
        clearEnd: before.dtend == null,
        duration: before.duration,
        clearDuration: before.duration == null,
      );
    }
    if (tags) {
      copy.categories = [
        ...now.categories.where(
          (c) => c.startsWith('status-') || c.startsWith('kind-'),
        ),
        ...plainTags(plainTags(before.categories)),
      ];
    }
    await _eventEdit((src) => src.saveEvent(copy));
  }

  // --- Document tabs ---
  //
  // Two independent places show notes. The MAIN area is a layout of panes,
  // each showing one tab (one pane for now, so a split can be added without
  // reshaping this): the fixed home tab (the Board or List) or a closable tab
  // per note opened full page or saved view applied. The PEEK is a single
  // side slot ([peekUid]): Board, List and tree clicks replace it, and
  // [promote] moves it to the main area as a note tab. A note lives in one
  // place at a time: peeking a note that has a tab focuses the tab instead.
  // Open tabs are saved per session (by uid), under the owning Space's key.

  /// The open tabs of the open Space: they belong to its session, which also
  /// owns their saved form (see [WorkspaceSession.saveTabs]).
  TabList get _tabs => session.tabs;
  bool get _tabsLoaded => session.tabsLoaded;
  set _tabsLoaded(bool v) => session.tabsLoaded = v;

  /// The open document tabs in strip order (the home tab is not in it).
  List<DocTab> get tabs => List.unmodifiable(_tabs.tabs);

  /// [t] as a tab of the open Space: a page opened here belongs to it. With no
  /// catalog (one fixed source) there is no workspace id to carry, so it stays
  /// untagged and every lookup falls back to the open session.
  DocTab _owned(DocTab t) => t.withWorkspace(currentSpaceId);

  /// The main pane's tab; null means the home tab. It is the focused page of
  /// the open Space's session.
  DocTab? get activeTab {
    final v = session.activePage;
    return v != null && _tabs.contains(v) ? v : null;
  }

  /// The name of the saved view the main pane shows, if its tab is one.
  String? get activeViewName {
    final t = activeTab;
    return t != null && t.kind == TabKind.view ? _viewByUid(t.id)?.name : null;
  }

  /// The note the main pane shows full page, when its tab is a note tab.
  String? get mainNoteUid {
    final t = activeTab;
    return t != null && t.kind == TabKind.note && tree.find(t.id) != null
        ? t.id
        : null;
  }

  /// The task the main pane shows full page, when its tab is a task tab.
  String? get mainTaskUid {
    final t = activeTab;
    return t != null && t.kind == TabKind.task && _taskById(t.id) != null
        ? t.id
        : null;
  }

  /// The event the main pane shows full page, when its tab is an event tab.
  String? get mainEventUid {
    final t = activeTab;
    return t != null && t.kind == TabKind.event && _eventById(t.id) != null
        ? t.id
        : null;
  }

  /// The project whose page fills the main pane, when its tab is one.
  String? get mainProjectUid {
    final t = activeTab;
    return t != null &&
            t.kind == TabKind.project &&
            projectIndex.isProject(t.id)
        ? t.id
        : null;
  }

  /// The tab the open project page shows, if a project tab is active.
  ProjectTab? get mainProjectTab {
    final p = mainProjectUid;
    return p == null ? null : projectTab(p);
  }

  /// The note, task or event the main pane shows full page, if any.
  String? get mainItemUid => mainNoteUid ?? mainTaskUid ?? mainEventUid;

  /// The title of the page the main pane shows: Home, a note, a saved view
  /// or a project. The phone bar names it.
  /// The Home tab's label: the Space's name (the icon says it is Home), or
  /// 'Home' when the Space has none.
  String get homeTitle {
    final n = currentSpaceName?.trim();
    return n == null || n.isEmpty ? 'Home' : n;
  }

  String get mainPageTitle {
    final t = activeTab;
    if (t == null) return homeTitle;
    final title = tabTitle(t);
    return title.isEmpty ? 'Untitled' : title;
  }

  /// Something other than Home or a view fills the main pane: a note, task
  /// or event page.
  bool get mainIsPage => mainItemUid != null;

  /// Saves the strip under the open session's keys. A tab of the open Space
  /// is written with its plain code (a strip saved before tabs carried
  /// workspaces keeps exactly its old contents); a tab of another workspace
  /// keeps its tag.
  void _saveTabs() => session.saveTabs(prefs);

  void _resetTabs() {
    _myWorkOver = false;
    inboxDetailUid = null;
    _tabsLoaded = false;
    _tabs.tabs.clear();
    session.activePage = null;
    session.workspacePage = null;
    session.peekCollapsed = false;
    session.pageScope.clear();
  }

  /// A tab stays while its kind's list cannot vouch for it: a task or event
  /// load that failed says nothing about which items exist, and so does an
  /// empty list on the first restore of an offline or empty Space. Pruning
  /// then would drop and save the user's tabs for good.
  bool _tabExists(DocTab t) =>
      // Saved-view tabs cannot be opened any more (the Views UI is gone): a
      // restored one is dropped from the strip. The saved-view notes stay.
      t.kind != TabKind.view &&
      !_tabWorkspaceGone(t) &&
      (_tabUnverified(t) || _tabFound(t));

  /// A tab naming a workspace this device no longer has: nothing can be shown
  /// for it, so it goes. (Without a catalog there is one fixed source and a
  /// tag resolves to it, so nothing is judged gone there.)
  bool _tabWorkspaceGone(DocTab t) {
    final w = t.workspaceId;
    final c = catalog;
    return c != null && w != null && !c.spaces.any((s) => s.id == w);
  }

  /// A page of a workspace other than the open one. The main pane belongs to
  /// the open workspace, so such a page stays in the strip and takes no focus;
  /// its page state (peek, fold, view, booked scope) is its own session's.
  bool _foreignPage(DocTab? t) {
    final w = t?.workspaceId;
    return catalog != null && w != null && w != currentSpaceId;
  }

  bool _restoringTabs = false;

  bool _tabUnverified(DocTab t) {
    final o = sessionFor(t);
    // A tab of a workspace whose session has not loaded anything cannot be
    // checked against that workspace's stores: keep it rather than drop a
    // page only an unloaded Space could vouch for.
    if (!identical(o, session) &&
        !o.notesLoaded &&
        !o.tasksLoaded &&
        !o.eventsLoaded) {
      return true;
    }
    return switch (t.kind) {
      TabKind.note ||
      TabKind.view ||
      TabKind.project => _restoringTabs && o.notes.isEmpty,
      TabKind.task =>
        o.taskError != null || (_restoringTabs && o.tasks.isEmpty),
      TabKind.event =>
        o.eventError != null || (_restoringTabs && o.events.isEmpty),
    };
  }

  /// Whether the workspace that owns [t] holds its item. A tab's page is
  /// checked against its own workspace, never the open one's stores.
  bool _tabFound(DocTab t) {
    final o = sessionFor(t);
    return switch (t.kind) {
      TabKind.note => o.tree.find(t.id) != null,
      TabKind.view => o.viewNotes.containsKey(t.id),
      TabKind.task => o.taskById(t.id) != null,
      TabKind.event => o.eventById(t.id) != null,
      TabKind.project => o.projectIndex.isProject(t.id),
    };
  }

  /// Prunes the strip with [keep], or with the full existence check when no
  /// narrower predicate is given (a restore). A caller removing a Space may
  /// only drop tabs whose workspace is gone, so an open Space whose items are
  /// not loaded keeps its tabs.
  void _pruneTabs({bool Function(DocTab)? keep}) {
    final wasActive = session.activePage;
    if (_tabs.retain(keep ?? _tabExists)) _saveTabs();
    if (wasActive != null && !_tabs.contains(wasActive)) {
      session.activePage = null;
      _pageScopeOf(wasActive).remove(wasActive);
      // The project page went away: its scope goes with it (Home scope).
      if (wasActive.kind == TabKind.project) _scopeTo(null);
      _pageScopeOf(null)[null] = scopeUid;
    }
    if (!_restoringTabs) _dropOrphanScope();
  }

  /// A project scope needs that project's tab in the strip: without it the
  /// scope goes back to the whole workspace (a project tab closed while it
  /// was not the active one, or pruned).
  void _dropOrphanScope() {
    final sc = scopeUid;
    if (sc == null) return;
    final p = projectIndex.isProject(sc) ? sc : projectIndex.projectOf(sc)?.uid;
    if (p == null) return;
    if (_tabs.tabs.any((t) => t.kind == TabKind.project && t.id == p)) return;
    _scopeTo(null);
  }

  /// Brings back the strip saved for the open session's workspace, dropping
  /// any whose note or view is gone. The saved active tab takes focus again
  /// (Home if none). A tab saved before tabs carried a workspace loads as the
  /// open Space's; one saved for another workspace stays in the strip and
  /// Home keeps the focus, because the main pane is the open workspace's.
  void _restoreTabs() {
    // Read before the prune, which saves the strip (and with it the focused
    // page, none yet): the last tab comes back whatever the prune dropped.
    final active = DocTab.parse(prefs?.read(session.activeTabKey) ?? '');
    session.restoreTabs(prefs);
    _handOffForeignTabs();
    _restoringTabs = true;
    try {
      _pruneTabs();
    } finally {
      _restoringTabs = false;
    }
    if (active != null && _tabs.contains(active) && !_foreignPage(active)) {
      session.activePage = active.workspaceId == null
          ? active.withWorkspace(currentSpaceId)
          : active;
    }
    _saveTabs();
  }

  /// Moves tabs of other workspaces that an older build left in the open
  /// strip into their owners' saved strips (appended unless already there),
  /// so every strip holds only its own workspace's tabs. A tab whose workspace
  /// is gone stays for the prune to drop.
  void _handOffForeignTabs() {
    final c = catalog;
    final own = currentSpaceId;
    final store = prefs;
    if (c == null || own == null || store == null) return;
    bool foreign(DocTab t) {
      final w = t.workspaceId;
      return w != null && w != own && c.spaces.any((s) => s.id == w);
    }

    final moving = _tabs.tabs.where(foreign).toList();
    for (final t in moving) {
      final w = t.workspaceId!;
      final key = WorkspaceSession.stripKeyFor(w);
      final theirs = TabList()..decode(store.read(key));
      theirs.adoptWorkspace(w);
      theirs.add(t);
      store.write(key, theirs.encode(ownWorkspace: w));
    }
    _tabs.retain((t) => !foreign(t));
  }

  /// Whether workspace [id] has tabs open: the open one from its live strip,
  /// any other from the strip saved for it (nothing is loaded for it).
  bool workspaceHasOpenTabs(String id) {
    if (id == currentSpaceId) return _tabs.tabs.isNotEmpty;
    final saved = prefs?.read(WorkspaceSession.stripKeyFor(id));
    if (saved == null) return false;
    return (TabList()..decode(saved)).tabs.isNotEmpty;
  }

  /// Opens (or focuses) the main tab of task [uid].
  void openTaskTab(String uid) {
    if (_taskById(uid) == null) return;
    final t = _owned(DocTab.task(uid));
    _pushHistory(t);
    if (_tabs.add(t)) _saveTabs();
    _show(t);
  }

  /// Opens (or focuses) the tab of project [uid]. Projects always open in a
  /// tab (never the peek).
  void openProjectTab(String uid) {
    if (!projectIndex.isProject(uid)) return;
    final t = _owned(DocTab.project(uid));
    _pushHistory(t);
    if (_tabs.add(t)) _saveTabs();
    _show(t);
  }

  /// Opens (or focuses) the main tab of event [uid].
  void openEventTab(String uid) {
    if (_eventById(uid) == null) return;
    final t = _owned(DocTab.event(uid));
    _pushHistory(t);
    if (_tabs.add(t)) _saveTabs();
    _show(t);
  }

  /// Narrow: opens the side menu (set by the shell), the only place the
  /// panels show there.
  VoidCallback? openMenu;

  /// Shows [s] in the side panel; on the phone it opens the side menu too,
  /// the only place the panels show there.
  void openPanel(Section s) {
    setSection(s);
    if (narrow) openMenu?.call();
  }

  /// Opens (or focuses) the main tab of note [uid]. A peek of the same note
  /// closes (one place per note). The "+" button's new note opens this way.
  void openNoteTab(String uid) {
    if (tree.find(uid) == null) return;
    final t = _owned(DocTab.note(uid));
    _pushHistory(t);
    if (_tabs.add(t)) _saveTabs();
    _show(t);
  }

  /// Moves the peek note ([uid] by default) to the main area as a note tab
  /// and shows it there. The peek empties; the note's edit draft goes along.
  void promote([String? uid]) {
    uid ??= peekUid;
    if (uid == null || findItem(uid) == null) return;
    _openTab(uid);
  }

  /// Moves open tab [t] to index [to] of the strip (clamped) and saves.
  void moveTab(DocTab t, int to) {
    if (_tabs.move(t, to)) {
      _saveTabs();
      notifyListeners();
    }
  }

  /// Title of a tab: the note's title or the view's name, from the workspace
  /// that owns the tab.
  String tabTitle(DocTab t) {
    final o = sessionFor(t);
    return switch (t.kind) {
      TabKind.note || TabKind.project => o.tree.find(t.id)?.note.summary ?? '',
      TabKind.view =>
        o.savedViews.where((v) => v.uid == t.id).firstOrNull?.name ?? '',
      TabKind.task => o.taskById(t.id)?.summary ?? '',
      TabKind.event => o.eventById(t.id)?.summary ?? '',
    };
  }

  bool tabIsFolder(DocTab t) {
    final note = sessionFor(t).tree.find(t.id)?.note;
    return t.kind == TabKind.note && note != null && isFolder(note);
  }

  /// Whether the tab's note has unsaved edits in the workspace that owns it.
  bool tabDirty(DocTab t) {
    final o = sessionFor(t);
    return switch (t.kind) {
      TabKind.note => o.drafts[t.id]?.dirty ?? false,
      TabKind.task => o.taskDrafts[t.id]?.dirty ?? false,
      TabKind.event => o.eventDrafts[t.id]?.dirty ?? false,
      _ => false,
    };
  }

  SavedView? _viewByUid(String uid) {
    for (final v in savedViews) {
      if (v.uid == uid) return v;
    }
    return null;
  }

  /// The scope each page last showed (see [WorkspaceSession.pageScope]):
  /// leaving a page books its scope, showing it restores it, so a loose
  /// folder scope set on Home survives a trip through a note tab and closing
  /// an unrelated tab changes nothing. A page books into the session of the
  /// workspace that owns it; Home (null) is the open Space's.
  Map<DocTab?, String?> _pageScopeOf(DocTab? page) =>
      sessionFor(page).pageScope;

  /// Shows [t] (null: home) in the main pane, leaving the active page's scope
  /// behind for its next visit.
  void _show(DocTab? t) => _showFrom(activeTab, t);

  void _showFrom(DocTab? from, DocTab? t) {
    // The main pane is the open workspace's: a page of another workspace stays
    // in the strip, unshown, until its workspace is opened. Nothing is booked
    // for it (see [_showPage], [_foreignPage]).
    if (_foreignPage(t)) return;
    if (from != t) {
      // The live scope belongs to the open workspace: a page of another one
      // has none to book here.
      if (!_foreignPage(from)) _pageScopeOf(from)[from] = scopeUid;
      bulk.clear();
    }
    _showPage(t);
  }

  /// Shows [t] (null: home) in the main pane without asking about edits.
  void _showPage(DocTab? t) {
    inboxDetailUid = null;
    // The main pane is the open workspace's: a page of another workspace
    // stays in the strip, unshown, until its workspace is opened.
    if (t != null && _foreignPage(t)) return;
    // Narrow: leaving an item saves its pending edit.
    final leaving = activeTab;
    if (narrow && leaving != null && leaving != t && isEditing(leaving.id)) {
      final id = leaving.id;
      unawaited(
        flushEdit(id).then((ok) {
          // The edit stays open in memory; say it is not stored yet.
          if (!ok && isEditing(id) && dirtyItem(id)) {
            onNotSaved?.call(_notSavedReason(id));
          }
        }),
      );
    }
    if (t == null) {
      session.activePage = null;
      // Home is the whole workspace: it resets the scope.
      _scopeTo(null);
      _saveTabs();
      notifyListeners();
    } else if (t.kind == TabKind.note) {
      if (tree.find(t.id) == null) return;
      // A note, task or event page leaves the scope as it is.
      session.activePage = t;
      if (peekUid == t.id) _setPeek(null);
      _saveTabs();
      notifyListeners();
    } else if (t.kind == TabKind.task) {
      if (_taskById(t.id) == null) return;
      // A note, task or event page leaves the scope as it is.
      session.activePage = t;
      if (peekUid == t.id) _setPeek(null);
      _saveTabs();
      notifyListeners();
    } else if (t.kind == TabKind.event) {
      if (_eventById(t.id) == null) return;
      // A note, task or event page leaves the scope as it is.
      session.activePage = t;
      if (peekUid == t.id) _setPeek(null);
      _saveTabs();
      notifyListeners();
    } else if (t.kind == TabKind.project) {
      if (!projectIndex.isProject(t.id)) return;
      session.activePage = t;
      _scopeTo(t.id);
      _rememberProject(t.id);
      if (peekUid == t.id) _setPeek(null);
      _saveTabs();
      notifyListeners();
    } else {
      final v = _viewByUid(t.id);
      if (v != null) applyView(v);
    }
  }

  /// Focuses [t] (null: the home tab). Every note keeps its own draft and the
  /// peek is independent of the main area, so this never asks or closes it.
  Future<void> activateTab(DocTab? t) {
    if (t == activeTab) return Future.value();
    final w = t?.workspaceId;
    if (t != null && _foreignPage(t) && w != null) {
      // A page of another workspace opens in that workspace's strip.
      if (t.kind == TabKind.project) {
        return () async {
          if (await switchSpace(w)) openProjectTab(t.id);
        }();
      }
      return openItemIn(w, t.id);
    }
    navHistory.clear();
    _show(t);
    return Future.value();
  }

  /// Closes [t]. Unsaved edits in its note are asked about first. If it was
  /// focused, its right neighbour (else left, else home) takes over.
  Future<void> closeTab(DocTab t) {
    if (!_tabs.contains(t)) return Future.value();
    void close() {
      final wasActive = activeTab == t;
      navHistory.remove(t);
      final next = _tabs.remove(t);
      if (session.activePage == t) session.activePage = null;
      if (t.kind == TabKind.note && peekUid != t.id) _drafts.remove(t.id);
      if (t.kind == TabKind.task && peekUid != t.id) _taskDrafts.remove(t.id);
      if (t.kind == TabKind.event && peekUid != t.id) {
        _eventDrafts.remove(t.id);
      }
      _saveTabs();
      // The next page brings back its own scope, booked from the page that
      // was closed: only that page's scope goes with it, so closing any
      // other tab leaves the loose folder scope alone.
      if (wasActive) {
        final keep = scopeUid;
        _showFrom(t, next);
        if (t.kind == TabKind.project) {
          // Closing the open project falls back to the Home scope.
          if (next?.kind != TabKind.project) _scopeTo(null);
        } else if (next?.kind != TabKind.project) {
          // Closing a note, task or event page does not change the scope.
          _scopeTo(keep);
        }
      }
      _pageScopeOf(t).remove(t);
      _dropOrphanScope();
      notifyListeners();
    }

    return tabDirty(t) ? guarded(close, uids: [t.id]) : Future.sync(close);
  }

  /// Closes every document tab except [keep] (which takes focus first).
  /// Tabs with unsaved edits are asked about one by one.
  Future<void> closeOtherTabs(DocTab keep) async {
    if (!_tabs.contains(keep)) return;
    await activateTab(keep);
    for (final t in List<DocTab>.of(_tabs.tabs)) {
      if (t == keep) continue;
      await closeTab(t);
      if (_tabs.contains(t)) return; // the unsaved-changes prompt cancelled
    }
  }

  /// Closes every document tab, stopping when the unsaved-changes prompt
  /// cancels one (the tab stays open).
  Future<void> closeAllTabs() async {
    for (final t in List<DocTab>.of(_tabs.tabs)) {
      await closeTab(t);
      if (_tabs.contains(t)) return;
    }
  }

  /// Closes the document tabs to the right of [of] in the strip.
  Future<void> closeTabsToRight(DocTab of) async {
    final i = _tabs.tabs.indexOf(of);
    if (i < 0) return;
    for (final t in List<DocTab>.of(_tabs.tabs.skip(i + 1))) {
      await closeTab(t);
      if (_tabs.contains(t)) return; // the unsaved-changes prompt cancelled
    }
  }

  /// Closes the focused document tab (not the home tab).
  Future<void> closeActiveTab() async {
    final t = activeTab;
    if (t != null) await closeTab(t);
  }

  // --- In-place editing ---
  //
  // One draft per note, kept while the note is open anywhere, so the peek
  // and a main tab never hold two sessions of one note.

  Map<String, NoteDraft> get _drafts => session.drafts;

  /// Every open edit (the tab strip listens to them for its dirty dots).
  List<NoteDraft> get drafts => List.unmodifiable(_drafts.values);

  NoteDraft? draftFor(String uid) => _drafts[uid];
  bool dirtyFor(String uid) => _drafts[uid]?.dirty ?? false;

  /// The peek note's edit session, if any.
  NoteDraft? get draft => peekUid == null ? null : _drafts[peekUid];
  NoteDraft? get activeDraft => draft;
  bool get dirty => draft?.dirty ?? false;

  /// Asks the user what to do with unsaved edits; set by the shell.
  Future<DraftChoice> Function()? leaveGuard;

  /// Starts editing note [uid] (the peek note by default). With [focusTitle]
  /// (a tap on the title, or the pencil) the title's inline field opens and
  /// takes the focus; the menu and palette paths pass false, so the note opens
  /// in edit mode with nothing focused.
  void startEdit([String? uid, bool focusTitle = true]) {
    uid ??= peekUid;
    if (uid == null) return;
    final n = tree.find(uid)?.note;
    if (n == null || !editable) return;
    var d = _drafts[uid];
    if (d == null) {
      d = NoteDraft(
        uid: n.uid,
        title: n.summary,
        body: PlanItem.fromNote(n).text,
      );
      _drafts[uid] = d;
      _watchDraft(uid, d);
    }
    // The field the page builds next opens and takes the focus.
    if (focusTitle) noteTextIntent = uid;
    _focusEditor(uid);
    notifyListeners();
  }

  /// The note title field a tap on the title asked to open, waiting for the
  /// page to build it; null when none is waiting.
  String? noteTextIntent;

  /// Whether the title field of note [uid] is the one the last tap asked for.
  bool noteTextTargets(String uid) => noteTextIntent == uid;

  /// The field the intent named has opened: the next build does not open it
  /// again.
  void clearNoteTextIntent() => noteTextIntent = null;

  /// Saves the title field of note [uid] and says why when it cannot. Only the
  /// title is written: a body typed on the wide layout (explicit Save) stays
  /// dirty, so :q! and Discard still discard it.
  Future<bool> commitNoteText(String uid) async {
    final ok = await flushEdit(uid, titleOnly: true);
    if (!ok) reportNotSaved(_notSavedReason(uid));
    return ok;
  }

  /// Saves the edit of note [uid] (the peek note by default): only the text
  /// that changed, so a property picked in place (or an undo, or a sync) is
  /// never put back by this save. False if nothing was saved (empty title,
  /// failure).
  Future<bool> saveDraft([
    String? uid,
    bool stay = false,
    bool titleOnly = false,
  ]) async {
    final key = uid ?? peekUid;
    final d = key == null ? null : _drafts[key];
    if (d == null || d.titleEmpty) return false;
    // The note is gone (deleted meanwhile, e.g. by a sync): nothing to save
    // to. The draft stays, so the text is not lost.
    if (tree.find(d.uid) == null) {
      error = _goneNote;
      notifyListeners();
      return false;
    }
    // What this save sends; text typed while it runs is newer than this.
    final title = d.titleDirty ? d.titleController.text : null;
    // The title's inline field commits on both layouts; the body is a
    // separate edit (explicit Save on wide), so its draft is left behind.
    final body = !titleOnly && d.bodyDirty ? d.bodyController.text : null;
    if (title == null && body == null) {
      if (!stay) _drafts.remove(key);
      notifyListeners();
      return true;
    }
    // A header typed at the top of the body (`status: doing`, a blank line,
    // the text) is read like the header the service parses: the status goes
    // through [setStatus] (a plain note becomes a card, with its Undo), the
    // other standard keys are kept as header fields, and the lines leave the
    // body text so a stale status is never written back by a later save.
    final typed = body == null
        ? null
        : _typedHeader(tree.find(d.uid)!.note, body);
    await updateNote(
      d.uid,
      title: title,
      text: typed == null ? body : typed.text,
      headerFields: typed?.others,
      headerStatus: typed?.status,
    );
    if (error != null) return false;
    // Deleted while this save ran: updateNote did nothing. Keep the draft.
    if (tree.find(d.uid) == null) {
      _drafts[key!] = d;
      error = _goneNote;
      notifyListeners();
      return false;
    }
    if (error == _goneNote) error = null;
    if (_drafts[key] == d) {
      if (typed != null && d.bodyController.text == body) {
        setText(d.bodyController, typed.text);
        d.markSaved(title: title, body: typed.text);
      } else {
        d.markSaved(title: title, body: body);
      }
      // Nothing typed meanwhile: the edit is done. Otherwise the newer text
      // stays as the draft, still dirty.
      if (!d.dirty && !stay) _drafts.remove(key);
    }
    notifyListeners();
    return true;
  }

  /// The status header typed at the top of [body] of note [n], or null: there
  /// is none, a key is not a standard header key, or [n] is a folder or system
  /// note. Only the status word is acted on; the rest of the header is
  /// returned as [others] and the text after it as [text].
  ({String status, Map<String, String> others, String text})? _typedHeader(
    Note n,
    String body,
  ) {
    if (isStructuralNote(n) || isFolder(n)) return null;
    try {
      checkHeaderKeys(body);
    } on FormatException {
      return null;
    }
    final p = PlanItem.fromNote(n.copyWith(description: body));
    final line = p.fields['status'];
    if (line == null || line.trim().isEmpty) return null;
    final word = canonicalStatus(line.trim().split(RegExp(r'[\s(;,]')).first);
    // Only a known Board status converts; anything else stays body text.
    if (word == null) return null;
    return (
      status: word,
      others: {
        for (final e in p.fields.entries)
          if (e.key != 'status') e.key: e.value,
      },
      text: p.text,
    );
  }

  // --- Autosave (narrow) ---
  //
  // On the narrow layout an open edit saves itself: a pause in typing saves
  // after [autosaveDelay], a change of a selector at once, and leaving the
  // item, closing it, toggling to preview or pausing the app flush what is
  // pending. Saves go through the same path as the Save button (a local save,
  // then a sync that merges with the server and keeps overlapping text in the
  // history), one at a time per item. The wide layout keeps explicit Save.

  /// How long typing must pause before the edit saves itself.
  Duration get autosaveDelay => session.autosaveDelay;
  set autosaveDelay(Duration v) => session.autosaveDelay = v;

  Map<String, Timer> get _autosaveTimers => session.autosaveTimers;
  Map<String, Future<bool>> get _flushing => session.flushing;

  /// Whether the open edit of item [uid] (note, task or event) has unsaved
  /// changes.
  bool dirtyItem(String uid) => _taskDrafts.containsKey(uid)
      ? dirtyTaskFor(uid)
      : _eventDrafts.containsKey(uid)
      ? dirtyEventFor(uid)
      : dirtyFor(uid);

  /// Whether the open edit of [uid] cannot be saved as it is (empty title,
  /// event end before start).
  bool editBlocked(String uid) {
    final n = _drafts[uid], k = _taskDrafts[uid], e = _eventDrafts[uid];
    if (e != null) return e.titleEmpty;
    if (k != null) return k.titleEmpty;
    if (n != null) return n.titleEmpty;
    return false;
  }

  /// Saves [uid] when [draft] changes (narrow only): at once when [choices]
  /// (the selector values) changed, else after the typing pause. A task's
  /// buffer has no selector, so it always takes the pause.
  void _watchDraft(String uid, Listenable draft, [Object Function()? choices]) {
    var last = choices?.call();
    draft.addListener(() {
      if (!narrow || !isEditing(uid)) return;
      final now = choices?.call();
      final picked = choices != null && now != last;
      last = now;
      _autosaveTimers.remove(uid)?.cancel();
      if (!dirtyItem(uid)) return;
      if (picked) {
        unawaited(flushEdit(uid));
      } else {
        _autosaveTimers[uid] = Timer(autosaveDelay, () {
          _autosaveTimers.remove(uid);
          unawaited(flushEdit(uid));
        });
      }
    });
  }

  /// Saves the edit of [uid] now if anything is pending, staying in edit
  /// mode. Runs after a save already in flight. False when nothing was saved
  /// (empty title, failure).
  Future<bool> flushEdit(String uid, {bool titleOnly = false}) {
    _autosaveTimers.remove(uid)?.cancel();
    final running = _flushing[uid];
    if (running != null) {
      return running.then((_) => flushEdit(uid, titleOnly: titleOnly));
    }
    final f = saveEdit(uid, titleOnly: titleOnly).whenComplete(() {
      _flushing.remove(uid);
      notifyListeners();
    });
    _flushing[uid] = f;
    // Shows "Saving" while the save runs.
    if (dirtyItem(uid)) notifyListeners();
    return f;
  }

  /// Set by the shell: shows why an edit left behind could not be saved.
  void Function(String reason)? onNotSaved;

  /// Shows the shell's "Not saved" notice for [reason] (a pick or an inline
  /// text commit that did not go through).
  void reportNotSaved(String reason) => onNotSaved?.call(reason);

  String _notSavedReason(String uid) {
    final empty = _taskDrafts.containsKey(uid)
        ? _taskDrafts[uid]!.titleEmpty
        : _eventDrafts.containsKey(uid)
        ? _eventDrafts[uid]!.titleEmpty
        : _drafts[uid]?.titleEmpty ?? false;
    return empty ? 'a title is required' : (error ?? 'could not save');
  }

  /// Flushes every pending edit (the app is going to the background): the
  /// narrow layout's drafts save themselves, and inline text (a task's or an
  /// event's) does on both layouts.
  Future<void> flushAllEdits() => Future.wait([
    for (final u in _allDraftUids())
      if (dirtyItem(u) && (narrow || isTextBuffer(u))) flushEdit(u),
  ]);

  /// Whether a save of [uid] is waiting for its typing pause or running.
  bool autosavePending(String uid) =>
      _autosaveTimers.containsKey(uid) || _flushing.containsKey(uid);

  /// After a sync: an edit with nothing typed takes the merged text, so the
  /// next save does not send back a stale copy over a remote change. The note
  /// title is a live field on both layouts (only its body is explicit-Save on
  /// wide), so this runs always, like [_rebaseTaskDrafts].
  void _rebaseDrafts() => session.rebaseDrafts();

  /// Like [_rebaseDrafts] for tasks: a buffer with nothing typed takes the
  /// text a sync brought, a buffer with typed text is left alone. The task
  /// text buffer exists on both layouts, so this runs always.
  void _rebaseTaskDrafts() => session.rebaseTaskDrafts();

  /// Like [_rebaseDrafts] for events: a buffer with nothing typed takes the
  /// text a sync brought, a buffer with typed text is left alone.
  void _rebaseEventDrafts() => session.rebaseEventDrafts();

  /// Whether [uid] is a task or event whose text is edited in place: it has
  /// no edit mode to leave, only a buffer whose text commits itself.
  bool isTextBuffer(String uid) =>
      _taskDrafts.containsKey(uid) || _eventDrafts.containsKey(uid);

  /// Commits the text buffer of [uid] (task or event) and says why when it
  /// cannot.
  Future<bool> commitTextBuffer(String uid) =>
      _taskDrafts.containsKey(uid) ? commitTaskText(uid) : commitEventText(uid);

  /// Whether item [uid] (note, task or event) is open in edit mode.
  bool isEditing(String uid) =>
      _drafts.containsKey(uid) ||
      _taskDrafts.containsKey(uid) ||
      _eventDrafts.containsKey(uid);

  void _dropDraft(String uid) {
    _drafts.remove(uid);
    _taskDrafts.remove(uid);
    _eventDrafts.remove(uid);
    // A tap on the title whose field never built must not make the next build
    // open and focus it.
    if (noteTextIntent == uid) noteTextIntent = null;
    // Leaving the edit of a note deleted elsewhere clears that notice.
    if (error == _goneNote) error = null;
    notifyListeners();
  }

  /// Leaves edit mode for [uid] (Esc, Cancel): a clean edit just closes; a
  /// dirty one asks first (save, discard or keep editing). A task's text
  /// buffer has no edit mode to leave: its text is committed and the buffer
  /// closes. False when the user keeps editing.
  Future<bool> leaveEdit(String uid) async {
    if (!isEditing(uid)) return true;
    if (isTextBuffer(uid)) {
      await commitTextBuffer(uid);
      if (!dirtyItem(uid)) _dropDraft(uid);
      return true;
    }
    if (!await _settleDrafts([uid])) return false;
    if (isEditing(uid)) _dropDraft(uid);
    return true;
  }

  /// Saves the edit of [uid] and stays in edit mode (`:w` in the Vim
  /// editor). A clean edit does nothing. False when nothing was saved.
  Future<bool> saveEdit(String uid, {bool titleOnly = false}) async {
    if (!isEditing(uid)) return true;
    if (_taskDrafts.containsKey(uid)) {
      return dirtyTaskFor(uid) ? saveTaskDraft(uid, stay: true) : true;
    }
    if (_eventDrafts.containsKey(uid)) {
      return dirtyEventFor(uid) ? saveEventDraft(uid, stay: true) : true;
    }
    return dirtyFor(uid) ? saveDraft(uid, true, titleOnly) : true;
  }

  /// Leaves edit mode for [uid] and drops the unsaved changes without asking
  /// (`:q!` in the Vim editor).
  void discardEdit(String uid) {
    if (isEditing(uid)) _dropDraft(uid);
  }

  /// Saves the edit of [uid] and leaves edit mode (Ctrl/Cmd+Enter, the Save
  /// icon). A clean edit just closes. False when nothing was saved (empty
  /// title, failure): edit mode stays.
  Future<bool> saveAndLeave(String uid) async {
    if (!isEditing(uid)) return true;
    // A task's or event's text is inline: saving it closes the buffer and
    // there is nothing else to leave.
    if (isTextBuffer(uid)) {
      final saved = await commitTextBuffer(uid);
      if (saved && !dirtyItem(uid)) _dropDraft(uid);
      return saved;
    }
    // Narrow: through the autosave queue, so it waits for a save in flight
    // (and drops the pending timer) instead of racing it.
    if (narrow) {
      await flushEdit(uid);
      if (!isEditing(uid)) return true;
    }
    if (!dirtyItem(uid)) {
      _dropDraft(uid);
      return true;
    }
    return saveDraft(uid);
  }

  /// Runs [action] once unsaved edits are settled: saved or discarded as the
  /// user chooses, or not run at all. Settles the drafts of [uids] (the peek
  /// note by default: navigating away from the peek).
  Future<void> guarded(void Function() action, {Iterable<String>? uids}) async {
    if (await _settleDrafts(uids ?? [?peekUid])) action();
  }

  /// True once the drafts of [uids] are settled (nothing to settle, saved,
  /// or discarded as the user chose); false when the user keeps editing.
  Future<bool> _settleDrafts(Iterable<String> uids) async {
    final g = leaveGuard;
    for (final u in uids) {
      final isTask = _taskDrafts.containsKey(u);
      final isEvent = _eventDrafts.containsKey(u);
      final dirty = isTask
          ? dirtyTaskFor(u)
          : isEvent
          ? dirtyEventFor(u)
          : dirtyFor(u);
      if (!dirty) {
        // A clean buffer on the way out is closed; nothing is lost.
        if (isTask) _taskDrafts.remove(u);
        if (isEvent) _eventDrafts.remove(u);
        continue;
      }
      // A task's or an event's text commits itself (a failed write keeps the
      // buffer); narrow edits save themselves too; the dialog is the fallback
      // when the save cannot go through (empty title, error).
      if (isTask || isEvent) {
        await commitTextBuffer(u);
        if (!dirtyItem(u)) {
          if (isTask) _taskDrafts.remove(u);
          if (isEvent) _eventDrafts.remove(u);
        }
        continue;
      }
      if (narrow && await flushEdit(u)) continue;
      if (g == null) continue;
      switch (await g()) {
        case DraftChoice.keep:
          return false;
        case DraftChoice.save:
          final saved = isTask
              ? await saveTaskDraft(u)
              : isEvent
              ? await saveEventDraft(u)
              : await saveDraft(u);
          if (!saved) return false;
        case DraftChoice.discard:
          if (isTask) {
            _taskDrafts.remove(u);
          } else if (isEvent) {
            _eventDrafts.remove(u);
          } else {
            _drafts.remove(u);
          }
      }
    }
    return true;
  }

  Note? get peek => peekUid == null ? null : tree.find(peekUid!)?.note;

  /// The task shown in the peek, if the peek holds a task.
  Task? get peekTask => peekUid == null ? null : _taskById(peekUid!);

  /// The event shown in the peek, if the peek holds an event.
  Event? get peekEvent => peekUid == null ? null : _eventById(peekUid!);

  /// The peek holds a note, a task or an event.
  bool get hasPeek => peek != null || peekTask != null || peekEvent != null;

  /// Shows note [uid] in the peek (null closes it). A note that has a main
  /// tab is focused there instead: it lives in one place.
  void select(String? uid) {
    if (uid != null && _tabs.contains(_tabOf(uid))) {
      _show(_tabOf(uid));
      return;
    }
    // Showing a note outside the open folder leaves the folder. Narrow keeps
    // it: the pill still names the project and Back or Home returns to it,
    // while the item shows as the page it is.
    if (!narrow &&
        uid != null &&
        !_isTask(uid) &&
        !_isEvent(uid) &&
        scopeUid != null &&
        uid != scopeUid &&
        !tree.descendants(scopeUid!).any((n) => n.uid == uid)) {
      scopeUid = null;
    }
    _setPeek(uid);
    notifyListeners();
  }

  void setView(ViewMode v) {
    view = v;
    notifyListeners();
  }

  void setQuery(String q) {
    query = q;
    notifyListeners();
  }

  void setBoardQuery(String q) {
    boardQuery = q;
    notifyListeners();
  }

  /// Clears the search text (and its field), leaving tag and folder alone.
  void clearSearch() {
    searchController.clear();
    setQuery('');
  }

  void setTag(String? t) {
    tag = tag == t ? null : t;
    notifyListeners();
  }

  void toggle(String uid) {
    if (!collapsed.remove(uid)) collapsed.add(uid);
    _saveCollapsed();
    notifyListeners();
  }

  /// Collapses every folder that has children, or expands all when none is
  /// open (the side menu's fold button).
  void toggleAllFolders() {
    final parents = <String>[];
    void walk(List<NoteNode> nodes) {
      for (final n in nodes) {
        if (n.children.isNotEmpty) parents.add(n.note.uid);
        walk(n.children);
      }
    }

    walk(tree.roots);
    final anyOpen = parents.any((u) => !collapsed.contains(u));
    collapsed.clear();
    if (anyOpen) collapsed.addAll(parents);
    _saveCollapsed();
    notifyListeners();
  }

  String get _foldersKey => 'davdart.folders.collapsed.v1.$_spaceKey';

  void _saveCollapsed() {
    if (collapsed.isEmpty) {
      prefs?.remove(_foldersKey);
    } else {
      prefs?.write(_foldersKey, jsonEncode(collapsed.toList()));
    }
  }

  /// Brings back the folders this Space had collapsed, dropping uids that no
  /// longer exist. Nothing saved (or a corrupt value) means all expanded.
  void _restoreCollapsed() {
    collapsed.clear();
    final raw = prefs?.read(_foldersKey);
    if (raw == null) return;
    try {
      final v = jsonDecode(raw);
      if (v is! List) return;
      for (final u in v) {
        if (u is String && tree.find(u) != null) collapsed.add(u);
      }
      if (collapsed.length != v.length) _saveCollapsed();
    } catch (_) {
      // Corrupt value: ignored, the next toggle overwrites it.
    }
  }

  // ---- The selected day and the Home Board's kinds ----

  String get _homeCalKey => 'davdart.home.cal.open.v1.$_spaceKey';

  String get _homeHiddenKey => 'davdart.home.hidden.v1.board.$_spaceKey';

  /// Status columns hidden on the Home Board (per Space, saved).
  Set<String> homeHiddenCols() {
    final raw = prefs?.read(_homeHiddenKey);
    return {...?raw?.split(',').where((c) => c.isNotEmpty)};
  }

  /// The Columns menu: every column now present, then saved hidden names that
  /// are absent (so they can be shown again), and which of them are hidden.
  /// Hidden is empty when everything would be (the board then shows all). The
  /// third set is every name shown unchecked: those hidden on the board plus
  /// absent saved ones (for the check marks and label).
  (List<String>, Set<String>, Set<String>) homeColumnChoices() {
    final present = [for (final c in homeColumns(all: true)) c.$1];
    final saved = homeHiddenCols();
    final names = [
      ...present,
      ...(saved.where((c) => !present.contains(c)).toList()..sort()),
    ];
    final hidden = saved.intersection(present.toSet());
    final effective = hidden.length >= present.length ? <String>{} : hidden;
    return (
      names,
      effective,
      {...effective, ...saved.where((c) => !present.contains(c))},
    );
  }

  /// Shows or hides a column; the last visible column cannot be hidden.
  void toggleHomeCol(String name) {
    final saved = homeHiddenCols();
    if (!saved.remove(name)) {
      final (names, hidden, _) = homeColumnChoices();
      final present = [for (final c in homeColumns(all: true)) c.$1];
      if (names.contains(name) &&
          present.every((c) => c == name || hidden.contains(c))) {
        return;
      }
      saved.add(name);
    }
    if (saved.isEmpty) {
      prefs?.remove(_homeHiddenKey);
    } else {
      prefs?.write(_homeHiddenKey, (saved.toList()..sort()).join(','));
    }
    nav.boardOpen.remove('done#all');
    notifyListeners();
  }

  /// The narrow Home calendar is expanded to the month grid (per Space).
  bool get homeCalOpen => prefs?.read(_homeCalKey) == 'true';

  void setHomeCalOpen(bool open) {
    if (open == homeCalOpen) return;
    if (open) {
      prefs?.write(_homeCalKey, 'true');
    } else {
      prefs?.remove(_homeCalKey);
    }
    notifyListeners();
  }

  String _homeCardKey(String slug) =>
      'davdart.home.card.collapsed.v1.$slug.$_spaceKey';

  /// A Home day card (`tasks`, `events`) is collapsed (per Space).
  bool homeCardCollapsed(String slug) =>
      prefs?.read(_homeCardKey(slug)) == 'true';

  void setHomeCardCollapsed(String slug, bool c) {
    if (c == homeCardCollapsed(slug)) return;
    if (c) {
      prefs?.write(_homeCardKey(slug), 'true');
    } else {
      prefs?.remove(_homeCardKey(slug));
    }
    notifyListeners();
  }

  /// Tags a user can filter by (status tags are shown as columns instead).
  List<String> get tags => ({
    for (final n in notes)
      for (final c in n.categories)
        if (!c.startsWith('status-') && !c.startsWith('kind-')) c,
  }.toList()..sort());

  /// Whether [n] passes the tag filter and the search [q].
  bool _matchesQuery(Note n, String q) {
    if (tag != null && !n.categories.contains(tag)) return false;
    return matchesSearch(q, title: n.summary, description: n.description);
  }

  bool matches(Note n) => _matchesQuery(n, query);

  /// The notes under [scope] (null: the whole Space, including the projects
  /// layer), before any search or Filter. Cards are left out unless [cards]
  /// (the Board's source); the Notes lists never show them.
  List<Note> notesIn(String? scope, {bool cards = false}) {
    final inScope = scope == null
        ? null
        : {for (final n in tree.descendants(scope)) n.uid};
    return [
      for (final n in notes)
        if (!isFolder(n) &&
            (cards || !isCard(n)) &&
            (inScope == null || inScope.contains(n.uid)))
          n,
    ]..sort(NoteTree.byCreated);
  }

  /// Notes after search and tag filters, under [scope] (null: the whole
  /// Space, including the projects layer).
  List<Note> filteredIn(String? scope, {bool cards = false}) => [
    for (final n in notesIn(scope, cards: cards))
      if (matches(n)) n,
  ];

  /// Notes after search and tag filters, in the open scope.
  List<Note> get filtered => filteredIn(scopeUid);

  /// The Board's cards: notes marked as cards ([isCard]) under the folder
  /// scope, the tag filters and the search. Tasks and plain notes are not on
  /// the Board. [wholeSpace] drops the scope: Home's workspace Board shows
  /// the whole Space, projects included.
  List<BoardItem> get homeItems => homeItemsIn();

  List<BoardItem> homeItemsIn({bool wholeSpace = false}) {
    final q = boardQuery;
    return [
      for (final n in notesIn(wholeSpace ? null : scopeUid, cards: true))
        if (isCard(n) &&
            _matchesQuery(n, q) &&
            PlanItem.fromNote(n).status != null)
          BoardItem.note(n),
    ];
  }

  /// Board columns in board order: the fixed statuses in use, then Other.
  /// Canceled has its
  /// own column (its cards are dimmed). Each column is sorted by
  /// [compareBoardItems]; the hidden columns are applied, [all] keeps them
  /// (the toggle's list). [wholeSpace] is Home's unscoped Board.
  List<(String, List<BoardItem>)> homeColumns({
    bool all = false,
    bool wholeSpace = false,
  }) {
    final by = <String, List<BoardItem>>{};
    for (final i in homeItemsIn(wholeSpace: wholeSpace)) {
      final raw = PlanItem.fromNote(i.note!).status!;
      (by[statusColumn(canonicalStatus(raw) ?? raw)] ??= []).add(i);
    }
    final keys = [
      ...boardOrder.where(by.containsKey),
      if (by.containsKey(otherColumn)) otherColumn,
    ];
    final cols = [
      for (final k in keys)
        if (by[k]!.isNotEmpty) (k, by[k]!..sort(compareBoardItems)),
    ];
    return all ? cols : _visibleCols(cols);
  }

  List<(String, List<T>)> _visibleCols<T>(List<(String, List<T>)> cols) {
    final hidden = homeHiddenCols();
    final shown = [
      for (final c in cols)
        if (!hidden.contains(c.$1)) c,
    ];
    return shown.isEmpty ? cols : shown;
  }

  /// Board columns in a stable order: the fixed statuses that are in use,
  /// then Other (words outside the set), then notes with no status, which are
  /// left out when [includeNoStatus] is false (Home shows work items only).
  /// Within a column notes sort by priority (high first, none last), then
  /// creation.
  List<(String, List<Note>)> columns({bool includeNoStatus = true}) {
    final by = <String, List<Note>>{};
    // The notes board (View > Board) shows cards only, like the Board.
    for (final n in filteredIn(scopeUid, cards: true)) {
      if (!isCard(n)) continue;
      final s = PlanItem.fromNote(n).status;
      if (s == null && !includeNoStatus) continue;
      (by[s == null ? 'notes' : statusColumn(s)] ??= []).add(n);
    }
    final keys = [
      ...boardOrder.where(by.containsKey),
      if (by.containsKey(otherColumn)) otherColumn,
      if (by.containsKey('notes')) 'notes',
    ];
    return [
      for (final k in keys) (k, [...by[k]!]..sort(byPriority)),
    ];
  }

  /// Priority first (high, medium, low, none), then creation: the order of a
  /// note column.
  static int byPriority(Note a, Note b) {
    int rank(Note n) => PlanItem.fromNote(n).priority ?? 10;
    final c = rank(a).compareTo(rank(b));
    return c != 0 ? c : NoteTree.byCreated(a, b);
  }
}
