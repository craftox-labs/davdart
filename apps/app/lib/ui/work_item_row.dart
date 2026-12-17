import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/entity_look.dart';
import '../state/task_list_rules.dart';
import 'chips.dart' show StatusWordPill, priorityColorOf, statusToneOf;
import 'home_board.dart' show kindIcon;
import 'identity.dart' show IdentityMark;
import 'empty_cell.dart';
import 'key_nav_ui.dart';
import 'list_page_parts.dart' show ListLead;
import 'note_menu.dart';
import 'overflow_tip.dart';
import 'option_keys.dart' show KeyPopoverMenu;
import 'parts.dart' show IconAction;
import 'property/property_defs.dart'
    show priorityBucket, priorityText, statusWordOf;
import 'app_row.dart';
import 'task_menu.dart';
import 'task_parts.dart' show TaskCheckbox, dueDayLabel;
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
    this.showAssignee = false,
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

  /// Whether the row has an Assignee column: false where every row is the
  /// viewer's own.
  final bool showAssignee;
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

    final title = OverflowTip(
      entry.title.isEmpty ? 'Untitled' : entry.title,
      textKey: Key('wt-title-$uid'),
      style: closed ? t.type.strikethrough.copyWith(color: t.muted) : null,
    );
    // Kind icon and checkbox in one fixed column, so the title column lines
    // up under the table header.
    final lead = ListLead(
      glyph: Icon(
        kindIcon(entry.isTask, card: entry.isCard),
        key: Key('wt-kind-$uid'),
        size: t.icons.lg,
        color: t.muted,
      ),
      slot: task == null
          ? null
          : TaskCheckbox(state: state, task: task, spaceId: entry.spaceId),
      // A note row here has no checkbox, but keeps its room so every title
      // in the list starts at one x.
      reserveCheck: true,
    );
    final cells = _Cells(
      state: state,
      entry: entry,
      now: now,
      project: project,
    );
    // A task of another Space (My work) opens in that Space and has no menu.
    final foreign = entry.spaceId;
    final more = SizedBox(
      width: listMoreWidth(context),
      child: foreign != null
          ? null
          : RowMoreMenu(state: state, uid: uid, isTask: entry.isTask),
    );

    final body = wide
        ? Row(
            spacing: t.sizes.tableColGap,
            children: [
              Expanded(
                child: Row(
                  children: [
                    lead,
                    Expanded(child: title),
                    ?cells.cardChip(context),
                  ],
                ),
              ),
              cells.statusCol(context),
              cells.priorityCol(context),
              cells.dueCol(context),
              if (showAssignee) cells.assigneeCol(context),
              if (showProject) cells.projectCol(context),
              more,
            ],
          )
        : StackedRowBody(
            lead: lead,
            title: title,
            more: more,
            meta: RowMetaLine(
              wrap: true,
              children: [
                cells.statusCol(context, fixed: false),
                ?cells.priorityChip(context),
                ?cells.dueChip(context),
                if (showAssignee) ?cells.assigneeChip(context),
                ?cells.cardChip(context),
                if (showProject) ?cells.projectChip(context, compact: true),
              ],
            ),
          );

    final row = ListRowShell(
      rowKey: Key('wt-row-$uid'),
      state: state,
      uid: uid,
      selected: selected,
      navList: navList,
      navKey: ValueKey('nav-wt-$uid'),
      navId: navIdOf(uid),
      onPress: foreign == null ? null : () => state.openItemIn(foreign, uid),
      child: body,
    );
    if (foreign != null) return row;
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

  Widget assigneeCol(BuildContext context) => _col(
    context,
    tokensOf(context).sizes.listColAssignee,
    assigneeChip(context) ?? const EmptyCell(),
  );

  /// The assignee as the identity mark and name, or null when unassigned.
  Widget? assigneeChip(BuildContext context) {
    final who = entry.assignee;
    if (who == null) return null;
    final t = tokensOf(context);
    return Row(
      key: Key('wt-assignee-${entry.uid}'),
      mainAxisSize: MainAxisSize.min,
      spacing: t.space.inlineGap,
      children: [
        IdentityMark(agent: state.agentNames.contains(who)),
        Flexible(
          child: Text(
            '@$who',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.type.captionStyle.copyWith(color: t.muted),
          ),
        ),
      ],
    );
  }

  Widget dueCol(BuildContext context) =>
      _col(context, tokensOf(context).sizes.listColDue, dueCell(context));

  Widget? dueChip(BuildContext context) {
    if (entry.due == null) return null;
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
            dueDayLabel(entry.due, now),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.type.captionStyle.copyWith(color: c),
          ),
        ),
      ],
    );
  }

  /// The card a task hangs under (its title), or null.
  Widget? cardChip(BuildContext context) {
    final title = entry.cardTitle;
    if (title == null) return null;
    final t = tokensOf(context);
    return Row(
      key: Key('wt-card-${entry.uid}'),
      mainAxisSize: MainAxisSize.min,
      spacing: t.space.inlineGap,
      children: [
        Icon(FLucideIcons.squareKanban, size: t.icons.sm, color: t.muted),
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.type.captionStyle.copyWith(color: t.muted),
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

  Widget? projectChip(BuildContext context, {bool compact = false}) {
    final p = project;
    if (p == null) return null;
    return KeyedSubtree(
      key: Key('wt-project-${entry.uid}'),
      child: AvatarTitle(p.name, look: p.look, text: p.name, compact: compact),
    );
  }
}

/// The narrow (phone) body every workspace list row shares: the first line is
/// [lead] (the kind icon, a checkbox), the [title] (ellipsised, takes the
/// width) and [more], all centred on one line, so the kind icon and the title
/// share a centre line whatever the ⋯ button's touch height. The [meta] line
/// sits under the title, indented by the lead's width.
class StackedRowBody extends StatelessWidget {
  const StackedRowBody({
    super.key,
    required this.lead,
    required this.title,
    required this.more,
    this.meta,
  });
  final ListLead lead;
  final Widget title, more;
  final Widget? meta;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          lead,
          Expanded(child: title),
          more,
        ],
      ),
      if (meta != null)
        Padding(
          padding: EdgeInsets.only(left: lead.widthIn(context)),
          child: meta,
        ),
    ],
  );
}

/// The meta line of a stacked row (project, time, status...): chips
/// [SpaceTokens.inlineGap] apart. One line ([wrap] false): a child wrapped in
/// [Flexible] (a [AvatarTitle] with `compact`) shrinks and ellipsises when the
/// line is full, so the rest stay beside it. [wrap] lets a line with many
/// chips (a task's status, priority, due and project) break into runs.
class RowMetaLine extends StatelessWidget {
  const RowMetaLine({super.key, required this.children, this.wrap = false});
  final List<Widget> children;
  final bool wrap;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    if (wrap) {
      return Wrap(
        spacing: t.space.inlineGap,
        runSpacing: t.space.rowGap,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [for (final c in children) c is Flexible ? c.child : c],
      );
    }
    return Row(spacing: t.space.inlineGap, children: children);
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
    final row = AppRow(
      tapKey: rowKey,
      selected: selected || state.isSelected(uid),
      onPress:
          onPress ??
          () {
            if (state.selectClick(uid)) return;
            state.clickNote(uid);
          },
      child: child,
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
