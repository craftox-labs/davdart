import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/property/date_property_picker.dart';
import 'package:davdart_app/ui/theme.dart' show buildTheme;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

void main() {
  final theme = buildTheme(Brightness.light, touch: false);
  final base = FCalendarDayStyles.inherit(
    colors: theme.colors,
    typography: theme.typography,
    style: theme.style,
  );
  final styles = calendarDayStyles(Tokens.light)(base);
  Color? fill(FCalendarDayStyle s) => (s.foreground as ShapeDecoration).color;
  Color? ring(FCalendarDayStyle s) =>
      ((s.foreground as ShapeDecoration).shape as OutlinedBorder).side.color;

  test('today is not styled as the selected day', () {
    final today = styles.resolve({FCalendarDayVariant.today});
    final selected = styles.resolve({FCalendarDayVariant.single});
    expect(fill(selected), theme.colors.primary);
    expect(fill(today), isNot(theme.colors.primary));
    expect(today.textStyle.fontWeight, Tokens.light.type.semibold);
    expect(today.textStyle.decoration, isNot(TextDecoration.underline));
  });

  test('a focused day that is not selected has the neutral ring', () {
    for (final v in [
      {FCalendarDayVariant.focused},
      {FCalendarDayVariant.today, FCalendarDayVariant.focused},
    ]) {
      expect(
        ring(styles.resolve(v)),
        isNot(theme.colors.primary),
        reason: '$v',
      );
    }
  });
}
