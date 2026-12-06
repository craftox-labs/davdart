import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/segmented.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Future<AppState> _app(
  WidgetTester t, {
  Size size = const Size(1280, 900),
  MemoryStorage? prefs,
}) async {
  final s = await pumpTasksApp(
    t,
    size: size,
    prefs: prefs,
    notes: [
      Note(uid: 'c', summary: 'Projects', categories: [folderTag, projectsTag]),
      Note(uid: 'p', summary: 'Alpha', parentUid: 'c', categories: [folderTag]),
      Note(
        uid: 'pn',
        summary: 'Project note',
        parentUid: 'p',
        categories: const ['status-todo'],
      ),
      Note(uid: 'plain', summary: 'Plain note', parentUid: 'p'),
      Note(
        uid: 'loose',
        summary: 'Loose note',
        categories: const ['status-todo'],
      ),
    ],
    tasks: [
      mkTask('pt', summary: 'Project task', parent: 'p'),
      mkTask('lt', summary: 'Loose task'),
    ],
  );
  await s.activateTab(null);
  await t.pumpAndSettle();
  return s;
}

void main() {
  testWidgets('Home shows the project page\'s four views in order', (t) async {
    await _app(t);
    expect(_k('home-tabs'), findsOneWidget);
    for (final id in ['overview', 'board', 'events', 'notes']) {
      expect(_k('home-tab-$id'), findsOneWidget, reason: id);
    }
    final tabs = _k('home-tabs');
    for (final label in ['Overview', 'Board', 'Calendar', 'Notes']) {
      expect(
        find.descendant(of: tabs, matching: find.text(label)),
        findsOneWidget,
        reason: label,
      );
    }
  });

  testWidgets('the saved Home view loads old and new values', (t) async {
    for (final (saved, want) in [
      ('calendar', HomeView.calendar),
      ('board', HomeView.board),
      ('notes', HomeView.notes),
      ('overview', HomeView.overview),
      ('not-a-view', HomeView.overview),
    ]) {
      final prefs = MemoryStorage();
      prefs.write('davdart.home.view.v1.default', saved);
      final s = await _app(t, prefs: prefs);
      expect(s.homeView, want, reason: saved);
    }
  });

  testWidgets('Board and Notes list the whole Space', (t) async {
    await _app(t);
    await t.tap(_k('home-tab-board'));
    await t.pumpAndSettle();
    expect(_k('home-board-tab'), findsOneWidget);
    // The Board is the status cards: both notes of the Space that carry one,
    // the plain note not among them.
    for (final title in ['Project note', 'Loose note']) {
      expect(
        find.descendant(of: _k('home-board-tab'), matching: find.text(title)),
        findsOneWidget,
        reason: 'board: $title',
      );
    }
    expect(
      find.descendant(
        of: _k('home-board-tab'),
        matching: find.text('Plain note'),
      ),
      findsNothing,
    );
    await t.tap(_k('home-tab-notes'));
    await t.pumpAndSettle();
    expect(_k('home-notes-tab'), findsOneWidget);
    // The notes of the whole Space, whatever project they sit under; a note
    // with a status is a board item and the list hides it by default.
    expect(
      find.descendant(
        of: _k('home-notes-tab'),
        matching: find.text('Plain note'),
      ),
      findsOneWidget,
      reason: 'notes: the whole Space',
    );
    for (final title in ['Project note', 'Loose note']) {
      expect(
        find.descendant(of: _k('home-notes-tab'), matching: find.text(title)),
        findsNothing,
        reason: 'notes (board items hidden): $title',
      );
    }
    // The Filter's Include board items shows them, in the same list.
    await t.tap(_k('wn-filter'));
    await t.pumpAndSettle();
    await t.tap(_k('wn-filter-board-items'));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    for (final title in ['Project note', 'Loose note']) {
      expect(
        find.descendant(of: _k('home-notes-tab'), matching: find.text(title)),
        findsOneWidget,
        reason: 'notes (board items included): $title',
      );
    }
  });

  testWidgets('320dp: four full-width segments, no overflow', (t) async {
    await _app(t, size: const Size(320, 568));
    expect(t.widget<Segmented<HomeView>>(_k('home-tabs')).fullWidth, isTrue);
    for (final id in ['overview', 'board', 'events', 'notes']) {
      await t.tap(_k('home-tab-$id'));
      await t.pumpAndSettle();
      final ex = t.takeException();
      expect(
        ex,
        isNull,
        reason: ex is FlutterError ? ex.toStringDeep() : '$id: $ex',
      );
    }
  });
}
