import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/entity_look.dart';
import '../state/task_list_rules.dart';
import 'chips.dart' show StatusWordPill, priorityColorOf, statusToneOf;
import 'home_board.dart' show kindIcon;
import 'empty_cell.dart';
import 'key_nav_ui.dart';
import 'list_page_parts.dart' show ListLead;
import 'note_menu.dart';
import 'overflow_tip.dart';
import 'option_keys.dart' show KeyPopoverMenu;
import 'parts.dart' show IconAction;
import 'property/property_defs.dart'
    show priorityBucket, priorityText, statusWordOf;
import 'surface.dart';
import 'task_menu.dart';
import 'task_parts.dart' show TaskCheckbox, dueLabel;
import 'theme.dart';
import 'workspace_avatar.dart';

/// Which project a row names: its [name] and avatar [look].
typedef WorkItemProject = ({String name, EntityLook look});

/// One board item (a task or a status note) as a list row: kind icon, a
/// checkbox for a task, the title, status pill, priority, due and project,
/// and the item's ⋯ menu. A click opens it as the "open in" setting says; a
/// right-click opens the item's menu. Wide (a list of at least
/// [Tokens.tableBreakpoint]) the cells are columns; narrower the row stacks
/// its cells under the title. The row is a keyboard row of [navList] when
/// [navList] is set.
class WorkItemRow extends StatelessWidget {
  const WorkItemRow({
    super.key,
    required this.state,
    required this.entry,
    required this.wide,
    required this.now,
    this.project,
    this.showProject = true,
    this.navList,
  });
  final AppState state;
  final TaskListEntry entry;
  final bool wide;
  final DateTime now;

  /// The project cell; none for an item in no project.
  final WorkItemProject? project;

  /// Whether the row has a Project column at all: false on a page over a
  /// Space with no projects (the user's own), where the column is empty.
  final bool showProject;
  final String? navList;

  /// The keyboard row id of [entry] on a list.
  static String navIdOf(String uid) => 'item-$uid';

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final uid = entry.uid;
    final task = entry.task;
    final closed = entry.status == 'done' || (task?.isClosed ?? false);
    final selected = state.peekUid == uid || state.mainTaskUid == uid;

    final title = Expanded(
      child: OverflowTip(
        entry.title.isEmpty ? 'Untitled' : entry.title,
        textKey: Key('wt-title-$uid'),
        style: closed ? t.type.strikethrough.copyWith(color: t.muted) : null,
      ),
    );
    // Kind icon and checkbox in one fixed column, so the title column lines
    // up under the table header.
    final lead = [
      ListLead(
        glyph: Icon(
          kindIcon(entry.isTask),
          key: Key('wt-kind-$uid'),
          size: t.icons.lg,
          color: t.muted,
        ),
        slot: task == null ? null : TaskCheckbox(state: state, task: task),
        // A note row here has no checkbox, but keeps its room so every title
        // in the list starts at one x.
        reserveCheck: true,
      ),
    ];
    final cells = _Cells(
      state: state,
      entry: entry,
      now: now,
      project: project,
    );
    final more = SizedBox(
      width: listMoreWidth(context),
      child: RowMoreMenu(state: state, uid: uid, isTask: entry.isTask),
    );

    final body = wide
        ? Row(
            spacing: t.sizes.tableColGap,
            children: [
              Expanded(child: Row(children: [...lead, title])),
              cells.statusCol(context),
              cells.priorityCol(context),
              cells.dueCol(context),
              if (showProject) cells.projectCol(context),
              more,
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ...lead,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: t.space.rowGap,
                  children: [
                    Row(children: [title, more]),
                    Wrap(
                      spacing: t.space.inlineGap,
                      runSpacing: t.space.rowGap,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        cells.statusCol(context, fixed: false),
                        ?cells.priorityChip(context),
                        ?cells.dueChip(context),
                        if (showProject) ?cells.projectChip(context),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );

    final row = ListRowShell(
      rowKey: Key('wt-row-$uid'),
      state: state,
      uid: uid,
      selected: selected,
      navList: navList,
      navKey: ValueKey('nav-wt-$uid'),
      navId: navIdOf(uid),
      child: body,
    );
    return task != null
        ? TaskContextMenu(state: state, uid: uid, child: row)
        : NoteContextMenu(state: state, uid: uid, child: row);
  }
}

/// The cells of a [WorkItemRow]: each as a fixed-width column, and as a chip
/// (null when empty) for the stacked row. One lookup per cell, so a column
/// (an assignee, say) is one more method here.
class _Cells {
  const _Cells({
    required this.state,
    required this.entry,
    required this.now,
    required this.project,
  });
  final AppState state;
  final TaskListEntry entry;
  final DateTime now;
  final WorkItemProject? project;

  Widget _col(BuildContext context, double width, Widget? child) => SizedBox(
    width: width,
    child: child == null
        ? null
        : Align(alignment: Alignment.centerLeft, child: child),
  );

  Widget statusCol(BuildContext context, {bool fixed = true}) => fixed
      ? _col(
          context,
          tokensOf(context).sizes.tableColStatus,
          _statusPill(context),
        )
      : _statusPill(context);

  Widget _statusPill(BuildContext context) => StatusWordPill(
    statusWordOf(entry.status),
    statusToneOf(tokensOf(context), entry.status),
    key: Key('wt-status-${entry.uid}'),
  );

  Widget priorityCol(BuildContext context) => _col(
    context,
    tokensOf(context).sizes.listColPriority,
    priorityCell(context),
  );

  Widget priorityCell(BuildContext context) =>
      priorityChip(context) ?? const EmptyCell();

  Widget dueCell(BuildContext context) => dueChip(context) ?? const EmptyCell();

  Widget projectCell(BuildContext context) =>
      projectChip(context) ?? const EmptyCell();

  Widget? priorityChip(BuildContext context) {
    final bucket = priorityBucket(entry.priority);
    if (bucket == 'none') return null;
    final t = tokensOf(context);
    final c = priorityColorOf(t, bucket);
    return Row(
      key: Key('wt-priority-${entry.uid}'),
      mainAxisSize: MainAxisSize.min,
      spacing: t.space.inlineGap,
      children: [
        Icon(FLucideIcons.flag, size: t.icons.sm, color: c),
        Text(
          priorityText(bucket),
          style: t.type.captionStyle.copyWith(color: c),
        ),
      ],
    );
  }

  Widget dueCol(BuildContext context) =>
      _col(context, tokensOf(context).sizes.listColDue, dueCell(context));

  Widget? dueChip(BuildContext context) {
    final task = entry.task;
    if (task == null || entry.due == null) return null;
    final t = tokensOf(context);
    final c = entry.overdue ? t.dangerTone : t.muted;
    return Row(
      key: Key('wt-due-${entry.uid}'),
      mainAxisSize: MainAxisSize.min,
      spacing: t.space.inlineGap,
      children: [
        Icon(FLucideIcons.calendar, size: t.icons.sm, color: c),
        Flexible(
          child: Text(
            dueLabel(task, now),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.type.captionStyle.copyWith(color: c),
          ),
        ),
      ],
    );
  }

  Widget projectCol(BuildContext context) => _col(
    context,
    tokensOf(context).sizes.listColProject,
    projectCell(context),
  );

  Widget? projectChip(BuildContext context) {
    final p = project;
    if (p == null) return null;
    return KeyedSubtree(
      key: Key('wt-project-${entry.uid}'),
      child: AvatarTitle(p.name, look: p.look, text: p.name),
    );
  }
}

/// The shell every workspace list row shares: the tappable, selectable
/// surface at the list's row height and padding, a click that selects or
/// opens [uid], and the keyboard row of [navList] (none when null).
class ListRowShell extends StatelessWidget {
  const ListRowShell({
    super.key,
    required this.rowKey,
    required this.state,
    required this.uid,
    required this.selected,
    required this.child,
    this.navList,
    this.navKey,
    this.navId,
    this.onPress,
  });
  final Key rowKey;
  final AppState state;
  final String uid;
  final bool selected;
  final Widget child;
  final String? navList, navId;
  final Key? navKey;

  /// Runs on a click instead of the default (select, then
  /// [AppState.clickNote]): a row whose item is not in the tree (an inbox
  /// item) opens its own way.
  final VoidCallback? onPress;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final row = FTappable(
      key: rowKey,
      onPress:
          onPress ??
          () {
            if (state.selectClick(uid)) return;
            state.clickNote(uid);
          },
      child: Surface(
        selected: selected || state.isSelected(uid),
        square: true,
        constraints: BoxConstraints(
          minHeight: narrowLayout(context)
              ? t.sizes.touchTarget
              : t.sizes.listRow,
        ),
        padding: EdgeInsets.symmetric(
          horizontal: t.space.inlineGapTight,
          vertical: t.space.rowGap,
        ),
        child: Align(alignment: Alignment.centerLeft, child: child),
      ),
    );
    return navList == null
        ? row
        : NavRow(
            key: navKey,
            nav: state.nav,
            list: navList!,
            id: navId!,
            child: row,
          );
  }
}

/// The ⋯ button of a list row: the item's own menu (task or note).
class RowMoreMenu extends StatelessWidget {
  const RowMoreMenu({
    super.key,
    required this.state,
    required this.uid,
    this.isTask = false,
    this.menu,
  });
  final AppState state;
  final String uid;
  final bool isTask;

  /// Builds the menu of a row that is neither a task nor a note (an inbox
  /// item): [menuContext] themes the popup, the row's own context is captured
  /// by the caller for its dialogs.
  final List<FItemGroupMixin> Function(
    BuildContext menuContext,
    FPopoverController c,
  )?
  menu;

  @override
  Widget build(BuildContext context) {
    // The menu object only builds the rows; it is never placed.
    const none = SizedBox.shrink();
    final own = menu;
    return KeyPopoverMenu(
      menuAnchor: Alignment.topRight,
      childAnchor: Alignment.bottomRight,
      menuBuilder: (ctx, controller, _) => own != null
          ? own(ctx, controller)
          : isTask
          ? TaskContextMenu(
              state: state,
              uid: uid,
              child: none,
            ).pageGroups(context, ctx, controller)
          : NoteContextMenu(
              state: state,
              uid: uid,
              child: none,
            ).pageGroups(context, ctx, controller),
      builder: (ctx, controller, _) => IconAction(
        key: Key('wt-more-$uid'),
        compact: true,
        tooltip: 'More',
        icon: FLucideIcons.ellipsis,
        onPress: controller.toggle,
      ),
    );
  }
}
