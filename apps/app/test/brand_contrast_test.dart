import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'package:davdart_app/theme/tokens.dart';
import 'package:flutter_test/flutter_test.dart';

double _lum(Color c) {
  double ch(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
}

double ratio(Color a, Color b) {
  final x = _lum(a), y = _lum(b);
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

double _hue(Color c) => HSVColor.fromColor(c).hue;

double _hueGap(Color a, Color b) {
  final d = (_hue(a) - _hue(b)).abs();
  return math.min(d, 360 - d);
}

void main() {
  final modes = {'light': Tokens.light, 'dark': Tokens.dark};
  for (final e in modes.entries) {
    final t = e.value;
    final m = e.key;
    test('$m: text contrast', () {
      for (final bg in [t.card, t.panel, t.frame]) {
        expect(ratio(t.fg, bg), greaterThanOrEqualTo(4.5));
      }
      expect(ratio(t.muted, t.card), greaterThanOrEqualTo(4.5));
      expect(ratio(t.muted, t.panel), greaterThanOrEqualTo(3));
      expect(ratio(t.accent, t.card), greaterThanOrEqualTo(4.5));
      expect(ratio(t.accent, t.panel), greaterThanOrEqualTo(4.5));
      expect(ratio(t.onAccent, t.accent), greaterThanOrEqualTo(4.5));
    });
    test('$m: surface hierarchy keeps frame apart from panel and card', () {
      expect(t.frame, isNot(t.panel));
      expect(t.panel, isNot(t.card));
    });
    test('$m: status colours are not confusable with the accent', () {
      for (final c in [
        t.statusDone,
        t.statusDoing,
        t.statusTodo,
        t.statusReview,
        t.priorityLow,
      ]) {
        expect(c, isNot(t.accent));
        expect(_hueGap(c, t.accent) > 25 || ratio(c, t.accent) > 1.5, isTrue);
      }
      expect(t.statusReview, isNot(t.muted));
      expect(t.statusDone, isNot(t.statusDoing));
      expect(_hueGap(t.statusDone, t.accent), greaterThan(60));
      expect(_hueGap(t.statusDoing, t.accent), greaterThan(40));
      final lime = t.palette.byKey('lime');
      if (lime != null) expect(lime.solid, isNot(t.accent));
    });
  }
  test('light accent is deep green, dark accent is brand lime', () {
    expect(Tokens.dark.accent, const Color(0xFF7CE838));
    expect(Tokens.dark.onAccent, const Color(0xFF0B1004));
    expect(Tokens.light.accent, const Color(0xFF2E6C0F));
  });
}
