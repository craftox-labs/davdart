import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

const _phones = [Size(320, 568), Size(390, 844)];

void main() {
  testWidgets('wide: the rail Search icon opens the palette', (t) async {
    final s = await pumpTasksApp(t);
    final before = s.section;
    await t.tap(_k('rail-search'));
    await t.pumpAndSettle();
    expect(_k('palette'), findsOneWidget);
    // No Search panel any more: the section stays where it was.
    expect(s.section, before);
    expect(s.section, isNot(Section.search));
  });

  testWidgets('a restored Search section lands on the Projects panel', (
    t,
  ) async {
    final prefs = MemoryStorage()..write('davdart.section.v1', 'search');
    final s = await pumpTasksApp(t, prefs: prefs);
    expect(s.section, Section.projects);
    expect(_k('palette'), findsNothing);
  });

  for (final size in _phones) {
    testWidgets('phone $size: the bar and top search icons open it', (t) async {
      await pumpTasksApp(t, size: size);
      await t.tap(_k('bar-search'));
      await t.pumpAndSettle();
      expect(_k('palette'), findsOneWidget);
      // A full-screen sheet: the panel spans the screen width.
      expect(t.getSize(_k('palette')).width, size.width);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(_k('palette'), findsNothing);
      await t.tap(_k('top-search'));
      await t.pumpAndSettle();
      expect(_k('palette'), findsOneWidget);
      expect(t.getSize(_k('palette')).height, size.height);
    });
  }
}
