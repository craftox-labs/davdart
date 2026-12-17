import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import '../state/event_rules.dart' show dayLabel;
import 'note_inline.dart';
import 'property/property_defs.dart' show PropertyDef;
import 'property/property_dialog.dart' show showDateDialog;
import 'property/property_row.dart';
import 'section_card.dart';
import 'theme.dart';

/// The day stored in a note field: `YYYY-MM-DD`. Older notes hold free text;
/// [fieldDay] returns null for that and the row shows it as written.
String formatFieldDay(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// The day of a stored field value, or null when it is not a plain date.
DateTime? fieldDay(String value) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value.trim());
  if (m == null) return null;
  final y = int.parse(m.group(1)!);
  final mo = int.parse(m.group(2)!);
  final d = int.parse(m.group(3)!);
  final day = DateTime.utc(y, mo, d);
  return day.month == mo && day.day == d ? day : null;
}

/// One row of a [DetailsCard].
class DetailSpec {
  /// A derived, read-only value ([text]).
  const DetailSpec.derived(
    this.id,
    this.label,
    this.icon,
    String this.text, {
    this.textKey,
  }) : field = null,
       child = null,
       date = false;

  /// A derived, read-only value drawn by [child] (a pill, a progress bar).
  const DetailSpec.widget(this.id, this.label, this.icon, Widget this.child)
    : text = null,
      textKey = null,
      field = null,
      date = false;

  /// Free text kept in the header [field] of the note, edited in place.
  const DetailSpec.text(this.id, this.label, this.icon, String this.field)
    : text = null,
      textKey = null,
      child = null,
      date = false;

  /// A date kept in the header [field] of the note, set and cleared through
  /// the shared date picker.
  const DetailSpec.date(this.id, this.label, this.icon, String this.field)
    : text = null,
      textKey = null,
      child = null,
      date = true;

  final String id, label;
  final IconData icon;
  final String? text;
  final Widget? child;
  final String? field;
  final bool date;
  final Key? textKey;
}

/// A card of typed property rows ([PropertySection] of [PropertyRow]s) for the
/// note [uid]: derived read-only rows, inline text fields and date rows with a
/// clear option. Parameterised by [rows], so a project page and, later, the
/// workspace Overview describe themselves with the same piece.
class DetailsCard extends StatelessWidget {
  const DetailsCard({
    super.key,
    required this.state,
    required this.uid,
    required this.rows,
    this.title = 'Details',
    this.keyPrefix = 'details',
    this.now,
  });
  final AppState state;

  /// The note whose header fields the rows read and write.
  final String? uid;
  final List<DetailSpec> rows;
  final String title;

  /// Prefix of the row keys: `<prefix>-row-<id>`, `<prefix>-<id>` (value),
  /// `edit-<prefix>-<id>` (the inline field) and `property-<prefix>-<id>`
  /// (a date row).
  final String keyPrefix;

  /// The day "today" means for the date words; the real clock by default.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final id = uid;
    Widget row(DetailSpec s) {
      final key = '$keyPrefix-${s.id}';
      if (s.field == null) {
        return PropertyRow(
          key: Key('$keyPrefix-row-${s.id}'),
          icon: s.icon,
          label: s.label,
          value:
              s.child ?? Text(s.text!, key: s.textKey, style: t.type.bodyStyle),
        );
      }
      final stored = id == null
          ? ''
          : noteInlineValue(state, id, field: s.field);
      if (s.date) {
        final day = fieldDay(stored);
        final shown = stored.isEmpty
            ? null
            : day == null
            ? stored
            : dayLabel(day, now);
        final value = shown == null
            ? null
            : Text(shown, key: Key(key), style: t.type.bodyStyle);
        if (id == null || !state.editable) {
          return PropertyRow(
            key: Key('$keyPrefix-row-${s.id}'),
            icon: s.icon,
            label: s.label,
            value: value,
            readOnly: true,
          );
        }
        // The shared date picker in its dialog: a details card is narrower
        // than the picker's popover.
        return PropertyRow(
          key: Key('property-$key'),
          icon: s.icon,
          label: s.label,
          value: value,
          interactive: true,
          onTap: () => showDateDialog(
            context,
            def: PropertyDef(key, s.label.toLowerCase(), s.icon),
            value: day,
            clearable: true,
            // An older note's free text stays until a day or Clear is picked.
            held: day == null && stored.isNotEmpty ? stored : null,
            onPick: (d) async {
              final ok = await state.setNoteField(
                id,
                s.field!,
                d == null ? null : formatFieldDay(d),
              );
              if (!ok) state.reportNotSaved(state.error ?? 'could not save');
            },
          ),
        );
      }
      return PropertyRow(
        key: Key('$keyPrefix-row-${s.id}'),
        icon: s.icon,
        label: s.label,
        value: id == null || !state.editable
            ? Text(stored, key: Key(key), style: t.type.bodyStyle)
            : NoteInlineText(
                key: Key('edit-$key'),
                state: state,
                uid: id,
                field: s.field,
                placeholder: '—',
                textKey: Key(key),
              ),
      );
    }

    return SectionCard(
      key: Key(keyPrefix),
      title: title,
      children: [
        PropertySection(rows: [for (final s in rows) row(s)]),
      ],
    );
  }
}
