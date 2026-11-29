import 'dart:async';

import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

/// A task store whose writes wait for [release] while [hold] is set.
class _SlowStore extends MemoryTaskStore {
  var hold = false;
  var puts = 0;
  Completer<void>? gate;

  @override
  Future<void> put(String uid, StoredTask s) async {
    puts++;
    if (hold) {
      gate = Completer<void>();
      await gate!.future;
    }
    return super.put(uid, s);
  }
}

Future<(AppState, _SlowStore)> _pump(WidgetTester t, String body) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  t.view.physicalSize = const Size(1280, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final store = _SlowStore();
  final src = SpaceNoteSource(
    Space(SpaceConfig(id: 's', name: 'S'), MemoryNoteStore()),
    seed: SeedNotes(const []),
    taskStore: store,
  );
  await t.runAsync(
    () => src.saveTask(mkTask('k', summary: 'Pay rent', description: body)),
  );
  final s = FlagState(src, prefs: MemoryStorage());
  await t.pumpWidget(DavdartApp(state: s));
  await t.pumpAndSettle();
  s.select('k');
  await t.pumpAndSettle();
  return (s, store);
}

Future<void> _ch(WidgetTester t, String ch) async {
  final upper = ch != ch.toLowerCase();
  final key = switch (ch) {
    ' ' => LogicalKeyboardKey.space,
    _ => LogicalKeyboardKey.keyA,
  };
  if (upper) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await t.sendKeyDownEvent(key, character: ch);
  await t.sendKeyUpEvent(key);
  if (upper) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await t.pump();
}

Future<void> _keys(WidgetTester t, String s) async {
  for (final ch in s.split('')) {
    await _ch(t, ch);
  }
  await t.pumpAndSettle();
}

Future<void> _enter(WidgetTester t) async {
  await t.sendKeyEvent(LogicalKeyboardKey.enter);
  await t.pumpAndSettle();
}

String _mode(WidgetTester t) => t.widget<Text>(_k('vim-mode')).data!;
String _desc(AppState s) => s.taskById('k')!.description;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('commands while a write is in flight', () {
    /// Edits with `x`, lets the debounce start a write that stays open, and
    /// types [cmd]; then lets the write finish.
    Future<AppState> run(
      WidgetTester t,
      String cmd, {
      bool enter = true,
    }) async {
      final (s, store) = await _pump(t, 'hello world\nsecond');
      s.startTaskEdit('k', focusBody: true);
      await t.pumpAndSettle();
      store.hold = true;
      await _keys(t, 'x');
      await t.pump(const Duration(milliseconds: 900));
      expect(store.gate, isNotNull, reason: 'a write is in flight');
      await _keys(t, cmd);
      if (enter) await _enter(t);
      store.hold = false;
      store.gate!.complete();
      await t.pumpAndSettle();
      return s;
    }

    testWidgets(':wq waits for the write, saves and leaves', (t) async {
      final s = await run(t, ':wq');
      expect(_k('vim-message'), findsNothing);
      expect(_k('inline-text-editing'), findsNothing);
      expect(_desc(s), 'ello world\nsecond');
    });

    testWidgets('ZZ waits for the write, saves and leaves', (t) async {
      final s = await run(t, 'ZZ', enter: false);
      expect(_k('vim-message'), findsNothing);
      expect(_k('inline-text-editing'), findsNothing);
      expect(_desc(s), 'ello world\nsecond');
    });

    testWidgets(':q! acts and shows no false message', (t) async {
      final s = await run(t, ':q!');
      expect(_k('vim-message'), findsNothing);
      expect(_k('inline-text-editing'), findsNothing);
      expect(_desc(s), isNotEmpty);
    });
  });

  group('layout and focus', () {
    testWidgets('focusing the description does not move or resize it', (
      t,
    ) async {
      final (s, _) = await _pump(t, 'hello world\nsecond');
      s.startTaskEdit('k');
      await t.pumpAndSettle();
      expect(_k('vim-mode'), findsNothing);
      final before = t.getRect(_k('edit-body'));
      s.startTaskEdit('k', focusBody: true);
      await t.pumpAndSettle();
      expect(_k('inline-text-editing'), findsOneWidget);
      expect(_mode(t), 'NORMAL');
      expect(t.getRect(_k('edit-body')), before);
    });

    testWidgets('focus loss mid-command: next open is clean, register kept', (
      t,
    ) async {
      final (s, _) = await _pump(t, 'hello world\nsecond');
      s.startTaskEdit('k', focusBody: true);
      await t.pumpAndSettle();
      await _keys(t, 'ggyy');
      await _keys(t, 'd');
      expect(t.widget<Text>(_k('vim-pending')).data, 'd');
      // The title is the other inline editor on the page: it takes the focus.
      await t.tap(_k('pane-title'));
      await t.pumpAndSettle();
      expect(_k('vim-mode'), findsNothing);
      await t.enterText(_k('edit-title'), 'Pay more');
      await t.pump(const Duration(milliseconds: 900));
      await t.pumpAndSettle();
      expect(s.taskById('k')!.summary, 'Pay more');
      s.startTaskEdit('k', focusBody: true);
      await t.pumpAndSettle();
      expect(_mode(t), 'NORMAL');
      expect(_k('vim-pending'), findsNothing);
      // The yanked line survived the rebuild.
      await _keys(t, 'P');
      await t.pump(const Duration(milliseconds: 900));
      await t.pumpAndSettle();
      expect(_desc(s), 'hello world\nhello world\nsecond');
    });

    testWidgets('long text: motions and dd stay quick', (t) async {
      final body = List.generate(
        20000,
        (i) => 'line $i of the text',
      ).join('\n');
      final (s, _) = await _pump(t, body);
      s.startTaskEdit('k', focusBody: true);
      await t.pumpAndSettle();
      final w = Stopwatch()..start();
      await _keys(t, 'G');
      await _keys(t, 'gg');
      await _keys(t, 'jjdd');
      w.stop();
      await t.pump(const Duration(milliseconds: 900));
      await t.pumpAndSettle();
      expect(_desc(s).split('\n').length, 19999);
      expect(_desc(s).contains('line 2 of'), isFalse);
      expect(w.elapsedMilliseconds, lessThan(5000));
    });
  });
}
