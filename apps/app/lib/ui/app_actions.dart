import 'popover_track.dart';
import 'key_nav_ui.dart';

import 'dart:async';

import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';

import '../state/app_action.dart';
import '../state/app_state.dart';
import '../state/key_nav.dart';
import '../state/tab_state.dart';
import '../state/workspace_session.dart' show WorkspacePage;
import 'account_dialog.dart';
import 'connect_flow.dart' show showAddAgentDialog;
import 'agents_dialog.dart';
import 'edit_note_dialog.dart';
import 'event_menu.dart';
import 'property/property_dialog.dart';
import 'move_space_dialog.dart';
import 'new_folder_dialog.dart';
import 'new_note_dialog.dart';
import 'scope_bar.dart';
import 'section_registry.dart' show homeLabel;
import 'new_space_dialog.dart';
import 'projects_panel.dart';
import 'parts.dart';
import 'task_menu.dart';
import 'section_label.dart';
import 'theme.dart';

/// The uid of the note, task or event the user is on: the one open full page,
/// else the peek, else the task picked in the Tasks list.
String? selectedItemUid(AppState s) {
  final u =
      s.mainItemUid ?? (s.hasPeek ? s.peekUid : null) ?? s.selectedTaskUid;
  return u != null && s.findItem(u) != null ? u : null;
}

/// The selected item itself: a [Note], [Task] or [Event], or null.
Object? selectedItem(AppState s) {
  final u = selectedItemUid(s);
  return u == null ? null : s.findItem(u);
}

/// The uid an item action works on. While the keyboard is in use: the row
/// under the cursor in a list area, the peek's item in the peek; otherwise
/// the one open or picked (see [selectedItemUid]).
String? actionTargetUid(AppState s) {
  final nav = s.nav;
  if (nav.shown) {
    final a = nav.area;
    if (a == NavArea.rail) return null;
    if (a == NavArea.peek) return s.hasPeek ? s.peekUid : null;
    final list = navListId(s, a);
    if (list != null) {
      final u = nav.cursorEntry(list)?.uid;
      return u != null && s.findItem(u) != null ? u : null;
    }
  }
  return selectedItemUid(s);
}

/// The item [actionTargetUid] names: a [Note], [Task] or [Event], or null.
Object? targetItem(AppState s) {
  final u = actionTargetUid(s);
  return u == null ? null : s.findItem(u);
}

/// How far j and k scroll an open item page, per press (px).
const _pageStep = 64.0;

/// The item in edit mode that Esc or Ctrl+Enter act on: the editor of the
/// area holding the primary focus, else the focused area (peek or main page). Null when that area has no editor
/// open, even if another area has one: Esc then keeps its area-level meaning.
String? editingUid(AppState s) {
  final u = switch (focusedAreaOf() ?? s.nav.area) {
    NavArea.peek => s.hasPeek ? s.peekUid : null,
    NavArea.main => s.mainItemUid,
    _ => null,
  };
  return u != null && s.isEditing(u) ? u : null;
}

/// Gives the side panel the keyboard focus, on its list's cursor.
void focusPanel(AppState s) {
  void f() => s.nav.focusArea(NavArea.panel, list: navListId(s, NavArea.panel));
  f();
  WidgetsBinding.instance.addPostFrameCallback((_) => f());
}

/// Gives the main area the keyboard focus, on its page's list.
void focusMain(AppState s) {
  void f() => s.nav.focusArea(NavArea.main, list: navListId(s, NavArea.main));
  f();
  WidgetsBinding.instance.addPostFrameCallback((_) => f());
}

Future<void> _openCursor(ActionContext c, OpenMode? mode) async {
  final s = c.state;
  final list = navListId(s, s.nav.area);
  if (list == null) return;
  await s.nav.cursorEntry(list)?.open?.call(mode);
}

/// h, Left: collapse the folder under the cursor, else go to its parent,
/// else (not in a notes tree) focus the area to the left.
void _left(ActionContext c) {
  final s = c.state;
  final nav = s.nav;
  final list = navListId(s, nav.area);
  final entry = list == null ? null : nav.cursorEntry(list);
  final uid = entry?.tree == true ? entry?.uid : null;
  final node = uid == null ? null : s.tree.find(uid);
  if (node != null) {
    if (node.children.isNotEmpty && !s.collapsed.contains(uid)) {
      s.toggle(uid!);
      return;
    }
    final parent = node.parent?.note.uid;
    if (parent != null) {
      nav.setCursor(list!, parent, dir: -1);
      return;
    }
  }
  if (nav.area == NavArea.main &&
      navListId(s, NavArea.main) == KeyNav.homeList &&
      nav.homeSide(-1)) {
    return;
  }
  nav.moveArea(-1, (a) => navListId(s, a));
}

/// l, Right: expand the folder under the cursor, else step into it, else
/// focus the area to the right.
void _right(ActionContext c) {
  final s = c.state;
  final nav = s.nav;
  final list = navListId(s, nav.area);
  final entry = list == null ? null : nav.cursorEntry(list);
  final uid = entry?.tree == true ? entry?.uid : null;
  final node = uid == null ? null : s.tree.find(uid);
  if (node != null && node.children.isNotEmpty) {
    if (s.collapsed.contains(uid)) {
      s.toggle(uid!);
    } else {
      nav.setCursor(list!, node.children.first.note.uid, dir: 1);
    }
    return;
  }
  if (nav.area == NavArea.main &&
      navListId(s, NavArea.main) == KeyNav.homeList &&
      nav.homeSide(1)) {
    return;
  }
  nav.moveArea(1, (a) => navListId(s, a));
}

bool _canEditTarget(AppState s) => switch (targetItem(s)) {
  Note() => s.editable,
  Task() => s.tasksEditable,
  Event() => s.eventsEditable,
  _ => false,
};

/// The one list of actions, built from the current [state]. Disabled actions
/// are still in the list (see [AppAction.enabled]); the palette hides them.
///
/// To add an action: append an [AppAction] here with a new stable id, call
/// existing [AppState] methods or dialogs from `run`, and add a test line.
List<AppAction> buildActions(AppState state) {
  bool yes(AppState _) => true;
  bool notes(AppState s) => s.editable;
  // A page of the open workspace, or the Inbox (Home's third tab).
  AppAction go(
    String id,
    String title,
    Section sec,
    List<String> kw,
    String? key, {
    bool Function(AppState s)? enabled,
  }) => AppAction(
    id: id,
    title: title,
    group: 'Go to',
    keywords: ['open', 'show', ...kw],
    shortcuts: [if (key != null) 'g $key'],
    enabled: enabled ?? yes,
    run: (c) {
      if (sec == Section.inbox) {
        c.state.showInbox();
      } else {
        c.state.showWorkspacePage(
          sec == Section.tasks ? WorkspacePage.tasks : WorkspacePage.calendar,
        );
      }
      focusMain(c.state);
    },
  );
  AppAction key(
    String id,
    String title,
    String group,
    List<String> keys,
    FutureOr<void> Function(ActionContext c) run, {
    bool Function(AppState s)? enabled,
  }) => AppAction(
    id: id,
    title: title,
    group: group,
    shortcuts: keys,
    listed: false,
    enabled: enabled ?? yes,
    run: run,
  );
  void motion(ActionContext c, int sign) {
    final n = c.state.nav;
    final by = n.takeCount() * sign;
    final l = navListId(c.state, n.area);
    if (l != null) {
      n.move(l, by);
    } else {
      // An open item page scrolls instead of moving a cursor.
      if (!PopoverTracker.instance.active) {
        n.scrollPageBy(n.area, by * _pageStep);
      }
    }
  }

  bool itemIs<T>(AppState s) => targetItem(s) is T;

  final actions = [
    AppAction(
      id: 'palette.open',
      title: 'Command palette',
      group: 'App',
      keywords: const ['actions', 'commands', 'search'],
      shortcuts: const ['Ctrl+K', 'Cmd+K', ':'],
      enabled: yes,
      run: (c) => c.openPalette?.call(),
    ),
    AppAction(
      id: 'go.home',
      title: 'Go to $homeLabel',
      group: 'Go to',
      keywords: const ['open', 'today', 'dashboard', 'overview'],
      shortcuts: const ['g h'],
      enabled: yes,
      run: (c) async {
        // My work is a global view: no Space is switched.
        await c.state.activateTab(null);
        c.state.showMyWork();
        // g h opens Home on Today, not on the tab it was last on.
        c.state.setMyWorkTab(MyWorkTab.today);
        void f() => c.state.nav.focusArea(
          NavArea.main,
          list: navListId(c.state, NavArea.main),
        );
        f();
        WidgetsBinding.instance.addPostFrameCallback((_) => f());
      },
    ),
    go(
      'go.tasks',
      'Go to Tasks',
      Section.tasks,
      const ['todo', 'list'],
      't',
      enabled: (s) => !s.noWorkspace && s.supportsTasks,
    ),
    go(
      'go.events',
      'Go to Calendar',
      Section.events,
      const ['agenda', 'calendar', 'events'],
      'e',
      enabled: (s) => !s.noWorkspace && s.supportsEvents,
    ),
    go(
      'go.inbox',
      'Go to Inbox',
      Section.inbox,
      const ['captured', 'assigned'],
      'i',
      enabled: (s) => s.supportsNotes || s.inWorkspace,
    ),
    AppAction(
      id: 'go.project',
      title: 'Go to project...',
      group: 'Go to',
      keywords: const ['project', 'picker', 'scope', 'open'],
      shortcuts: const ['g p'],
      enabled: (s) => s.projectsByRecent.isNotEmpty || s.scopeUid != null,
      run: (c) => c.openPalette?.call(mode: PaletteMode.projects),
    ),
    // The open Space's projects, the recent ones first, then the way back to
    // the whole Space.
    for (final p in state.projectsByRecent)
      AppAction(
        id: 'project.go.${p.uid}',
        title: 'Go to project: ${p.summary.isEmpty ? 'Untitled' : p.summary}',
        group: 'Go to',
        keywords: const ['project', 'folder', 'scope', 'open'],
        enabled: (s) => s.mainProjectUid != p.uid,
        run: (c) => c.state.guarded(() => c.state.openProjectTab(p.uid)),
      ),
    AppAction(
      id: 'project.pin',
      title: 'Pin project to Home',
      group: 'Go to',
      keywords: const ['project', 'pin', 'dock', 'favourite'],
      enabled: (s) =>
          s.mainProjectUid != null && !s.isProjectPinned(s.mainProjectUid!),
      run: (c) => c.state.toggleProjectPin(c.state.mainProjectUid!),
    ),
    AppAction(
      id: 'project.unpin',
      title: 'Unpin project from Home',
      group: 'Go to',
      keywords: const ['project', 'unpin', 'dock', 'favourite'],
      enabled: (s) =>
          s.mainProjectUid != null && s.isProjectPinned(s.mainProjectUid!),
      run: (c) => c.state.toggleProjectPin(c.state.mainProjectUid!),
    ),
    AppAction(
      id: 'project.go.all',
      title: 'Back to all projects',
      group: 'Go to',
      keywords: const [
        'project',
        'all',
        'space',
        'scope',
        'everything',
        'back',
        'whole',
      ],
      enabled: (s) => s.scopeUid != null,
      run: (c) => c.state.guarded(() => leaveProject(c.state)),
    ),
    AppAction(
      id: 'note.new',
      title: 'New note',
      group: 'Create',
      keywords: const ['add', 'create', 'page'],
      enabled: notes,
      run: (c) => showNewNoteDialog(
        c.context,
        c.state,
        personal: createsTopLevel(c.state),
      ),
    ),
    AppAction(
      id: 'project.task.new',
      title: newTaskInsideLabel,
      group: 'Create',
      keywords: const ['add', 'create', 'todo', 'task', 'project'],
      enabled: (s) => s.tasksEditable && s.mainProjectUid != null,
      run: (c) => showNewTaskDialog(
        c.context,
        c.state,
        parentUid: c.state.mainProjectUid,
      ),
    ),
    AppAction(
      id: 'folder.new',
      title: 'New folder',
      group: 'Create',
      keywords: const ['add', 'create', 'directory'],
      enabled: notes,
      run: (c) => showNewFolderDialog(c.context, c.state),
    ),
    AppAction(
      id: 'project.new',
      title: 'New project',
      group: 'Create',
      keywords: const ['add', 'create', 'projects'],
      enabled: notes,
      run: (c) => showNewProjectDialog(c.context, c.state),
    ),
    AppAction(
      id: 'task.new',
      title: 'New task',
      group: 'Create',
      keywords: const ['add', 'create', 'todo'],
      enabled: (s) => s.tasksEditable,
      run: (c) => showNewTaskDialog(
        c.context,
        c.state,
        personal: createsTopLevel(c.state),
      ),
    ),
    AppAction(
      id: 'event.new',
      title: 'New event',
      group: 'Create',
      keywords: const ['add', 'create', 'meeting', 'appointment'],
      enabled: (s) => s.eventsEditable,
      run: (c) => showNewEventDialog(
        c.context,
        c.state,
        personal: createsTopLevel(c.state),
      ),
    ),
    for (final sp in state.spaces)
      AppAction(
        id: 'space.switch.${sp.id}',
        title: 'Switch to workspace: ${sp.name}',
        group: 'Workspace',
        keywords: const ['space', 'switch', 'change', 'open'],
        enabled: (s) => s.currentSpaceId != sp.id,
        run: (c) => c.state.switchSpace(sp.id),
      ),
    AppAction(
      id: 'space.new',
      title: 'New Workspace',
      group: 'Workspace',
      keywords: const ['add', 'create', 'collection'],
      enabled: (s) => s.catalog != null,
      run: (c) => showNewSpaceDialog(c.context, c.state),
    ),
    AppAction(
      id: 'panel.toggle',
      title: state.sidebarCollapsed ? 'Show left panel' : 'Hide left panel',
      group: 'Panes',
      keywords: const ['toggle', 'left', 'panel', 'sidebar', 'fold', 'list'],
      shortcuts: const ['b'],
      enabled: yes,
      run: (c) => c.state.setSidebarCollapsed(!c.state.sidebarCollapsed),
    ),
    AppAction(
      id: 'peek.toggle',
      title: state.peekCollapsed ? 'Expand peek' : 'Collapse peek',
      group: 'Panes',
      keywords: const ['peek', 'side', 'detail', 'fold', 'hide', 'show'],
      shortcuts: const ['p'],
      enabled: (s) => s.hasPeek,
      run: (c) => c.state.setPeekCollapsed(!c.state.peekCollapsed),
    ),
    AppAction(
      id: 'peek.close',
      title: 'Close peek',
      group: 'Panes',
      keywords: const ['peek', 'side', 'detail', 'dismiss'],
      enabled: (s) => s.hasPeek,
      run: (c) => c.state.guarded(() => c.state.select(null)),
    ),
    AppAction(
      id: 'peek.promote',
      title: 'Move peek to a main tab',
      group: 'Panes',
      keywords: const ['promote', 'peek', 'open', 'full', 'page'],
      shortcuts: const ['P'],
      enabled: (s) => s.hasPeek,
      run: (c) => c.state.promote(),
    ),
    AppAction(
      id: 'tab.close',
      title: 'Close current tab',
      group: 'Tabs',
      keywords: const ['close', 'tab'],
      shortcuts: const ['Ctrl+W', 'Cmd+W', 'q'],
      enabled: (s) => s.activeTab != null,
      run: (c) => c.state.closeActiveTab(),
    ),
    AppAction(
      id: 'tab.next',
      title: 'Next tab',
      group: 'Tabs',
      keywords: const ['tab', 'switch', 'forward'],
      shortcuts: const [']'],
      enabled: (s) => s.tabs.isNotEmpty,
      run: (c) => _stepTab(c.state, 1),
    ),
    AppAction(
      id: 'tab.previous',
      title: 'Previous tab',
      group: 'Tabs',
      keywords: const ['tab', 'switch', 'back'],
      shortcuts: const ['['],
      enabled: (s) => s.tabs.isNotEmpty,
      run: (c) => _stepTab(c.state, -1),
    ),
    AppAction(
      id: 'setting.open-mode',
      title: state.openMode == OpenMode.peek
          ? 'Open items in Main instead of Peek'
          : 'Open items in Peek instead of Main',
      group: 'Settings',
      keywords: const ['setting', 'open', 'mode', 'peek', 'main', 'click'],
      enabled: yes,
      run: (c) => c.state.setOpenMode(
        c.state.openMode == OpenMode.peek ? OpenMode.main : OpenMode.peek,
      ),
    ),
    AppAction(
      id: 'go.settings',
      title: 'Open Settings',
      group: 'Settings',
      keywords: const ['preferences', 'options', 'configure'],
      enabled: yes,
      run: (c) => c.state.setSection(Section.settings),
    ),
    AppAction(
      id: 'agents.open',
      title: 'Open Agents',
      group: 'Settings',
      keywords: const ['bot', 'mcp', 'token', 'roster', 'webhook'],
      enabled: yes,
      run: (c) => showAgentsDialog(c.context, c.state),
    ),
    AppAction(
      id: 'agents.add',
      title: 'Add agent',
      group: 'Settings',
      keywords: const ['bot', 'mcp', 'token', 'connect', 'new'],
      enabled: yes,
      run: (c) async {
        final ctx = c.context;
        await c.state.agents.ensureLoaded();
        if (!ctx.mounted) return;
        // No agents API here: the Agents screen says why.
        if (c.state.agents.available) {
          showAddAgentDialog(ctx, c.state);
        } else {
          showAgentsDialog(ctx, c.state);
        }
      },
    ),
    AppAction(
      id: 'go.account',
      title: 'Open Account',
      group: 'Settings',
      keywords: const ['sign', 'login', 'user', 'server', 'workspaces'],
      enabled: (s) => s.canSignIn,
      run: (c) => c.state.setSection(Section.account),
    ),
    AppAction(
      id: 'account.sign-in',
      title: 'Sign in',
      group: 'Settings',
      keywords: const ['login', 'account', 'server'],
      enabled: (s) => s.canSignIn && s.accountUser == null,
      run: (c) => showAccountDialog(c.context, c.state),
    ),
    AppAction(
      id: 'sync.now',
      title: 'Sync this workspace',
      group: 'Sync',
      keywords: const ['synchronise', 'synchronize', 'server', 'update'],
      enabled: (s) => s.connected,
      run: (c) => c.state.sync(),
    ),
    AppAction(
      id: 'spaces.refresh',
      title: 'Refresh workspaces',
      group: 'Sync',
      keywords: const ['reload', 'scan', 'collections', 'account', 'server'],
      enabled: (s) => s.accountUser != null,
      run: (c) => c.state.refreshSpaces(),
    ),
    AppAction(
      id: 'help.keyboard',
      title: 'Keyboard help',
      group: 'App',
      keywords: const ['help', 'keys', 'keyboard', 'shortcuts', 'bindings'],
      shortcuts: const ['?'],
      enabled: yes,
      run: (c) => showKeyboardHelp(c.context, c.state),
    ),
    AppAction(
      id: 'item.delete',
      title: 'Delete selected item',
      group: 'Selected item',
      destructive: true,
      keywords: const ['remove', 'trash', 'note', 'task', 'event'],
      shortcuts: const ['D'],
      enabled: _canEditTarget,
      run: (c) => switch (targetItem(c.state)) {
        final Note n => confirmDeleteNote(c.context, c.state, n),
        final Task t => confirmDeleteTask(c.context, c.state, t),
        final Event e => confirmDeleteEvent(c.context, c.state, e),
        _ => null,
      },
    ),
    AppAction(
      id: 'task.toggle',
      title: switch (targetItem(state)) {
        final Task t when t.isClosed => 'Reopen selected task',
        _ => 'Complete selected task',
      },
      group: 'Selected item',
      keywords: const ['done', 'finish', 'check', 'reopen', 'task'],
      enabled: _canToggleTask,
      run: (c) => _toggleTask(c.state),
    ),
    AppAction(
      id: 'item.move-space',
      title: 'Move selected item to another workspace',
      group: 'Selected item',
      keywords: const ['move', 'space', 'transfer'],
      enabled: (s) => s.spaces.length > 1 && _canEditTarget(s),
      run: (c) => switch (targetItem(c.state)) {
        final Note n => showMoveSpaceDialog(c.context, c.state, n),
        final Task t => showMoveTaskDialog(c.context, c.state, t),
        final Event e => showMoveEventDialog(c.context, c.state, e),
        _ => null,
      },
    ),
    AppAction(
      id: 'note.move-folder',
      title: 'Move selected note to a project…',
      group: 'Selected item',
      keywords: const ['move', 'project', 'personal', 'folder', 'parent'],
      enabled: (s) => itemIs<Note>(s) && s.editable,
      run: (c) {
        final n = targetItem(c.state);
        return n is Note
            ? showMoveToParentDialog(c.context, c.state, n.uid)
            : null;
      },
    ),
    AppAction(
      id: 'item.mark-read',
      title: 'Mark selected item as read',
      group: 'Selected item',
      keywords: const ['seen', 'dot', 'unread', 'new', 'clear'],
      enabled: (s) {
        final u = actionTargetUid(s);
        return u != null && s.isUnseen(u);
      },
      run: (c) {
        final u = actionTargetUid(c.state);
        if (u != null) c.state.markSeen(u);
      },
    ),
    AppAction(
      id: 'seen.mark-all',
      title: 'Mark all as read',
      group: 'App',
      keywords: const ['seen', 'dot', 'unread', 'new', 'clear', 'everything'],
      enabled: (s) => s.unseenUids.isNotEmpty,
      run: (c) => c.state.markAllSeen(),
    ),
    AppAction(
      id: 'item.edit',
      title: 'Edit selected item',
      group: 'Selected item',
      keywords: const ['change', 'rename', 'note', 'task', 'event'],
      shortcuts: const ['e'],
      enabled: _canEditTarget,
      run: (c) async {
        final s = c.state;
        final uid = actionTargetUid(s);
        if (uid == null) return;
        if (uid != s.mainItemUid && uid != s.peekUid) {
          if (!await s.openNote(uid)) return;
        }
        switch (s.findItem(uid)) {
          case Note():
            s.startEdit(uid, false);
          case Task():
            s.startTaskEdit(uid);
          case Event():
            s.startEventEdit(uid);
          default:
        }
      },
    ),
    AppAction(
      id: 'key.complete',
      title: 'Complete or reopen the task, or close the tab',
      group: 'Edit',
      shortcuts: const ['x'],
      listed: false,
      enabled: (s) =>
          s.selecting ||
          _canToggleTask(s) ||
          (s.nav.area == NavArea.main && s.activeTab != null),
      // While items are picked, x picks or drops the row under the cursor.
      run: (c) => c.state.selecting
          ? _pickCursor(c.state)
          : _canToggleTask(c.state)
          ? _toggleTask(c.state)
          : c.state.closeActiveTab(),
    ),
    AppAction(
      id: 'select.toggle',
      title: 'Select the item under the cursor',
      group: 'Selected item',
      keywords: const ['pick', 'bulk', 'multiple', 'check', 'toggle'],
      shortcuts: const ['v'],
      enabled: (s) {
        final u = actionTargetUid(s);
        return u != null && s.selectable(u);
      },
      run: (c) => _pickCursor(c.state),
    ),
    AppAction(
      id: 'select.all',
      title: 'Select all in view',
      group: 'Selected item',
      keywords: const ['pick', 'bulk', 'multiple', 'everything'],
      enabled: (s) => s.viewUids().any(s.selectable),
      run: (c) => c.state.selectAll(c.state.viewUids()),
    ),
    AppAction(
      id: 'select.clear',
      title: 'Clear selection',
      group: 'Selected item',
      keywords: const ['pick', 'bulk', 'multiple', 'deselect', 'none'],
      enabled: (s) => s.selecting,
      run: (c) => c.state.clearSelection(),
    ),
    AppAction(
      id: 'item.new',
      title: 'New note, task or event for this page',
      group: 'Create',
      shortcuts: const ['n'],
      enabled: (s) => switch (s.createSection ?? s.section) {
        Section.tasks => s.tasksEditable,
        Section.events => s.eventsEditable,
        Section.projects => s.editable,
        _ => false,
      },
      run: (c) => switch (c.state.createSection ?? c.state.section) {
        Section.tasks => showNewTaskDialog(
          c.context,
          c.state,
          personal: createsTopLevel(c.state),
        ),
        Section.events => showNewEventDialog(
          c.context,
          c.state,
          personal: createsTopLevel(c.state),
        ),
        Section.projects => showNewProjectDialog(c.context, c.state),
        _ => null,
      },
    ),
    AppAction(
      id: 'search.focus',
      title: 'Search this view',
      group: 'Go to',
      keywords: const ['find', 'filter', 'query'],
      shortcuts: const ['/'],
      listed: false,
      enabled: yes,
      run: (c) {
        // The main-area view's own search box (the Notes page, the Tasks page,
        // the Board, the Calendar). A view without one (Home's overview, an
        // item page) opens the command palette.
        if (c.state.nav.requestViewSearch()) return;
        c.openPalette?.call();
      },
    ),
    AppAction(
      id: 'setting.vim-keys',
      title: state.vimKeys ? 'Turn Vim keys off' : 'Turn Vim keys on',
      group: 'Settings',
      keywords: const ['setting', 'keyboard', 'vim', 'keys', 'shortcuts'],
      enabled: yes,
      run: (c) => c.state.setVimKeys(!c.state.vimKeys),
    ),
    AppAction(
      id: 'setting.vim-editor',
      title: state.vimEditor ? 'Turn Vim editing off' : 'Turn Vim editing on',
      group: 'Settings',
      keywords: const ['setting', 'keyboard', 'vim', 'editor', 'modal', 'text'],
      enabled: yes,
      run: (c) => c.state.setVimEditor(!c.state.vimEditor),
    ),
    key('nav.down', 'Move down', 'Navigation', const ['j', 'Down'], (c) {
      motion(c, 1);
    }),
    key('nav.up', 'Move up', 'Navigation', const ['k', 'Up'], (c) {
      motion(c, -1);
    }),
    key('nav.first', 'First item', 'Navigation', const ['g g', 'Home'], (c) {
      final l = navListId(c.state, c.state.nav.area);
      if (l != null) {
        c.state.nav.jump(l, last: false);
      } else {
        c.state.nav.scrollPageTo(c.state.nav.area, end: false);
      }
    }),
    key('nav.last', 'Last item', 'Navigation', const ['G', 'End'], (c) {
      final l = navListId(c.state, c.state.nav.area);
      if (l != null) {
        c.state.nav.jump(l, last: true);
      } else {
        c.state.nav.scrollPageTo(c.state.nav.area, end: true);
      }
    }),
    key(
      'nav.left',
      'Collapse folder or go to parent; else focus left',
      'Navigation',
      const ['h', 'Left'],
      _left,
    ),
    key(
      'nav.right',
      'Expand folder or step in; else focus right',
      'Navigation',
      const ['l', 'Right'],
      _right,
    ),
    key(
      'nav.section-prev',
      'Previous section on Home',
      'Navigation',
      const ['{'],
      (c) {
        final s = c.state;
        if (s.nav.area == NavArea.main &&
            navListId(s, NavArea.main) == KeyNav.homeList) {
          s.nav.homeSection(-1);
        }
      },
    ),
    key('nav.section-next', 'Next section on Home', 'Navigation', const ['}'], (
      c,
    ) {
      final s = c.state;
      if (s.nav.area == NavArea.main &&
          navListId(s, NavArea.main) == KeyNav.homeList) {
        s.nav.homeSection(1);
      }
    }),
    AppAction(
      id: 'focus.left',
      title: 'Focus the area on the left',
      group: 'Navigation',
      keywords: const ['move', 'pane', 'rail', 'panel'],
      shortcuts: const ['H'],
      enabled: yes,
      run: (c) => c.state.nav.moveArea(-1, (a) => navListId(c.state, a)),
    ),
    AppAction(
      id: 'focus.right',
      title: 'Focus the area on the right',
      group: 'Navigation',
      keywords: const ['move', 'pane', 'main', 'peek'],
      shortcuts: const ['L'],
      enabled: yes,
      run: (c) => c.state.nav.moveArea(1, (a) => navListId(c.state, a)),
    ),
    AppAction(
      id: 'edit.leave',
      title: 'Leave edit mode without saving',
      group: 'Edit',
      keywords: const ['cancel', 'discard', 'close', 'escape'],
      enabled: (s) => editingUid(s) != null,
      run: (c) {
        final u = editingUid(c.state);
        if (u != null) c.state.leaveEdit(u);
      },
    ),
    key(
      'nav.escape',
      'Hide the cursor and rings; leave edit mode; close the peek; else move focus up one area',
      'Navigation',
      const ['Esc'],
      (c) {
        final s = c.state;
        if (s.selecting) {
          s.clearSelection();
          return;
        }
        // Nothing shows and the focus is on the key catcher: Esc leaves an
        // open edit before it moves the area focus.
        final u = editingUid(s);
        if (u != null) {
          s.nav.hide();
          s.leaveEdit(u);
          return;
        }
        // In the peek (no text input focused, nothing else active), Esc dismisses the peek itself;
        // from there the area falls back to the main one.
        final focus = FocusManager.instance.primaryFocus?.context;
        final typing =
            focus != null &&
            (focus.widget is EditableText ||
                focus.findAncestorWidgetOfExactType<EditableText>() != null);
        if (!typing && s.nav.area == NavArea.peek && s.hasPeek) {
          s.nav.hide();
          unawaited(
            s.guarded(() {
              s.select(null);
              s.nav.focusArea(NavArea.main, list: navListId(s, NavArea.main));
            }),
          );
          return;
        }
        s.nav.up((a) => navListId(s, a));
      },
    ),
    AppAction(
      id: 'edit.save-exit',
      title: 'Save and leave edit mode',
      group: 'Edit',
      keywords: const ['done', 'finish', 'close'],
      shortcuts: const ['Ctrl+Enter', 'Cmd+Enter'],
      enabled: (s) => editingUid(s) != null,
      run: (c) {
        final u = editingUid(c.state);
        if (u != null) c.state.saveAndLeave(u);
      },
    ),
    key('nav.open', 'Open the item under the cursor', 'Open', const [
      'Enter',
    ], (c) => _openCursor(c, null)),
    key('nav.open-peek', 'Open in peek', 'Open', const [
      'o',
    ], (c) => _openCursor(c, OpenMode.peek)),
    key('nav.open-main', 'Open in main', 'Open', const [
      'O',
    ], (c) => _openCursor(c, OpenMode.main)),
  ];
  final km = state.chords;
  final cmd = km.isMac ? 'Cmd' : 'Ctrl';
  return [
    for (final a in actions)
      switch (a.id) {
        'palette.open' => a.withChords(['$cmd+K', ?km.labelFor(a.id)]),
        'edit.save-exit' => a.withChords(['$cmd+Enter']),
        _ => km.labelFor(a.id) == null ? a : a.withChords([km.labelFor(a.id)!]),
      },
  ];
}

bool _canToggleTask(AppState s) {
  final t = targetItem(s);
  return t is Task &&
      s.tasksEditable &&
      (t.isClosed || s.taskCompletionBlockerFor(t.uid) == null);
}

void _pickCursor(AppState s) {
  final u = actionTargetUid(s);
  if (u != null) s.toggleSelected(u);
}

Future<void> _toggleTask(AppState s) async {
  final u = actionTargetUid(s);
  if (u != null) await s.toggleTask(u);
}

/// Home, then the document tabs in order, as one ring: focuses the one
/// [by] places after the current one.
Future<void> _stepTab(AppState s, int by) {
  final ring = <DocTab?>[null, ...s.tabs];
  final i = ring.indexOf(s.activeTab);
  final next = ring[((i < 0 ? 0 : i) + by) % ring.length];
  return s.activateTab(next);
}

/// The keyboard help: every binding in the registry, by group, in columns
/// (one on a phone) of key chips and descriptions.
Future<void> showKeyboardHelp(BuildContext context, AppState state) {
  final t = tokensOf(context);
  final actions = buildActions(state);
  final rows = helpRows(actions);
  // The modifier prefix of the shortcuts that also work while typing on this
  // platform: `Alt+`, `Ctrl+Shift+`, `Cmd+Shift+`.
  final label = actions
      .expand((a) => a.chords)
      .where((c) => c.contains('Shift+') || c.contains('Alt+'))
      .firstOrNull;
  final chordHint = label?.replaceFirst(RegExp(r'[^+]+$'), '');
  return showAppDialog(
    context,
    title: 'Keyboard shortcuts',
    width: t.sizes.dialogHelp,
    // The overlay scrolls inside a viewport-capped height, so the last row is
    // always reachable whatever the window.
    content: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight:
            MediaQuery.sizeOf(context).height *
            t.sizes.dialogHelpMaxHeightShare,
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.only(bottom: t.space.itemPaddingBottom),
        child: Column(
          key: const Key('keyboard-help'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (chordHint != null)
              Padding(
                padding: EdgeInsets.only(bottom: t.space.md),
                child: Text(
                  '$chordHint shortcuts also work while typing.',
                  key: const Key('help-typing-note'),
                  style: t.type.captionStyle.copyWith(color: t.muted),
                ),
              ),
            if (!state.vimKeys)
              Padding(
                padding: EdgeInsets.only(bottom: t.space.md),
                child: Text(
                  'Vim keys are off: only the arrow keys, Enter, Esc and the '
                  'Ctrl/Cmd and Alt shortcuts work.',
                  style: t.type.captionStyle.copyWith(color: t.muted),
                ),
              ),
            if (!state.vimEditor)
              Padding(
                padding: EdgeInsets.only(bottom: t.space.md),
                child: Text(
                  'Vim editing is off (Settings, Keyboard): the editors use plain '
                  'text fields.',
                  style: t.type.captionStyle.copyWith(color: t.muted),
                ),
              ),
            HelpColumns(groups: rows),
          ],
        ),
      ),
    ),
    actions: const [],
  );
}

/// Help groups laid out masonry-style in as many columns as fit at least
/// [Sizes.helpColumn] each (one under two of them, three from about 1010px).
/// With three columns the groups sit in fixed columns ([helpColumnOf]);
/// with fewer each goes to the shortest column.
class HelpColumns extends StatelessWidget {
  const HelpColumns({super.key, required this.groups});
  final List<(String, List<(String, String)>)> groups;

  /// Columns that fit [width], each at least [min] wide with [gap] between.
  static int columnsFor(double width, {double min = 320, double gap = 24}) =>
      ((width + gap) / (min + gap)).floor().clamp(1, 3);

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        final n = columnsFor(
          box.maxWidth,
          min: t.sizes.helpColumn,
          gap: t.space.xxxl,
        );
        final cols = [for (var i = 0; i < n; i++) <int>[]];
        final heights = List<int>.filled(n, 0);
        for (var i = 0; i < groups.length; i++) {
          var at = 0;
          if (n == 3) {
            // Three columns: App, Navigation, Panes | Open, Go to, Edit | Vim.
            at = helpColumnOf(groups[i].$1);
          } else {
            for (var c = 1; c < n; c++) {
              if (heights[c] < heights[at]) at = c;
            }
          }
          cols[at].add(i);
          heights[at] += groups[i].$2.length + 2; // rows plus the heading
        }
        return Row(
          key: Key('help-columns-$n'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var c = 0; c < n; c++) ...[
              if (c > 0) SizedBox(width: t.space.xxxl),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final i in cols[c])
                      _HelpGroup(title: groups[i].$1, items: groups[i].$2),
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _HelpGroup extends StatelessWidget {
  const _HelpGroup({required this.title, required this.items});
  final String title;
  final List<(String, String)> items;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Padding(
      padding: EdgeInsets.only(bottom: t.space.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionLabel(title, rule: true),
          SizedBox(height: t.space.xs),
          for (final (keys, what) in items)
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: t.sizes.helpRow),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: t.sizes.helpKeys,
                    child: Wrap(
                      spacing: t.space.xs,
                      runSpacing: t.space.xs,
                      children: [for (final k in keys.split(' / ')) _KeyCap(k)],
                    ),
                  ),
                  SizedBox(width: t.space.md),
                  Expanded(child: Text(what, style: t.type.captionStyle)),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _KeyCap extends StatelessWidget {
  const _KeyCap(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: t.cardSurface.fill,
        border: Border.all(
          color: t.cardSurface.border,
          width: t.borders.hairline,
        ),
        borderRadius: BorderRadius.circular(t.radii.small),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: t.space.sm,
          vertical: t.space.xxs,
        ),
        child: Text(
          label,
          softWrap: false,
          style: t.type.monoStyle.copyWith(color: t.fg),
        ),
      ),
    );
  }
}
