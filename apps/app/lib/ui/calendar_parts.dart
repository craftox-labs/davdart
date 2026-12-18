import 'package:flutter/widgets.dart';

import '../state/event_rules.dart' show weekdayName;
import 'motion.dart';
import 'theme.dart';

/// A day's number in the calendar's circle: filled with the accent when
/// [selected], ringed when it is [today] (and not selected), [muted] outside
/// the shown month. The one look in the Month cells, the Week header and the
/// Year mini-months.
class DayNumber extends StatelessWidget {
  const DayNumber(
    this.day, {
    super.key,
    this.selected = false,
    this.today = false,
    this.muted = false,
    this.numberKey,
  });
  final int day;

  /// The key of the circle itself.
  final Key? numberKey;
  final bool selected, today, muted;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return MotionFill(
      key: numberKey,
      width: t.sizes.calendarNumber,
      height: t.sizes.calendarNumber,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? t.accent : null,
        border: today && !selected
            ? Border.all(color: t.accent, width: t.sizes.ring)
            : null,
      ),
      child: Text(
        '$day',
        style: t.type.captionStrong.copyWith(
          color: selected
              ? t.onAccent
              : muted
              ? t.muted
              : t.fg,
        ),
      ),
    );
  }
}

/// The weekday header row of a month grid (Mo to Su from the week's [first]
/// day): one fixed-height row, so the grid's chrome does not depend on the
/// label font. Month view and every Year mini-month draw it.
class WeekdayRow extends StatelessWidget {
  const WeekdayRow({super.key, required this.first});
  final int first;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return SizedBox(
      height: t.sizes.calendarWeekdayRow,
      child: Row(
        children: [
          for (var i = 0; i < 7; i++)
            Expanded(
              child: Center(
                child: Text(
                  weekdayName((first - 1 + i) % 7 + 1).substring(0, 2),
                  style: t.type.sectionLabelStyle.copyWith(color: t.muted),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
