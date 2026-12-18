import 'package:davdart/davdart.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import '../state/event_draft.dart';
import '../state/event_rules.dart';
import '../state/key_nav.dart';
import 'item_page.dart';
import 'item_sections.dart' show ItemSection;
import 'event_menu.dart';
import 'event_when.dart';
import 'markdown_lite.dart';
import 'mobile_item.dart';
import 'note_editor.dart';
import 'parts.dart';
import 'property/assignee_property_picker.dart' show assigneeRow;
import 'property/inline_text.dart';
import 'property/option_picker.dart';
import 'property/parent_property_picker.dart'
    show ParentPropertyPicker, projectRowValue;
import 'property/property_defs.dart';
import 'property/property_picker.dart';
import 'property/property_row.dart';
import 'property_value.dart';
import 'property/property_trigger.dart' show PropertyPopoverGroup;
import 'property/tag_property_picker.dart';
import 'repeat_fields.dart';
import 'section_label.dart';
import 'chips.dart' show LabelChip, StatusWordPill;
import 'theme.dart';

/// An event's page (peek pane or main tab): its title, location and
/// description edited in place, and when, repeat, status and labels as rows
/// that open a picker. Each pick saves at once (with Undo), so there is no
/// edit mode, no Save or Cancel and no pencil.
class EventDetail extends StatelessWidget {
  const EventDetail({
    super.key,
    required this.state,
    required this.uid,
    required this.onClose,
    this.full = false,
    this.inHeader = false,
    this.area = NavArea.main,
  });
  final AppState state;
  final String uid;
  final VoidCallback onClose;
  final bool full;
  final bool inHeader;

  /// The pane showing this page: its keyboard scrolling goes to it.
  final NavArea area;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final event = state.eventById(uid);
    if (event == null) return const SizedBox.shrink();
    final draft = state.eventDraftFor(uid);
    final edit = state.eventsEditable;
    // Narrow: no edit toggle, just the ⋯ and the buffer's dot.
    final mobile = narrowLayout(context);
    final when = eventWhenOf(event);
    final tags = state.eventTagsOf(event);
    final status = event.status;

    void titleTap() => state.startEventEdit(uid);
    void whereTap() => state.startEventEdit(uid, focusLocation: true);
    void bodyTap() => state.startEventEdit(uid, focusBody: true);

    final whenValue = PropertyValue(
      eventWhen(event),
      textKey: const Key('event-when'),
    );
    final statusValue = PropertyValue(
      eventStatusName(status),
      textKey: const Key('event-status-text'),
    );

    Widget whereValue() {
      if (draft != null) {
        return InlineText(
          key: const Key('edit-location'),
          controller: draft.locationController,
          focusNode: draft.locationFocus,
          commitSignal: draft.commitSignal,
          placeholder: 'Where…',
          style: t.type.bodyStyle,
          autoBegin: state.eventTextTargets(uid, location: true),
          onBegan: state.clearEventTextIntent,
          onCommit: (_) => state.commitEventText(uid),
          preview: (text) =>
              PropertyValue(text, textKey: const Key('event-location')),
        );
      }
      if (!edit)
        return PropertyValue(
          event.location,
          textKey: const Key('event-location'),
        );
      return FTappable(
        key: const Key('event-where-tap'),
        onPress: whereTap,
        child: Align(
          alignment: Alignment.centerLeft,
          child: event.location.isEmpty
              ? Text(
                  '—',
                  maxLines: 1,
                  style: t.type.bodyStyle.copyWith(color: t.muted),
                )
              : PropertyValue(
                  event.location,
                  textKey: const Key('event-location'),
                ),
        ),
      );
    }

    Widget whenRow([Widget? anchor]) => edit
        ? PropertyPicker<EventWhen>(
            anchor: anchor,
            id: 'when',
            uid: uid,
            state: state,
            icon: FLucideIcons.calendar,
            label: Props.when.label,
            value: whenValue,
            picker: (context, control, apply) =>
                _WhenPicker(when: when, onPick: apply),
            onPick: (v) =>
                v == null ? Future.value(false) : state.setEventWhen(uid, v),
          )
        : anchor ??
              PropertyRow(
                key: const Key('property-when'),
                icon: FLucideIcons.calendar,
                label: Props.when.label,
                value: whenValue,
                readOnly: true,
              );

    Widget? statusRow([Widget? anchor]) => edit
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
              value: status ?? '',
              onPick: (v) {
                control.hide();
                apply(v);
              },
              options: eventStatusOptions(),
            ),
            onPick: (v) =>
                state.setEventStatus(uid, v == null || v.isEmpty ? null : v),
          )
        : anchor != null || (status != null && status.isNotEmpty)
        ? anchor ??
              PropertyRow(
                key: const Key('property-status'),
                icon: Props.status.icon,
                label: Props.status.label,
                value: statusValue,
                readOnly: true,
              )
        : null;

    final rows = <Widget>[
      if (!mobile) whenRow(),
      if (edit)
        PropertyPicker<String?>(
          id: 'repeat',
          uid: uid,
          state: state,
          icon: FLucideIcons.repeat,
          label: Props.repeats.label,
          text: repeatLabel(event.rrule),
          picker: (context, control, apply) =>
              _RepeatPicker(rrule: event.rrule, when: when, onPick: apply),
          onPick: (v) => state.setEventRrule(uid, v),
        )
      else
        PropertyRow(
          key: const Key('property-repeat'),
          icon: FLucideIcons.repeat,
          label: Props.repeats.label,
          text: repeatLabel(event.rrule),
          readOnly: true,
        ),
      PropertyRow(
        key: const Key('property-where'),
        icon: FLucideIcons.mapPin,
        label: Props.where.label,
        value: whereValue(),
        readOnly: true,
      ),
      if (!mobile) ?statusRow(),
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
            suggestions: state.eventTags,
            onPick: apply,
          ),
          onPick: (v) => state.setEventTags(uid, v ?? const []),
        )
      else
        PropertyRow(
          key: const Key('property-tags'),
          icon: Props.labels.icon,
          label: Props.labels.label,
          text: tags.isEmpty ? null : tags.join(', '),
          readOnly: true,
        ),
      assigneeRow(state, uid, edit: edit),
      if (edit && state.projectsByRecent.isNotEmpty)
        PropertyPicker<String>(
          id: Props.parent.id,
          uid: uid,
          state: state,
          icon: Props.parent.icon,
          label: Props.parent.label,
          text: projectRowValue(state, uid),
          picker: (context, control, apply) => ParentPropertyPicker(
            id: Props.parent.id,
            state: state,
            uid: uid,
            onPick: (v) {
              control.hide();
              return apply(v);
            },
          ),
          onPick: (v) => state.setEventParent(uid, v),
        )
      else
        PropertyRow(
          key: const Key('property-parent'),
          icon: Props.parent.icon,
          label: Props.parent.label,
          text: projectRowValue(state, uid),
          readOnly: true,
        ),
    ];

    final page = ItemPageBody(
      state: state,
      uid: uid,
      area: area,
      full: full,
      selectable: draft == null,
      discussion: draft == null,
      bodyKey: const Key('event-detail'),
      chips: [
        // Unset: the prompt stays, so a phone can still set it.
        if ((status ?? '').isNotEmpty || edit)
          ?statusRow(
            (status ?? '').isEmpty
                ? UnsetChip(
                    Props.status.emptyLabel,
                    key: const Key('chip-status'),
                  )
                : ItemChip(
                    child: StatusWordPill(
                      eventStatusName(status),
                      t.muted,
                      key: const Key('chip-status'),
                    ),
                  ),
          ),
        whenRow(
          ItemChip(
            child: LabelChip(
              eventWhen(event),
              key: const Key('chip-when'),
              color: t.muted,
              border: t.cardBorder,
            ),
          ),
        ),
      ],
      crumb: parentCrumb(state, uid),
      header: (column) => ItemHeader(
        column: column,
        title: event.summary,
        strike: event.isCancelled,
        full: full,
        inHeader: inHeader,
        onClose: onClose,
        onTitleTap: edit && draft == null ? titleTap : null,
        editor: draft == null
            ? null
            : InlineText(
                key: const Key('edit-title'),
                controller: draft.titleController,
                focusNode: draft.titleFocus,
                commitSignal: draft.commitSignal,
                style: itemTitleStyle(context, muted: event.isCancelled)
                    .copyWith(
                      decoration: event.isCancelled
                          ? TextDecoration.lineThrough
                          : null,
                    ),
                autoBegin: state.eventTextTargets(uid),
                onBegan: state.clearEventTextIntent,
                onCommit: (_) => state.commitEventText(uid),
                preview: (text) => PaneTitle(
                  text,
                  textKey: const Key('pane-title'),
                  muted: event.isCancelled,
                  strike: event.isCancelled,
                ),
              ),
        actions: [
          if (mobile)
            MobileItemActions(
              state: state,
              uid: uid,
              editing: false,
              canEdit: false,
              onEdit: titleTap,
              draft: draft,
              groups: EventContextMenu(
                state: state,
                uid: uid,
                child: const SizedBox.shrink(),
              ).pageGroups,
            )
          else if (edit) ...[
            if (state.spaces.length > 1)
              IconAction(
                key: const Key('move-note'),
                tooltip: 'Move to Workspace…',
                icon: FLucideIcons.folderInput,
                onPress: () => showMoveEventDialog(context, state, event),
              ),
            IconAction(
              key: const Key('delete-note'),
              tooltip: 'Delete',
              icon: FLucideIcons.trash2,
              onPress: () => confirmDeleteEvent(context, state, event),
            ),
          ],
        ],
      ),
      properties: (wide) => PropertiesSection(
        state: state,
        rows: rows,
        prefKey: wide
            ? 'davdart.item-properties-collapsed.wide.v1'
            : 'davdart.item-properties-collapsed.v1',
        after: [
          if (event.isRecurring) ...[
            SizedBox(height: t.space.md),
            Text(
              'This event repeats. Editing changes the whole '
              'series; occurrences changed one by one keep their '
              'changes.',
              key: const Key('event-series-note'),
              style: t.type.captionStyle.copyWith(color: t.muted),
            ),
          ],
          if (event.recurrenceUnsupported) ...[
            SizedBox(height: t.space.md),
            Text(
              'This repeat rule is not expanded here; only the '
              'first occurrence is listed.',
              key: const Key('event-unsupported'),
              style: t.type.captionStyle.copyWith(color: t.muted),
            ),
          ],
        ],
      ),
      body: [
        if (edit || event.description.trim().isNotEmpty)
          Padding(
            padding: EdgeInsets.only(bottom: t.space.sectionHeadGap),
            child: SectionLabel(ItemSection.description),
          ),
        _description(context, event, draft, edit, bodyTap),
      ],
    );
    // Ctrl/Cmd+S saves through the fields: each one writes what it shows, so
    // it records the text it saved rather than going stale.
    void saveNow() {
      if (draft != null && draft.dirty) draft.commitSignal.ping();
    }

    Widget withKeys = CallbackShortcuts(
      bindings: {
        if (draft != null) ...{
          const SingleActivator(LogicalKeyboardKey.keyS, control: true):
              saveNow,
          const SingleActivator(LogicalKeyboardKey.keyS, meta: true): saveNow,
        },
      },
      child: page,
    );
    return draft == null
        ? withKeys
        : EditKeys(state: state, uid: uid, child: withKeys);
  }

  /// The description: markdown until it is picked, then the inline field.
  Widget _description(
    BuildContext context,
    Event event,
    EventDraft? draft,
    bool edit,
    VoidCallback onTap,
  ) {
    final t = tokensOf(context);
    if (draft != null) {
      return InlineText(
        key: const Key('edit-body'),
        controller: draft.bodyController,
        focusNode: draft.bodyFocus,
        commitSignal: draft.commitSignal,
        multiline: true,
        placeholder: ItemSection.descriptionHint,
        autoBegin: state.eventTextTargets(uid, body: true),
        onBegan: state.clearEventTextIntent,
        onCommit: (_) => state.commitEventText(uid),
        preview: MarkdownLite.new,
        vim: state,
      );
    }
    if (event.description.trim().isEmpty) {
      if (!edit) return const SizedBox.shrink();
      return touchBox(
        context,
        FTappable(
          key: const Key('event-description-tap'),
          onPress: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: t.space.xs),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                ItemSection.descriptionHint,
                style: t.type.bodyStyle.copyWith(color: t.muted),
              ),
            ),
          ),
        ),
      );
    }
    return FTappable(
      key: const Key('event-description-tap'),
      onPress: edit ? onTap : null,
      child: MarkdownLite(event.description),
    );
  }
}

/// The when fields in a picker: all day, start date and time, end date and
/// time. Each change writes the whole when at once.
class _WhenPicker extends StatelessWidget {
  const _WhenPicker({required this.when, required this.onPick});
  final EventWhen when;
  final ValueChanged<EventWhen> onPick;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.all(tokensOf(context).space.lg),
    child: EventWhenFields(
      keys: 'property-when',
      allDay: when.allDay,
      start: when.start,
      end: when.end,
      groupId: PropertyPopoverGroup.of(context),
      onAllDay: (v) => onPick(eventAllDaySwitched(when, v)),
      onStart: (date, minutes) =>
          onPick(eventStartMoved(when, date: date, minutes: minutes)),
      onEnd: (date, minutes) =>
          onPick(eventEndSet(when, date: date, minutes: minutes)),
    ),
  );
}

/// The repeat rule in a picker: frequency, interval, weekdays and end. Each
/// change writes the rule at once and the picker stays open.
class _RepeatPicker extends StatelessWidget {
  const _RepeatPicker({
    required this.rrule,
    required this.when,
    required this.onPick,
  });
  final String? rrule;
  final EventWhen when;
  final ValueChanged<String?> onPick;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.all(tokensOf(context).space.lg),
    child: RepeatFields(
      keys: 'property-repeat',
      rrule: rrule,
      start: when.start,
      allDay: when.allDay,
      groupId: PropertyPopoverGroup.of(context),
      onChange: onPick,
    ),
  );
}
