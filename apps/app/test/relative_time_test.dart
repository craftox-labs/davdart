import 'package:davdart_app/state/event_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('relativeTime wording and the 30 day cutoff', () {
    final now = DateTime(2026, 12, 10, 12);
    String at(Duration ago) => relativeTime(now.subtract(ago), now);
    expect(relativeTime(null, now), '');
    expect(at(const Duration(seconds: 20)), 'just now');
    expect(at(const Duration(minutes: 5)), '5 min ago');
    expect(at(const Duration(hours: 3)), '3 h ago');
    expect(at(const Duration(days: 2)), '2 d ago');
    expect(at(const Duration(days: 29)), '29 d ago');
    expect(at(const Duration(days: 31)), 'Mon 9 Nov');
  });
}
