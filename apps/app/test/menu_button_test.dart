import 'package:davdart_app/ui/menu_button.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

void main() {
  testWidgets('rows toggle, a badge counts, closeOnPick shuts the menu', (
    t,
  ) async {
    final on = <String>{};
    late StateSetter set;
    await t.pumpWidget(
      MaterialApp(
        builder: (c, child) => FTheme(
          data: buildTheme(Brightness.light, touch: false),
          child: child!,
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: StatefulBuilder(
              builder: (context, s) {
                set = s;
                return ToolbarMenuButton(
                  keyName: 'tm',
                  icon: FLucideIcons.listFilter,
                  label: 'Filter',
                  badge: on.length,
                  sections: [
                    MenuSection('One', [
                      for (final id in ['a', 'b'])
                        MenuChoice(
                          id,
                          'Row $id',
                          checked: on.contains(id),
                          onPress: () => set(() {
                            on.contains(id) ? on.remove(id) : on.add(id);
                          }),
                        ),
                    ]),
                    MenuSection('Two', [
                      MenuChoice('c', 'Row c', checked: false, onPress: () {}),
                    ]),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('tm-badge')), findsNothing);
    await t.tap(find.byKey(const Key('tm')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('tm-title-Two')), findsOneWidget);
    await t.tap(find.byKey(const Key('tm-a')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('tm-badge')), findsOneWidget);
    // Still open and now checked.
    expect(find.byKey(const Key('tm-b')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('tm-a')),
        matching: find.byIcon(FLucideIcons.check),
      ),
      findsOneWidget,
    );
  });

  testWidgets('closeOnPick shuts the menu after a row', (t) async {
    var picked = 0;
    await t.pumpWidget(
      MaterialApp(
        builder: (c, child) => FTheme(
          data: buildTheme(Brightness.light, touch: false),
          child: child!,
        ),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: ToolbarMenuButton(
              keyName: 'tm',
              icon: FLucideIcons.layers,
              label: 'Group',
              closeOnPick: true,
              sections: [
                MenuSection('Group', [
                  MenuChoice('a', 'A', checked: true, onPress: () => picked++),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
    await t.tap(find.byKey(const Key('tm')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tm-a')));
    await t.pumpAndSettle();
    expect(picked, 1);
    expect(find.byKey(const Key('tm-a')), findsNothing);
  });

  testWidgets('the button keeps the width of its widest stable label', (
    t,
  ) async {
    const labels = [
      'Group: Tree',
      'Group: Folder',
      'Group: Project',
      'Group: None',
    ];
    Future<double> width(String label) async {
      await t.pumpWidget(
        MaterialApp(
          builder: (c, child) => FTheme(
            data: buildTheme(Brightness.light, touch: false),
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: ToolbarMenuButton(
                keyName: 'tm',
                icon: FLucideIcons.layers,
                label: label,
                closeOnPick: true,
                stableLabels: labels,
                sections: [
                  MenuSection('Group by', [
                    for (final l in labels)
                      MenuChoice(l, l, checked: false, onPress: () {}),
                  ]),
                ],
              ),
            ),
          ),
        ),
      );
      return t.getSize(find.byKey(const Key('tm'))).width;
    }

    final widths = [for (final l in labels) await width(l)];
    for (final w in widths.skip(1)) {
      expect(w, widths.first);
    }
  });
}
