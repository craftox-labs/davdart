import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import '../state/note_list_rules.dart';
import 'empty_cell.dart';
import 'home_board.dart' show kindIcon;
import '../state/event_rules.dart' show relativeTime;
import 'list_page_parts.dart' show ListLead;
import 'note_menu.dart';
import 'overflow_tip.dart';
import 'theme.dart';
import 'time_stamp.dart';
import 'work_item_row.dart'
    show
        ListRowShell,
        RowMetaLine,
        RowMoreMenu,
        StackedRowBody,
        WorkItemProject;
import 'workspace_avatar.dart';

/// One note as a list row of the workspace Notes page, laid out like a
/// [WorkItemRow] (kind icon, title, project, updated, the ⋯ menu): the same
/// widths wide, stacked chips under the title when narrow. A click opens it
/// as the "open in" setting says; a right-click opens the note's menu.
class NoteListRow extends StatelessWidget {
  const NoteListRow({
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
  final NoteListEntry entry;
  final bool wide;
  final DateTime now;

  /// The project cell; none for a note in no project.
  final WorkItemProject? project;

  /// Whether the row has a Project column at all: false on a Space with no
  /// projects (the user's own), where it would be empty.
  final bool showProject;
  final String? navList;

  /// The keyboard row id of a note on a list.
  static String navIdOf(String uid) => 'note-$uid';

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final uid = entry.uid;
    final selected = state.peekUid == uid || state.mainNoteUid == uid;

    final title = OverflowTip(
      entry.title.isEmpty ? 'Untitled' : entry.title,
      textKey: Key('wn-title-$uid'),
    );
    final lead = ListLead(
      glyph: Icon(
        kindIcon(false),
        key: Key('wn-kind-$uid'),
        size: t.icons.lg,
        color: t.muted,
      ),
    );
    final p = showProject ? project : null;
    final projectChip = p == null
        ? null
        : KeyedSubtree(
            key: Key('wn-project-$uid'),
            child: AvatarTitle(
              p.name,
              look: p.look,
              text: p.name,
              compact: !wide,
            ),
          );
    final at = entry.updated;
    final updatedChip = at == null
        ? null
        : TimeStamp(
            relativeTime(at, now),
            dense: true,
            key: Key('wn-updated-$uid'),
          );
    Widget col(double width, Widget? child) => SizedBox(
      width: width,
      child: Align(
        alignment: Alignment.centerLeft,
        child: child ?? const EmptyCell(),
      ),
    );
    final more = SizedBox(
      width: listMoreWidth(context),
      child: RowMoreMenu(state: state, uid: uid, isTask: false),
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
                  ],
                ),
              ),
              if (showProject) col(t.sizes.listColProject, projectChip),
              col(t.sizes.listColDue, updatedChip),
              more,
            ],
          )
        : StackedRowBody(
            lead: lead,
            title: title,
            more: more,
            meta: projectChip == null && updatedChip == null
                ? null
                : RowMetaLine(
                    children: [
                      if (projectChip != null) Flexible(child: projectChip),
                      ?updatedChip,
                    ],
                  ),
          );

    final row = ListRowShell(
      rowKey: Key('wn-row-$uid'),
      state: state,
      uid: uid,
      selected: selected,
      navList: navList,
      navKey: ValueKey('nav-wn-$uid'),
      navId: navIdOf(uid),
      child: body,
    );
    return NoteContextMenu(state: state, uid: uid, child: row);
  }
}
