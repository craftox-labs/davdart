import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Searches every Space through the command palette: opens it with [opener]
/// (default the rail's Search icon), types [text] in the all-Spaces mode and
/// waits for the debounced search to land.
Future<void> searchAllSpacesInPalette(
  WidgetTester t,
  String text, {
  Key opener = const Key('rail-search'),
}) async {
  await t.tap(find.byKey(opener));
  await t.pumpAndSettle();
  // The first character alone is the prefix.
  await t.enterText(find.byKey(const Key('palette-field')), '/');
  await t.pump(const Duration(milliseconds: 50));
  await t.enterText(find.byKey(const Key('palette-field')), text);
  // Past the typing pause, then let the stores answer.
  await t.pump(const Duration(milliseconds: 400));
  await t.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
  await t.pumpAndSettle();
}
