import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import '../state/note_list_rules.dart';
import 'empty_cell.dart';
import 'home_board.dart' show kindIcon;
import 'inbox_card.dart' show relativeAgo;
import 'list_page_parts.dart' show ListLead;
import 'note_menu.dart';
import 'overflow_tip.dart';
import 'theme.dart';
import 'work_item_row.dart' show ListRowShell, RowMoreMenu, WorkItemProject;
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

    final title = Expanded(
      child: OverflowTip(
        entry.title.isEmpty ? 'Untitled' : entry.title,
        textKey: Key('wn-title-$uid'),
      ),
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
            child: AvatarTitle(p.name, look: p.look, text: p.name),
          );
    final at = entry.updated;
    final updatedChip = at == null
        ? null
        : Text(
            relativeAgo(at, now),
            key: Key('wn-updated-$uid'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t.type.captionStyle.copyWith(color: t.muted),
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
              Expanded(child: Row(children: [lead, title])),
              if (showProject) col(t.sizes.listColProject, projectChip),
              col(t.sizes.listColDue, updatedChip),
              more,
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              lead,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: t.space.rowGap,
                  children: [
                    Row(children: [title, more]),
                    if (projectChip != null || updatedChip != null)
                      Wrap(
                        spacing: t.space.inlineGap,
                        runSpacing: t.space.rowGap,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [?projectChip, ?updatedChip],
                      ),
                  ],
                ),
              ),
            ],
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
