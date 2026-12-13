import 'dart:async' show unawaited;

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../data/space_catalog.dart' show SpaceInfo;
import '../state/app_state.dart';
import '../state/key_nav.dart';
import '../state/tab_state.dart';
import 'add_type_button.dart';
import 'event_menu.dart';
import 'comments_section.dart' show showCommentDialog;
import 'inbox_card.dart';
import 'key_nav_ui.dart';
import 'new_folder_dialog.dart';
import 'new_note_dialog.dart';
import 'note_menu.dart';
import 'menu_row.dart' show menuActionItem;
import 'parts.dart';
import 'shell_frame.dart';
import 'sidebar.dart';
import 'task_menu.dart';
import 'task_parts.dart' show dueOfDay;
import 'tab_strip.dart' show homeTabIconOf, tabStripIcon;
import 'app_row.dart';
import 'space_switcher.dart' show switcherSpaces;
import 'workspace_avatar.dart';
import 'count_badge.dart';
import 'page_layout.dart';
import 'theme.dart';
import '../theme/tokens.dart';

// The narrow (phone) layout's chrome, built only below Tokens.wideBreakpoint:
// the floating bottom bar, the + menu, the side menu page, the open-items
// grid and the Space chip. Everything reuses the panels and actions of the
// desktop layout.

/// One thing the + menu can add.
class AddEntry {
  const AddEntry(this.key, this.label, this.icon, this.run, this.section);
  final String key, label;
  final IconData icon;
  final Future<void> Function(BuildContext) run;
  final Section? section;
}

/// The item the phone's Comment entry targets: the note, task, event or
/// project page that is the current place, when it shows Comments (not a
/// folder, not an open edit draft) and the Space accepts comments.
({String uid, String title})? commentTarget(AppState state) {
  if (!state.spaceWritable(null)) return null;
  final note = state.mainNoteUid;
  final task = state.mainTaskUid;
  final event = state.mainEventUid;
  final project = state.mainProjectUid;
  if (note != null) {
    final n = state.tree.find(note)?.note;
    if (n == null || AppState.isFolder(n) || state.draftFor(note) != null) {
      return null;
    }
    return (uid: note, title: n.summary);
  }
  if (task != null) {
    final k = state.taskById(task);
    return k == null ? null : (uid: task, title: k.summary);
  }
  if (event != null) {
    final e = state.eventById(event);
    if (e == null || state.eventDraftFor(event) != null) return null;
    return (uid: event, title: e.summary);
  }
  if (project != null) {
    final p = state.tree.find(project)?.note;
    return p == null ? null : (uid: project, title: p.summary);
  }
  return null;
}

/// What + can add in [state]'s Space (a type the Space cannot hold, or a
/// read-only one, is left out), the type of the side menu's current filter
/// first.
List<AddEntry> addEntries(AppState state) {
  // On the Calendar page the picked day is the default date of what is added.
  final day = state.personalPageSection == Section.events
      ? state.homeDay
      : null;
  final all = [
    if (state.editable)
      AddEntry(
        'add-note',
        AddKind.note.label,
        AddKind.note.icon,
        (c) => showNewNoteDialog(c, state, personal: createsPersonal(state)),
        Section.notes,
      ),
    if (state.tasksEditable)
      AddEntry(
        'add-task',
        AddKind.task.label,
        AddKind.task.icon,
        (c) => showNewTaskDialog(
          c,
          state,
          personal: createsPersonal(state),
          due: day == null ? null : dueOfDay(day),
        ),
        Section.tasks,
      ),
    if (state.eventsEditable)
      AddEntry('add-event', AddKind.event.label, AddKind.event.icon, (c) async {
        final uid = await showNewEventDialog(
          c,
          state,
          day: day,
          personal: createsPersonal(state),
        );
        if (uid != null) await state.clickEvent(uid);
      }, Section.events),
    // Quick capture: a line into the Inbox.
    if (state.inboxEditable)
      AddEntry(
        'add-capture',
        AddKind.inbox.label,
        AddKind.inbox.icon,
        (c) => showCaptureDialog(c, state),
        Section.inbox,
      ),
  ];
  // The kind the current place is: the page showing in the main area, else
  // the panel's section. Its entry comes first.
  final first = state.personalPageSection ?? visibleSection(state);
  final target = commentTarget(state);
  return [
    // Comment on the page that is open: first, as it is the place's own kind.
    if (target != null)
      AddEntry(
        'add-comment',
        'Comment',
        FLucideIcons.messageSquare,
        (c) => showCommentDialog(c, state, target.uid, target.title),
        null,
      ),
    ...all.where((e) => e.section == first),
    ...all.where((e) => e.section != first),
  ];
}

/// What the floating + does where the user is: [direct] runs at once (Tasks,
/// Calendar, Inbox, or a project's Board/Calendar view); otherwise [sheet]
/// lists the rows (the two notes rows on Notes, else every [addEntries] one).
class AddPlan {
  const AddPlan.direct(AddEntry this.direct) : sheet = const [];
  const AddPlan.sheet(this.sheet) : direct = null;
  final AddEntry? direct;
  final List<AddEntry> sheet;
}

/// The FAB's plan for [state]'s place: the open project's view first, else
/// the personal page (Tasks, Calendar, Inbox, Notes), else the full sheet. A
/// kind the Space cannot add falls back to the full sheet.
AddPlan addPlan(AppState state) {
  final all = addEntries(state);
  final Section? kind;
  var notes = false;
  if (state.mainProjectUid != null) {
    switch (state.mainProjectTab) {
      case ProjectTab.board:
        kind = Section.tasks;
      case ProjectTab.calendar:
        kind = Section.events;
      case ProjectTab.notes:
        kind = null;
        notes = true;
      case _:
        kind = null;
    }
  } else {
    final page = state.personalPageSection;
    kind = page == Section.notes ? null : page;
    notes = page == Section.notes;
  }
  // The personal Calendar page lists both kinds (the event first, on the picked day).
  final both =
      kind == Section.events &&
      state.mainProjectUid == null &&
      state.tasksEditable;
  if (kind != null && !both) {
    for (final e in all) {
      if (e.section == kind) return AddPlan.direct(e);
    }
  }
  if (notes && state.editable) {
    final note = all.firstWhere((e) => e.key == 'add-note');
    return AddPlan.sheet([
      note,
      AddEntry(
        'add-folder',
        'New folder',
        FLucideIcons.folderPlus,
        (c) => showNewFolderDialog(c, state, personal: createsPersonal(state)),
        Section.notes,
      ),
    ]);
  }
  return AddPlan.sheet(all);
}

/// Shows the + menu (a sheet of [addEntries]); [before] runs first when a
/// row is picked, [prefix] namespaces the row keys. With [scoped] (the FAB)
/// the place decides ([addPlan]): a direct dialog or a shorter sheet.
void showAddMenu(
  BuildContext context,
  TickerProvider vsync,
  AppState state, {
  String prefix = '',
  VoidCallback? before,
  BuildContext? host,
  bool scoped = false,
}) {
  final plan = scoped ? addPlan(state) : null;
  final direct = plan?.direct;
  if (direct != null) {
    before?.call();
    direct.run(host ?? context);
    return;
  }
  final entries = plan?.sheet ?? addEntries(state);
  if (entries.isEmpty) return;
  final t = tokensOf(context);
  showMenuSheet(context, vsync, (ctx, c) {
    return [
      FItemGroup(
        children: [
          for (final e in entries)
            menuActionItem(t, c, e.label, e.icon, () {
              before?.call();
              // The caller may be gone by now (the grid closes): run in
              // a stable context when given.
              final run = host ?? context;
              if (run.mounted) e.run(run);
            }, key: Key('$prefix${e.key}')),
        ],
      ),
    ];
  });
}

/// The bottom bar: Menu, Back, Home, Search and the open-items counter, directly
/// under a hairline (no pill or card). New items come from [AddFab].
class MobileBar extends StatelessWidget {
  const MobileBar({
    super.key,
    required this.state,
    required this.canBack,
    required this.onBack,
    required this.onSearch,
    required this.onGrid,
    required this.onHome,
    required this.menuOpen,
    required this.onMenu,
  });
  final AppState state;
  final bool canBack, menuOpen;
  final VoidCallback onBack, onSearch, onGrid, onHome, onMenu;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final count = state.tabs.length;
    return DecoratedBox(
      key: const Key('mobile-bar'),
      decoration: BoxDecoration(
        // The rail's black.
        color: t.frame,
        border: Border(
          top: BorderSide(color: t.panelBorder, width: t.borders.hairline),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: t.space.lg,
          vertical: t.space.xs,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // Toggles the side menu; the icon says what a press does.
            IconAction(
              key: const Key('menu'),
              tooltip: menuOpen ? 'Close menu' : 'Menu',
              icon: menuOpen ? FLucideIcons.panelLeftClose : FLucideIcons.menu,
              onPress: onMenu,
            ),
            IconAction(
              key: const Key('bar-back'),
              tooltip: 'Back',
              icon: FLucideIcons.arrowLeft,
              onPress: canBack ? onBack : null,
            ),
            IconAction(
              key: const Key('bar-home'),
              tooltip: 'Home',
              icon: FLucideIcons.house,
              onPress: onHome,
            ),
            // Opens the command palette, which searches too (the phone has
            // no Ctrl+K).
            IconAction(
              key: const Key('bar-search'),
              tooltip: 'Search',
              icon: FLucideIcons.search,
              onPress: onSearch,
            ),
            FTappable(
              key: const Key('bar-count'),
              semanticsLabel: 'Open items: $count',
              behavior: HitTestBehavior.opaque,
              onPress: onGrid,
              child: SizedBox(
                width: t.sizes.touchTarget,
                height: t.sizes.touchTarget,
                // A quiet outlined box: the count reads as a bigger icon.
                child: Center(
                  child: CountBadge(
                    count,
                    key: const Key('bar-count-box'),
                    tone: BadgeTone.outline,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The floating accent + button above the bar's right end; opens the + menu.
class AddFab extends StatefulWidget {
  const AddFab({super.key, required this.state});
  final AppState state;

  @override
  State<AddFab> createState() => _AddFabState();
}

class _AddFabState extends State<AddFab> with TickerProviderStateMixin {
  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    if (addEntries(widget.state).isEmpty) return const SizedBox.shrink();
    final size = t.sizes.barButton;
    return FTappable(
      key: const Key('bar-add'),
      semanticsLabel: 'New',
      behavior: HitTestBehavior.opaque,
      onPress: () => showAddMenu(context, this, widget.state, scoped: true),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle),
        child: Icon(FLucideIcons.plus, size: t.icons.lg, color: t.onAccent),
      ),
    );
  }
}

/// The full-screen side menu: the desktop rail as a strip beside that
/// section's panel (with its toolbar and tags drawer), so switching section is
/// one tap beside the panel instead of a sheet. [onClose] closes it; picking an
/// item runs it too.
class SideMenuPage extends StatelessWidget {
  const SideMenuPage({super.key, required this.state, required this.onClose});
  final AppState state;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const Key('side-menu'),
      behavior: HitTestBehavior.translucent,
      // Swiping left closes it (rows swipe only to the right).
      onHorizontalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) < -400) onClose();
      },
      // A drawer over the page, not a page of its own: the current page stays
      // visible (dimmed) beside it and a tap there closes it.
      child: LayoutBuilder(
        builder: (context, box) {
          final t = tokensOf(context);
          final panel = phoneMenuHasPanel(state);
          final stripWidth = t.sizes.rail;
          // With a panel the menu fills the body (strip plus panel, no page
          // sliver, no scrim); the strip alone is a narrow drawer over a scrim.
          final width = panel ? box.maxWidth : stripWidth;
          return Stack(
            children: [
              if (!panel)
                Positioned.fill(
                  child: FTappable(
                    key: const Key('side-menu-scrim'),
                    semanticsLabel: 'Close menu',
                    behavior: HitTestBehavior.opaque,
                    onPress: onClose,
                    child: ColoredBox(color: t.barrier),
                  ),
                ),
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: width,
                child: FScaffold(
                  childPad: false,
                  // Inside the shell's scaffold, which already makes room for
                  // the keyboard: resizing again would squeeze the panel.
                  resizeToAvoidBottomInset: false,
                  child: Row(
                    children: [
                      // The desktop rail, without its logo: Spaces, the
                      // sections and Settings, one tap each.
                      IconRail(state: state, strip: true, onPage: onClose),
                      if (panel)
                        Expanded(
                          child: AreaMark(
                            nav: state.nav,
                            area: NavArea.panel,
                            child: sectionBody(
                              state,
                              visibleSection(state),
                              onClose,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The open items as two-column cards filling the shell body (the bars stay). A card opens its item,
/// its X closes it (the last one leaves for Home), + adds, Done goes back.
class OpenItemsGrid extends StatefulWidget {
  const OpenItemsGrid({
    super.key,
    required this.state,
    required this.onDone,
    required this.onOpen,
    required this.host,
  });
  final AppState state;
  final VoidCallback onDone;

  /// A context that outlives the grid (dialogs launched from it).
  final BuildContext host;

  /// Shows tab [t] (null: Home) and closes the grid.
  final void Function(DocTab? t) onOpen;

  @override
  State<OpenItemsGrid> createState() => _OpenItemsGridState();
}

class _OpenItemsGridState extends State<OpenItemsGrid>
    with TickerProviderStateMixin {
  @override
  void initState() {
    super.initState();
    // Titles of other Spaces' tabs come from their snapshots: read the ones
    // not loaded yet.
    final state = widget.state;
    final missing = {
      for (final sp in state.spaces)
        if (sp.id != state.currentSpaceId &&
            state.snapshotOf(sp.id) == null &&
            state.openTabsOf(sp.id).isNotEmpty)
          sp.id,
    };
    if (missing.isNotEmpty) {
      unawaited(state.refreshOtherSpaces(only: missing));
    }
  }

  Future<void> _close(String? space, DocTab tab) async {
    final state = widget.state;
    await state.closeTabIn(space, tab);
    // The last open item anywhere: nothing is left to look at but Home.
    if (state.tabs.isEmpty && _groups().every((g) => g.$2.isEmpty)) {
      widget.onOpen(null);
    }
  }

  /// The Spaces the grid lists, each with its open tabs: the user's own
  /// first, then the other visible Spaces, then any hidden one that still has
  /// tabs. A tab with no workspace (one fixed source) belongs to the open one.
  List<(SpaceInfo?, List<DocTab>)> _groups() {
    final state = widget.state;
    if (state.catalog == null) return [(null, state.tabs)];
    final spaces = [...switcherSpaces(state)];
    for (final sp in state.spaces) {
      if (!spaces.any((s) => s.id == sp.id) &&
          !(state.catalog?.gone.contains(sp.id) ?? false) &&
          state.openTabsOf(sp.id).isNotEmpty) {
        spaces.add(sp);
      }
    }
    return [for (final sp in spaces) (sp, state.openTabsOf(sp.id))];
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final state = widget.state;
    final groups = _groups();
    final total = groups.fold<int>(0, (n, g) => n + g.$2.length);
    return FScaffold(
      key: const Key('open-grid'),
      childPad: false,
      // Inside the shell's scaffold, which already makes room for the keyboard.
      resizeToAvoidBottomInset: false,
      child: Column(
        children: [
          Padding(
            key: const Key('grid-header'),
            padding: EdgeInsets.fromLTRB(
              t.space.pagePaddingH,
              t.space.sm,
              t.space.sm,
              t.space.xs,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text('Open items ($total)', style: t.type.labelStyle),
                ),
                IconAction(
                  key: const Key('grid-add'),
                  tooltip: 'New',
                  icon: FLucideIcons.plus,
                  onPress: addEntries(state).isEmpty
                      ? null
                      : () => showAddMenu(
                          context,
                          this,
                          state,
                          prefix: 'grid-',
                          before: widget.onDone,
                          host: widget.host,
                        ),
                ),
                touchBox(
                  context,
                  FButton(
                    key: const Key('grid-done'),
                    variant: FButtonVariant.outline,
                    size: FButtonSizeVariant.xs,
                    mainAxisSize: MainAxisSize.min,
                    onPress: widget.onDone,
                    child: const Text('Done'),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: pagePadding(context),
              children: [
                for (final (sp, group) in groups) ...[
                  _spaceRow(t, sp, group.length),
                  for (final tab in group) _tabRow(t, sp?.id, tab),
                  SizedBox(height: t.space.cardGap),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// A Space's row: its avatar and name (Home for the user's own), the number
  /// of its open tabs. A tap opens that Space's Home; it cannot be closed.
  Widget _spaceRow(Tokens t, SpaceInfo? sp, int count) {
    final state = widget.state;
    final isUser = sp == null || sp.id == state.catalog?.userSpaceId;
    final here = sp == null || sp.id == state.currentSpaceId;
    final name = sp == null ? state.homeTitle : (isUser ? 'Home' : sp.name);
    return AppRow(
      tapKey: Key(isUser ? 'grid-card-home' : 'grid-card-ws-${sp.id}'),
      selected: here && state.activeTab == null,
      onPress: () {
        if (sp == null || (isUser && here)) {
          widget.onOpen(null);
        } else {
          widget.onDone();
          unawaited(state.openSpaceHome(sp.id));
        }
      },
      child: Row(
        children: [
          Expanded(
            child: sp == null
                ? Row(
                    children: [
                      // The avatar's width, so Home's name starts where the
                      // Space names do.
                      SizedBox(
                        width: t.icons.avatar,
                        child: Icon(
                          homeTabIconOf(state),
                          size: t.icons.md,
                          color: t.muted,
                        ),
                      ),
                      SizedBox(width: t.space.avatarGap),
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.type.labelStyle,
                        ),
                      ),
                    ],
                  )
                : AvatarTitle(
                    sp.name,
                    look: state.workspaceLook(sp.id),
                    text: name,
                    style: t.type.labelStyle,
                  ),
          ),
          // Centred in a touch-target column, so the count sits over the
          // tab rows' close buttons.
          if (count > 0)
            SizedBox(
              width: t.sizes.touchTarget,
              child: Center(child: CountBadge(count)),
            ),
        ],
      ),
    );
  }

  /// One open tab: a single compact row, indented under its Space, with its
  /// own close button.
  Widget _tabRow(Tokens t, String? space, DocTab tab) {
    final state = widget.state;
    final title = space == null
        ? state.tabTitle(tab)
        : state.tabTitleIn(space, tab);
    return AppRow(
      tapKey: Key('grid-card-${tab.code}'),
      selected: state.activeTab == tab,
      horizontal: t.space.inlineGapTight,
      onPress: () => widget.onOpen(tab),
      child: Row(
        children: [
          SizedBox(width: t.sizes.listIndent),
          Icon(tabStripIcon(state, tab), size: t.icons.md, color: t.muted),
          SizedBox(width: t.space.inlineGap),
          Expanded(
            child: Text(
              title.isEmpty ? 'Untitled' : title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.type.bodyStyle,
            ),
          ),
          SizedBox(
            width: t.sizes.touchTarget,
            height: t.sizes.touchTarget,
            child: FTappable(
              key: Key('grid-close-${tab.code}'),
              semanticsLabel: 'Close $title',
              behavior: HitTestBehavior.opaque,
              onPress: () => _close(space, tab),
              child: Center(child: Icon(FLucideIcons.x, size: t.icons.md)),
            ),
          ),
        ],
      ),
    );
  }
}
