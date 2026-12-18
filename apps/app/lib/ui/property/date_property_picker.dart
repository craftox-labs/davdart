import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../state/app_state.dart' show AppState;
import '../../state/event_rules.dart' show dayLabel, monthName;
import '../task_parts.dart' show dayFromToday;
import '../option_keys.dart';
import '../../theme/tokens.dart';
import '../theme.dart';
import 'option_picker.dart';
import 'property_defs.dart';
import 'property_picker.dart';
import 'property_row.dart';

/// The next Monday after [now] (a Monday gives the one a week on).
DateTime nextWeekDay([DateTime? now]) {
  final today = dayFromToday(0, now);
  return DateTime.utc(
    today.year,
    today.month,
    today.day + DateTime.daysPerWeek - today.weekday + 1,
  );
}

/// A date in a picker: Today, Tomorrow and Next week (the next Monday), then
/// a calendar that fills the width it is given, then Clear (when a value is
/// set or the field is [clearable]) as a plain secondary action.
class DatePropertyPicker extends StatelessWidget {
  const DatePropertyPicker({
    super.key,
    required this.id,
    this.value,
    required this.onPick,
    this.now,
    this.clearable = false,
    this.held,
  });

  /// Names the rows' keys (`property-date-<id>-...`).
  final String id;

  /// The picked day (a UTC date at midnight), or null.
  final DateTime? value;
  final ValueChanged<DateTime?> onPick;

  /// The day "today" means; the real clock by default.
  final DateTime? now;

  /// Shows Clear even while no day is set (a field that can be emptied).
  final bool clearable;

  /// Text the field holds that is not a date (an older note's free text):
  /// shown above the options, kept until a day is picked or Clear is pressed,
  /// and the keyboard cursor starts on nothing so Enter never replaces it.
  final String? held;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final clock = now ?? DateTime.now();
    final picked = value == null ? null : dayFromToday(0, value);
    final shortcuts = [
      ('today', 'Today', dayFromToday(0, clock), null),
      ('tomorrow', 'Tomorrow', dayFromToday(1, clock), null),
      ('next-week', 'Next week', nextWeekDay(clock), true),
    ];
    final narrow = MediaQuery.sizeOf(context).width < Tokens.stackBreakpoint;
    final hasClear = value != null || clearable;
    // The keyboard cursor runs over the shortcuts, then Clear.
    // Only a picked quick day starts it there (as only the selected value
    // wears the selection): a date picked in the grid, like free text, leaves
    // the quick rows plain.
    final current = picked == null
        ? 0
        : shortcuts.indexWhere((s) => s.$3 == picked);
    return OptionKeys(
      startNone: held != null || current < 0,
      count: shortcuts.length + (hasClear ? 1 : 0),
      initial: current,
      onSelect: (i) => onPick(i < shortcuts.length ? shortcuts[i].$3 : null),
      builder: (context, cursor) => Padding(
        padding: EdgeInsets.all(t.property.pickerPadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (held != null)
              Padding(
                padding: EdgeInsets.all(t.property.pickerRowPadding),
                child: Text(
                  'Currently: $held',
                  key: Key('property-date-$id-held'),
                  style: t.type.captionStyle.copyWith(color: t.muted),
                ),
              ),
            for (final (i, s) in shortcuts.indexed)
              PickerRow(
                key: Key('property-date-$id-${s.$1}'),
                label: s.$2,
                hint: s.$4 == null ? null : dayLabel(s.$3, clock),
                icon: FLucideIcons.calendar,
                selected: picked != null && picked == s.$3,
                cursor: cursor == i,
                onPress: () => onPick(s.$3),
              ),
            Container(
              height: t.property.dividerThickness,
              margin: EdgeInsets.symmetric(
                vertical: t.property.pickerDividerMargin,
              ),
              color: t.divider,
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: t.property.pickerListMaxHeight,
              ),
              child: SingleChildScrollView(
                child: LayoutBuilder(
                  builder: (context, c) => GridKeys(
                    child: FCalendar.grid(
                      key: Key('property-date-$id-calendar'),
                      // The stock header cannot shrink its month label, so on
                      // a phone (or large text) it overflows: use one whose
                      // label gives way to the arrows.
                      headerBuilder: (context, controller, _, child) =>
                          narrow &&
                              controller.type == FCalendarPickerGridType.day
                          ? _CompactHeader(controller: controller)
                          : child,
                      // Seven columns across the width given, a comfortable
                      // day size, and no box or border around it.
                      style: FCalendarStyleDelta.delta(
                        decoration: const DecorationDelta.value(
                          BoxDecoration(),
                        ),
                        padding: const EdgeInsetsGeometryDelta.value(
                          EdgeInsets.zero,
                        ),
                        dayPickerStyle: FCalendarDayPickerStyleDelta.delta(
                          dayStyles: calendarDayStyles(t),
                          daySize: Size(
                            c.maxWidth / DateTime.daysPerWeek,
                            t.property.calendarDay,
                          ),
                        ),
                      ),
                      selectionControl: FDateSelectionControl.managedSingle(
                        initial: value,
                        onChange: (d) {
                          if (d != null) {
                            onPick(DateTime.utc(d.year, d.month, d.day));
                          }
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (hasClear)
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: EdgeInsets.only(top: t.property.pickerDividerMargin),
                  child: FButton(
                    key: Key('property-date-$id-clear'),
                    variant: cursor == shortcuts.length
                        ? FButtonVariant.secondary
                        : FButtonVariant.outline,
                    mainAxisSize: MainAxisSize.min,
                    onPress: () => onPick(null),
                    child: const Text('Clear'),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Day cell looks that keep "selected" the only filled or outlined state:
/// today is bold (forui underlines it), and the keyboard focus ring on a day
/// that is not selected is the neutral border, not the primary colour a
/// selection wears (focus lands on today when the grid opens).
@visibleForTesting
FVariantsDelta<
  FCalendarDayVariantConstraint,
  FCalendarDayVariant,
  FCalendarDayStyle,
  FCalendarDayStyleDelta
>
calendarDayStyles(Tokens t) {
  final ring = DecorationDelta.value(ShapeDecoration(shape: t.calendarDayRing));
  return FVariantsDelta.delta([
    .match({.today}, .delta(textStyle: _todayText(t))),
    .exact({.today.and(.focused)}, .delta(textStyle: _todayText(t))),
    .exact({
      .focused,
      .today.and(.focused),
      .adjacent.and(.focused),
      .adjacent.and(.today).and(.focused),
    }, .delta(foreground: ring)),
  ]);
}

TextStyleDelta _todayText(Tokens t) =>
    TextStyleDelta.delta(fontWeight: t.type.semibold, decoration: () => null);

/// The calendar's day-picker header for a narrow screen: the month label
/// takes what the arrows leave and ends in an ellipsis; tapping it still
/// cycles to the month and year pickers.
class _CompactHeader extends StatelessWidget {
  const _CompactHeader({required this.controller});

  final FGridCalendarController controller;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final day = controller.day;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => Row(
        children: [
          Expanded(
            child: FTappable.static(
              key: const Key('property-date-calendar-month'),
              onPress: controller.cycle,
              builder: (context, _, _) => ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: t.property.pickerRowHeight,
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Text(
                    '${monthName(controller.currentMonth.month, full: true)} '
                    '${controller.currentMonth.year}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.type.bodyStyle,
                  ),
                ),
              ),
            ),
          ),
          FButton.icon(
            variant: FButtonVariant.ghost,
            semanticsLabel: 'Previous month',
            onPress: day.hasPrevious ? day.previous : null,
            child: const Icon(FLucideIcons.chevronLeft),
          ),
          FButton.icon(
            variant: FButtonVariant.ghost,
            semanticsLabel: 'Next month',
            onPress: day.hasNext ? day.next : null,
            child: const Icon(FLucideIcons.chevronRight),
          ),
        ],
      ),
    );
  }
}

/// A date row of an item page (due, start): its chip or word as [value], a
/// [DatePropertyPicker] as the way in ([pick] saves it), plain text in a
/// read-only Space.
Widget dateRow(
  AppState state,
  String uid, {
  required PropertyDef def,
  required DateTime? day,
  required Widget? value,
  required bool edit,
  required Future<bool> Function(DateTime? day) pick,
  Widget? anchor,
}) {
  if (!edit) {
    return anchor ??
        PropertyRow(
          key: Key('property-${def.id}'),
          icon: def.icon,
          label: def.label,
          value: value,
          readOnly: true,
        );
  }
  return PropertyPicker<DateTime>(
    anchor: anchor,
    id: def.id,
    uid: uid,
    state: state,
    icon: def.icon,
    label: def.label,
    value: value,
    hint: def.pickerHint,
    picker: (context, control, apply) => DatePropertyPicker(
      id: def.id,
      value: day,
      clearable: true,
      onPick: (d) {
        control.hide();
        apply(d);
      },
    ),
    onPick: pick,
  );
}
