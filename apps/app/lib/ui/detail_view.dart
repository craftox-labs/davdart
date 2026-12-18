import 'dart:async';

import 'package:davdart/davdart.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart' show stampLabel, wallNow;
import '../state/key_nav.dart';
import 'edit_note_dialog.dart' show confirmDeleteNote;
import 'markdown_lite.dart';
import 'parts.dart';
import 'card_box.dart';
import 'item_page.dart';
import 'item_sections.dart' show ItemSection;
import 'property/assignee_property_picker.dart' show assigneeRow;
import 'property/date_property_picker.dart' show dateRow;
import 'property/inline_text.dart';
import 'property/option_picker.dart';
import 'property/parent_property_picker.dart';
import 'property/property_defs.dart';
import 'property/property_picker.dart';
import 'property/property_row.dart';
import 'property_value.dart';
import 'property/tag_property_picker.dart';
import 'section_label.dart';
import 'chips.dart' show StatusWordPill, statusToneOf;
import 'task_parts.dart' show DueDayChip, dueDayLabel;
import 'theme.dart';
import 'move_space_dialog.dart';
import 'mobile_item.dart';
import 'note_editor.dart';
import 'note_menu.dart';
import 'event_detail.dart';
import 'task_detail.dart';

class DetailView extends StatelessWidget {
  const DetailView({
    super.key,
    required this.state,
    required this.uid,
    required this.onClose,
    this.full = false,
    this.inHeader = false,
    this.area = NavArea.main,
  });
  final AppState state;

  /// The note shown (the peek note, or the main tab's note).
  final String uid;
  final VoidCallback onClose;

  /// This is the main area's full page (no Back or breadcrumb), not the peek
  /// pane.
  final bool full;

  /// The shell's header row carries this pane's tab with its controls, so the
  /// pane leaves Back out.
  final bool inHeader;

  /// The pane showing this page: its keyboard scrolling goes to it.
  final NavArea area;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final note = state.tree.find(uid)?.note;
    if (note == null) {
      if (state.eventById(uid) != null) {
        return EventDetail(
          state: state,
          uid: uid,
          onClose: onClose,
          full: full,
          inHeader: inHeader,
          area: area,
        );
      }
      if (state.taskById(uid) == null) return const SizedBox.shrink();
      return TaskDetail(
        state: state,
        uid: uid,
        onClose: onClose,
        full: full,
        inHeader: inHeader,
        area: area,
      );
    }
    final p = PlanItem.fromNote(note);
    final draft = state.draftFor(uid);
    final edit = state.editable;
    final folder = AppState.isFolder(note);
    // Narrow: edit/preview toggle and ⋯ in the header; edits autosave.
    final mobile = narrowLayout(context);
    final status = boardOrder.contains(p.status) ? p.status : null;
    final priority = p.priorityWord;
    final tags = state.noteTagsOf(note);
    final tagSuggestions = ({
      for (final n in state.notes)
        for (final g in state.noteTagsOf(n))
          if (g.isNotEmpty) g,
    }.toList()..sort());

    final statusValue = status == null
        ? null
        : PropertyValue(
            statusWordOf(status),
            textKey: const Key('note-status-text'),
            status: status,
          );

    /// The properties, flat rows like a task's: a pick saves at once (with
    /// Undo) through the same writes the board and the menus use. A read-only
    /// Space reads them as plain text.
    Widget statusRow([Widget? anchor]) => edit
        ? PropertyPicker<String>(
            anchor: anchor,
            id: Props.status.id,
            uid: uid,
            state: state,
            icon: Props.status.icon,
            label: Props.status.label,
            value: statusValue,
            picker: (context, control, apply) => OptionPicker<String>(
              id: Props.status.id,
              value: status,
              clearable: !isCard(note),
              clearLabel: 'none',
              onPick: (v) {
                control.hide();
                apply(v);
              },
              options: noteStatusOptions(),
            ),
            onPick: (v) async {
              await state.setStatus(uid, v);
              return state.error == null;
            },
          )
        : anchor ??
              PropertyRow(
                key: const Key('property-status'),
                icon: Props.status.icon,
                label: Props.status.label,
                value: statusValue,
                readOnly: true,
              );

    Widget dueRow([Widget? anchor]) => dateRow(
      state,
      uid,
      def: Props.due,
      day: p.due,
      value: p.due == null
          ? null
          : PropertyValue(dueDayLabel(p.due, DateTime.now())),
      edit: edit,
      anchor: anchor,
      pick: (d) async {
        await state.setNoteDue(uid, d);
        return state.error == null;
      },
    );

    final rows = <Widget>[
      if (!folder && !mobile) statusRow(),
      if (!folder)
        if (edit)
          PropertyPicker<String>(
            id: Props.priority.id,
            uid: uid,
            state: state,
            icon: Props.priority.icon,
            label: Props.priority.label,
            text: priority,
            picker: (context, control, apply) => OptionPicker<String>(
              id: Props.priority.id,
              value: priority,
              clearable: true,
              clearLabel: Props.noPriority,
              onPick: (v) {
                control.hide();
                apply(v);
              },
              options: priorityOptions<String>((b) => b),
            ),
            onPick: (v) async {
              await state.setNotePriority(uid, v);
              return state.error == null;
            },
          )
        else
          PropertyRow(
            key: const Key('property-priority'),
            icon: Props.priority.icon,
            label: Props.priority.label,
            text: priority,
            readOnly: true,
          ),
      if (!folder && !mobile) dueRow(),
      assigneeRow(state, uid, edit: edit),
      if (edit)
        PropertyPicker<List<String>>(
          id: Props.labels.id,
          uid: uid,
          state: state,
          icon: Props.labels.icon,
          label: Props.labels.label,
          text: tags.isEmpty ? null : tags.join(', '),
          picker: (context, control, apply) => TagPropertyPicker(
            id: Props.labels.id,
            value: tags,
            suggestions: tagSuggestions,
            onPick: (next) => apply(next),
          ),
          onPick: (v) => state.updateNoteTags(uid, v ?? const []),
        )
      else
        PropertyRow(
          key: const Key('property-tags'),
          icon: Props.labels.icon,
          label: Props.labels.label,
          text: tags.isEmpty ? null : tags.join(', '),
          readOnly: true,
        ),
      if (edit && state.projectsByRecent.isNotEmpty)
        PropertyPicker<String>(
          id: Props.parent.id,
          uid: uid,
          state: state,
          icon: Props.parent.icon,
          label: Props.parent.label,
          text: state.belongsToOf(uid),
          picker: (context, control, apply) => ParentPropertyPicker(
            id: Props.parent.id,
            state: state,
            uid: uid,
            onPick: (v) {
              control.hide();
              return apply(v);
            },
          ),
          onPick: (v) => state.setNoteParent(uid, v),
        )
      else
        PropertyRow(
          key: const Key('property-parent'),
          icon: Props.parent.icon,
          label: Props.parent.label,
          text: state.belongsToOf(uid),
          readOnly: true,
        ),
    ];

    // The rest of the header (item_id, owner, decided_by, ...) has no picker
    // of its own: it reads as plain text, in the "More fields" group. A
    // non-folder shows status and priority in the rows above.
    final extraRows = <Widget>[
      for (final e in p.fields.entries)
        if (folder || (e.key != 'status' && e.key != 'priority'))
          PropertyRow(
            key: Key('property-field-${e.key}'),
            icon: FLucideIcons.alignLeft,
            label: e.key,
            text: e.value,
            readOnly: true,
          ),
    ];

    Widget page = ItemPageBody(
      state: state,
      uid: uid,
      area: area,
      full: full,
      selectable: draft == null,
      discussion: draft == null && !folder,
      chips: [
        // Unset: the prompt stays, so a phone can still set it.
        if (status != null || (edit && !folder))
          statusRow(
            status == null
                ? UnsetChip(
                    Props.status.emptyLabel,
                    key: const Key('chip-status'),
                  )
                : ItemChip(
                    child: StatusWordPill(
                      statusWordOf(status),
                      statusToneOf(t, status),
                      key: const Key('chip-status'),
                    ),
                  ),
          ),
        if (!folder && (p.due != null || edit))
          dueRow(
            p.due == null
                ? UnsetChip(Props.due.emptyLabel, key: const Key('chip-due'))
                : ItemChip(
                    child: DueDayChip(
                      p.due,
                      key: const Key('chip-due'),
                      now: DateTime.now(),
                    ),
                  ),
          ),
      ],
      crumb: parentCrumb(state, uid),
      header: (column) => ItemHeader(
        title: note.summary,
        column: column,
        full: full,
        inHeader: inHeader,
        onClose: onClose,
        onTitleTap: edit && draft == null
            ? () => state.startEdit(uid, true)
            : null,
        editor: draft == null
            ? null
            : InlineText(
                key: const Key('edit-title'),
                controller: draft.titleController,
                focusNode: draft.titleFocus,
                commitSignal: draft.commitSignal,
                style: itemTitleStyle(context),
                autoBegin: state.noteTextTargets(uid),
                onBegan: state.clearNoteTextIntent,
                onCommit: (_) => state.commitNoteText(uid),
                preview: (text) =>
                    PaneTitle(text, textKey: const Key('pane-title')),
              ),
        actions: [
          if (mobile)
            MobileItemActions(
              state: state,
              uid: uid,
              editing: draft != null,
              canEdit: state.editable,
              onEdit: () => state.startEdit(uid),
              draft: draft,
              groups: NoteContextMenu(
                state: state,
                uid: uid,
                child: const SizedBox.shrink(),
              ).pageGroups,
            )
          else ...[
            if (draft != null) ...editIcons(state, uid),
            if (state.editable) ...[
              if (state.spaces.length > 1)
                IconAction(
                  key: const Key('move-note'),
                  tooltip: 'Move to Workspace…',
                  icon: FLucideIcons.folderInput,
                  onPress: () => showMoveSpaceDialog(context, state, note),
                ),
              if (draft == null)
                EditAction(
                  key: const Key('edit-note'),
                  onPress: () => state.startEdit(uid),
                ),
              IconAction(
                key: const Key('delete-note'),
                tooltip: 'Delete',
                icon: FLucideIcons.trash2,
                onPress: () => confirmDeleteNote(context, state, note),
              ),
            ],
          ],
        ],
      ),
      properties: (wide) => PropertiesSection(
        state: state,
        rows: rows,
        extraRows: extraRows,
        prefKey: wide
            ? 'davdart.item-properties-collapsed.wide.v1'
            : 'davdart.item-properties-collapsed.v1',
      ),
      body: [
        if (!folder && (draft != null || p.text.trim().isNotEmpty))
          Padding(
            padding: EdgeInsets.only(bottom: t.space.sectionHeadGap),
            child: SectionLabel(ItemSection.description),
          ),
        if (draft != null)
          NoteEditor(state: state, draft: draft, full: full)
        else
          MarkdownLite(p.text),
      ],
      bodyAfter: [
        if (draft == null &&
            (isCard(note) || state.tasksByParent(note.uid).isNotEmpty))
          ChildTasks(state: state, parentUid: note.uid),
      ],
      footer: [
        FutureBuilder<List<Revision>>(
          key: ValueKey('rev-${note.uid}-${note.lastModified}'),
          future: state.revisionsFor(note.uid),
          builder: (context, snap) {
            final revs = snap.data ?? const <Revision>[];
            if (revs.isEmpty) return const SizedBox.shrink();
            return FAccordion(
              key: const Key('revisions'),
              children: [
                FAccordionItem(
                  title: Text(
                    'Earlier versions (${revs.length})',
                    style: t.type.bodyStyle.copyWith(color: t.muted),
                  ),
                  child: Column(
                    children: [
                      for (final r in revs.reversed)
                        CardBox(
                          width: double.infinity,
                          margin: EdgeInsets.only(bottom: t.space.md),
                          padding: EdgeInsets.all(t.space.lg),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${stampLabel(wallNow(r.at))}  ·  ${r.reason}',
                                style: t.type.microStyle.copyWith(
                                  color: t.muted,
                                ),
                              ),
                              SizedBox(height: t.space.xs),
                              Text(r.summary, style: t.type.semiboldStyle),
                              SelectableBody(
                                child: Text(r.body, style: t.type.bodyStyle),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
    // Ctrl/Cmd+S saves an open edit: the title field writes what it shows and
    // the body's own field follows.
    void saveNow() {
      if (draft == null) return;
      draft.commitSignal.ping();
      unawaited(state.flushEdit(uid));
    }

    page = CallbackShortcuts(
      bindings: {
        if (draft != null) ...{
          const SingleActivator(LogicalKeyboardKey.keyS, control: true):
              saveNow,
          const SingleActivator(LogicalKeyboardKey.keyS, meta: true): saveNow,
        },
      },
      child: page,
    );
    return draft == null ? page : EditKeys(state: state, uid: uid, child: page);
  }
}
