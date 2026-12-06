import 'package:davdart/davdart.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_action.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/state/workspace_session.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/app_actions.dart';
import 'package:davdart_app/ui/property/inline_text.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tasks_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

/// The one editor with Vim editing: a note's body. The task and event
/// descriptions are plain multiline inline fields (see the last group, and the
/// design doc's stage list: stage 1 defers Vim in descriptions).
class _Kind {
  _Kind(this.name, this.uid, this.start, this.body);
  final String name;
  final String uid;
  final void Function(AppState s) start;
  final String Function(AppState s) body;
}

final _kinds = [
  _Kind(
    'note',
    'n1',
    (s) => s.startEdit('n1'),
    (s) => s.draftFor('n1')!.bodyController.text,
  ),
];

Future<AppState> _open(WidgetTester t, _Kind k, {MemoryStorage? prefs}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  final s = await pumpTasksApp(
    t,
    prefs: prefs,
    notes: [
      Note(uid: 'n1', summary: 'Note one', description: 'hello world\nsecond'),
    ],
    tasks: [mkTask('k1', days: 0, description: 'hello world\nsecond')],
    events: [
      mkEvent('e1', days: 0, hour: 9, description: 'hello world\nsecond'),
    ],
  );
  s.select(k.uid);
  await t.pumpAndSettle();
  k.start(s);
  await t.pumpAndSettle();
  expect(s.isEditing(k.uid), isTrue);
  return s;
}

/// Click into the body (INSERT at the click), then Esc to NORMAL.
Future<void> _toNormal(WidgetTester t) async {
  await t.tap(_k('edit-body'));
  await t.pumpAndSettle();
  await _esc(t);
}

Future<void> _esc(WidgetTester t) async {
  await t.sendKeyEvent(LogicalKeyboardKey.escape);
  await t.pumpAndSettle();
}

/// Presses the character [ch] the way a keyboard reports it.
Future<void> _ch(WidgetTester t, String ch) async {
  final upper = ch != ch.toLowerCase();
  final key = ch == ' ' ? LogicalKeyboardKey.space : LogicalKeyboardKey.keyA;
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

Future<void> _chord(
  WidgetTester t,
  List<LogicalKeyboardKey> mods,
  LogicalKeyboardKey key,
) async {
  for (final m in mods) {
    await t.sendKeyDownEvent(m);
  }
  await t.sendKeyDownEvent(key);
  await t.sendKeyUpEvent(key);
  for (final m in mods.reversed) {
    await t.sendKeyUpEvent(m);
  }
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final k in _kinds) {
    group('vim field: ${k.name}', () {
      testWidgets('starts in NORMAL with the footer', (t) async {
        await _open(t, k);
        expect(_mode(t), 'NORMAL');
        expect(_k('edit-body'), findsOneWidget);
      });

      testWidgets('a click enters INSERT and typing inserts text', (t) async {
        final s = await _open(t, k);
        await t.tap(_k('edit-body'));
        await t.pumpAndSettle();
        expect(_mode(t), 'INSERT');
        await t.enterText(_k('edit-body'), 'typed text');
        await t.pumpAndSettle();
        expect(k.body(s), 'typed text');
      });

      testWidgets('NORMAL does not type characters', (t) async {
        final s = await _open(t, k);
        await _toNormal(t);
        expect(_mode(t), 'NORMAL');
        await _keys(t, 'zqy');
        expect(k.body(s), 'hello world\nsecond');
        expect(_mode(t), 'NORMAL');
      });

      testWidgets('NORMAL commands edit: x, dd, i then Esc', (t) async {
        final s = await _open(t, k);
        await _toNormal(t);
        await _keys(t, 'gg');
        await _keys(t, 'x');
        expect(k.body(s), 'ello world\nsecond');
        await _keys(t, 'dd');
        expect(k.body(s), 'second');
        await _keys(t, 'iX');
        expect(_mode(t), 'INSERT');
        await t.enterText(_k('edit-body'), 'Xsecond');
        await _esc(t);
        expect(_mode(t), 'NORMAL');
        expect(k.body(s), 'Xsecond');
      });

      testWidgets('Esc: INSERT to NORMAL; NORMAL does nothing and stays', (
        t,
      ) async {
        final s = await _open(t, k);
        await t.tap(_k('edit-body'));
        await t.pumpAndSettle();
        expect(_mode(t), 'INSERT');
        s.nav.markShown();
        await _esc(t);
        expect(_mode(t), 'NORMAL');
        expect(s.isEditing(k.uid), isTrue);
        for (var i = 0; i < 3; i++) {
          await _esc(t);
        }
        expect(_mode(t), 'NORMAL');
        expect(s.isEditing(k.uid), isTrue);
        expect(s.nav.shown, isTrue, reason: 'Esc in NORMAL must not hide');
      });

      testWidgets('v, V and Esc', (t) async {
        final s = await _open(t, k);
        await _toNormal(t);
        await _keys(t, 'gg');
        await _keys(t, 'v');
        expect(_mode(t), 'VISUAL');
        await _keys(t, 'e');
        await _keys(t, 'd');
        expect(k.body(s), ' world\nsecond');
        await _keys(t, 'V');
        expect(_mode(t), 'V-LINE');
        await _esc(t);
        expect(_mode(t), 'NORMAL');
      });

      testWidgets(':wq saves and leaves', (t) async {
        final s = await _open(t, k);
        await _toNormal(t);
        await _keys(t, 'ggx');
        await _keys(t, ':wq');
        expect(find.text(':wq'), findsOneWidget);
        await _enter(t);
        expect(s.isEditing(k.uid), isFalse);
        expect(s.tree.find('n1')!.note.description, contains('ello world'));
      });

      testWidgets('ZZ saves and leaves', (t) async {
        final s = await _open(t, k);
        await _toNormal(t);
        await _keys(t, 'ggxZZ');
        expect(s.isEditing(k.uid), isFalse);
      });

      testWidgets(':w saves and stays', (t) async {
        final s = await _open(t, k);
        await _toNormal(t);
        await _keys(t, 'ggx:w');
        await _enter(t);
        expect(s.isEditing(k.uid), isTrue);
        expect(s.dirtyFor(k.uid), isFalse);
        expect(_mode(t), 'NORMAL');
      });

      testWidgets(':q! discards', (t) async {
        final s = await _open(t, k);
        await _toNormal(t);
        await _keys(t, 'ggx:q!');
        await _enter(t);
        expect(s.isEditing(k.uid), isFalse);
        expect(find.text('Unsaved changes'), findsNothing);
      });

      testWidgets(':q on a clean edit leaves, on a dirty one asks', (t) async {
        final s = await _open(t, k);
        await _toNormal(t);
        await _keys(t, 'ggx:q');
        await _enter(t);
        expect(find.text('Keep editing'), findsOneWidget);
        expect(s.isEditing(k.uid), isTrue);
        await t.tap(find.text('Keep editing'));
        await t.pumpAndSettle();
        await _keys(t, 'u');
        await _keys(t, ':q');
        await _enter(t);
        expect(s.isEditing(k.uid), isFalse);
      });

      testWidgets('ZQ goes through the guard', (t) async {
        final s = await _open(t, k);
        await _toNormal(t);
        await _keys(t, 'ggxZQ');
        expect(find.text('Keep editing'), findsOneWidget);
        expect(s.isEditing(k.uid), isTrue);
      });

      testWidgets('Ctrl+Enter saves and leaves from NORMAL', (t) async {
        final s = await _open(t, k);
        await _toNormal(t);
        await _keys(t, 'ggx');
        await _chord(t, [
          LogicalKeyboardKey.controlLeft,
        ], LogicalKeyboardKey.enter);
        expect(s.isEditing(k.uid), isFalse);
      });

      testWidgets('Esc in the title field closes it, the next leaves', (
        t,
      ) async {
        final s = await _open(t, k);
        await t.tap(_k('edit-title'));
        await t.pumpAndSettle();
        await _esc(t);
        expect(_k('inline-text-editing'), findsNothing);
        expect(s.isEditing(k.uid), isTrue);
        await _esc(t);
        expect(s.isEditing(k.uid), isFalse);
      });
    });
  }

  group('vim field: keys and footer', () {
    final k = _kinds.first;

    testWidgets('pending keys, count and Ex line show in the footer', (
      t,
    ) async {
      await _open(t, k);
      await _toNormal(t);
      expect(_k('vim-pending'), findsNothing);
      await _keys(t, '2d');
      expect(t.widget<Text>(_k('vim-pending')).data, '2d');
      await _esc(t);
      expect(_k('vim-pending'), findsNothing);
      await _keys(t, ':');
      expect(t.widget<Text>(_k('vim-ex')).data, ':');
      await _esc(t);
      expect(_k('vim-ex'), findsNothing);
      await _keys(t, 'gg');
      expect(_k('vim-pending'), findsNothing);
    });

    testWidgets('an unknown Ex command shows a message', (t) async {
      await _open(t, k);
      await _toNormal(t);
      await _keys(t, ':nope');
      await _enter(t);
      expect(_k('vim-message'), findsOneWidget);
    });

    testWidgets('mode indicator text for every mode', (t) async {
      await _open(t, k);
      await _toNormal(t);
      expect(_mode(t), 'NORMAL');
      await _keys(t, 'v');
      expect(_mode(t), 'VISUAL');
      await _esc(t);
      await _keys(t, 'V');
      expect(_mode(t), 'V-LINE');
      await _esc(t);
      await _keys(t, 'i');
      expect(_mode(t), 'INSERT');
    });

    testWidgets('block caret: NORMAL selects one character', (t) async {
      final s = await _open(t, k);
      await _toNormal(t);
      await _keys(t, 'gg');
      final c = s.draftFor('n1')!.bodyController;
      expect(c.selection, const TextSelection(baseOffset: 0, extentOffset: 1));
      await _keys(t, 'l');
      expect(c.selection, const TextSelection(baseOffset: 1, extentOffset: 2));
    });

    testWidgets('caret keeps the block width on an empty line', (t) async {
      final s = await _open(t, k);
      await t.tap(_k('edit-body'));
      await t.pumpAndSettle();
      await t.enterText(_k('edit-body'), 'hello\n\nworld');
      await t.pumpAndSettle();
      await _esc(t);
      RenderEditable caret() => t.allRenderObjects
          .whereType<RenderEditable>()
          .firstWhere((r) => r.text?.toPlainText() == 'hello\n\nworld');
      // NORMAL with a character under it is the one-character selection.
      await _keys(t, 'gg');
      final c = s.draftFor('n1')!.bodyController;
      expect(c.selection, const TextSelection(baseOffset: 0, extentOffset: 1));
      // On the empty line nothing is selected, so the caret is what shows; it
      // keeps the block width instead of shrinking to the INSERT caret.
      await _keys(t, 'j');
      expect(c.selection.isCollapsed, isTrue);
      expect(caret().cursorWidth, Tokens.light.sizes.vimCaret);
      await _keys(t, 'i');
      expect(caret().cursorWidth, lessThan(Tokens.light.sizes.vimCaret));
    });

    testWidgets('search and u/Ctrl-r', (t) async {
      final s = await _open(t, k);
      await _toNormal(t);
      await _keys(t, 'gg/world');
      await _enter(t);
      await _keys(t, 'x');
      expect(s.draftFor('n1')!.bodyController.text, 'hello orld\nsecond');
      await _keys(t, 'u');
      expect(s.draftFor('n1')!.bodyController.text, 'hello world\nsecond');
      await _chord(t, [
        LogicalKeyboardKey.controlLeft,
      ], LogicalKeyboardKey.keyR);
      expect(s.draftFor('n1')!.bodyController.text, 'hello orld\nsecond');
    });

    testWidgets('Ctrl+Z in INSERT undoes through the engine', (t) async {
      final s = await _open(t, k);
      await t.tap(_k('edit-body'));
      await t.pumpAndSettle();
      await t.enterText(_k('edit-body'), 'changed');
      await t.pumpAndSettle();
      expect(s.draftFor('n1')!.bodyController.text, 'changed');
      await _chord(t, [
        LogicalKeyboardKey.controlLeft,
      ], LogicalKeyboardKey.keyZ);
      expect(s.draftFor('n1')!.bodyController.text, 'hello world\nsecond');
      expect(_mode(t), 'INSERT');
    });
  });

  group('vim field: leader and chords', () {
    final k = _kinds.first;

    testWidgets('Space g t goes to Tasks', (t) async {
      final s = await _open(t, k);
      await _toNormal(t);
      await _keys(t, ' ');
      expect(t.widget<Text>(_k('vim-pending')).data, '<Space>');
      await _keys(t, 'g');
      expect(t.widget<Text>(_k('vim-pending')).data, '<Space>g');
      await _keys(t, 't');
      expect(s.workspacePage, WorkspacePage.tasks);
      expect(s.draftFor('n1'), isNotNull);
    });

    testWidgets('Space Space opens the palette', (t) async {
      await _open(t, k);
      await _toNormal(t);
      await _keys(t, '  ');
      expect(_k('palette'), findsOneWidget);
    });

    testWidgets('Space : opens the palette', (t) async {
      await _open(t, k);
      await _toNormal(t);
      await _keys(t, ' :');
      expect(_k('palette'), findsOneWidget);
    });

    testWidgets('Space with an unbound key does nothing', (t) async {
      final s = await _open(t, k);
      await _toNormal(t);
      await _keys(t, ' 9');
      expect(_k('vim-pending'), findsNothing);
      expect(s.draftFor('n1')!.bodyController.text, 'hello world\nsecond');
    });

    testWidgets('in INSERT a space types a space, no leader', (t) async {
      await _open(t, k);
      await t.tap(_k('edit-body'));
      await t.pumpAndSettle();
      await _keys(t, ' ');
      expect(_k('vim-pending'), findsNothing);
      expect(_mode(t), 'INSERT');
    });

    testWidgets('chords work in INSERT', (t) async {
      final s = await _open(t, k);
      await t.tap(_k('edit-body'));
      await t.pumpAndSettle();
      expect(_mode(t), 'INSERT');
      // Native Linux: Ctrl+Shift+Q is go to Tasks.
      await _chord(t, [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.shiftLeft,
      ], LogicalKeyboardKey.keyQ);
      expect(s.workspacePage, WorkspacePage.tasks);
    });

    testWidgets('chords work in NORMAL', (t) async {
      final s = await _open(t, k);
      await _toNormal(t);
      await _chord(t, [
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.shiftLeft,
      ], LogicalKeyboardKey.keyQ);
      expect(s.workspacePage, WorkspacePage.tasks);
    });
  });

  group('vim field: IME and setting', () {
    final k = _kinds.first;

    testWidgets('a composing IME keeps its keys (Esc does not leave INSERT)', (
      t,
    ) async {
      final s = await _open(t, k);
      await t.tap(_k('edit-body'));
      await t.pumpAndSettle();
      final c = s.draftFor('n1')!.bodyController;
      c.value = const TextEditingValue(
        text: 'ab',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      );
      await t.pump();
      await _esc(t);
      expect(_mode(t), 'INSERT');
      expect(s.isEditing('n1'), isTrue);
    });

    testWidgets('setting off: plain field, Esc leaves edit mode as before', (
      t,
    ) async {
      final prefs = MemoryStorage();
      final s = await _open(t, k, prefs: prefs);
      s.setVimEditor(false);
      await t.pumpAndSettle();
      expect(_k('vim-mode'), findsNothing);
      expect(_k('edit-body'), findsOneWidget);
      await t.tap(_k('edit-body'));
      await t.pumpAndSettle();
      await t.enterText(_k('edit-body'), 'plain');
      await t.pumpAndSettle();
      expect(s.draftFor('n1')!.bodyController.text, 'plain');
      await _esc(t);
      // Dirty: the guard asks; discard leaves.
      await t.tap(_k('leave-discard'));
      await t.pumpAndSettle();
      expect(s.isEditing('n1'), isFalse);
    });

    testWidgets('setting is off by pref, on by default, persists', (t) async {
      final prefs = MemoryStorage();
      final s = await _open(t, k, prefs: prefs);
      expect(s.vimEditor, isTrue);
      s.setVimEditor(false);
      expect(prefs.read('davdart.vim.editor.v1'), 'false');
      s.setVimEditor(true);
      expect(prefs.read('davdart.vim.editor.v1'), isNull);
    });

    testWidgets('touch layout: plain field even with the setting on', (
      t,
    ) async {
      final s = await pumpTasksApp(
        t,
        notes: [Note(uid: 'n1', summary: 'Note one', description: 'body')],
      );
      s.select('n1');
      await t.pumpAndSettle();
      s.startEdit('n1');
      await t.pumpAndSettle();
      expect(s.vimEditor, isTrue);
      expect(_k('edit-body'), findsOneWidget);
      expect(_k('vim-mode'), findsNothing);
    });

    testWidgets('Settings checkbox flips the setting', (t) async {
      final s = await pumpTasksApp(t);
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      s.setSection(Section.settings);
      await t.pumpAndSettle();
      expect(_k('vim-editor'), findsOneWidget);
      await t.tap(_k('vim-editor'));
      await t.pumpAndSettle();
      expect(s.vimEditor, isFalse);
    });

    testWidgets('Settings checkbox is disabled on the touch layout', (t) async {
      final s = await pumpTasksApp(t);
      s.setSection(Section.settings);
      await t.pumpAndSettle();
      expect(find.textContaining('Needs a keyboard'), findsOneWidget);
      await t.tap(_k('vim-editor'));
      await t.pumpAndSettle();
      expect(s.vimEditor, isTrue);
      final h = t.ensureSemantics();
      await t.pumpAndSettle();
      final d = t.getSemantics(
        find.descendant(
          of: _k('vim-editor'),
          matching: find.text('Vim editing'),
        ),
      );
      expect(d.hint, contains('Needs a keyboard'));
      // ignore: deprecated_member_use
      expect(d.hasFlag(SemanticsFlag.hasEnabledState), isTrue);
      // ignore: deprecated_member_use
      expect(d.hasFlag(SemanticsFlag.isEnabled), isFalse);
      // ignore: deprecated_member_use
      expect(d.hasFlag(SemanticsFlag.isChecked), isFalse);
      h.dispose();
    });
  });

  // A task's and an event's description is the inline multiline field with
  // the same Vim layer (VimEditor), while the setting is on.
  group('vim field: task and event descriptions', () {
    final kinds =
        <(String, void Function(AppState, String), String Function(AppState))>[
          (
            'k1',
            (s, u) => s.startTaskEdit(u, focusBody: true),
            (s) => s.taskById('k1')!.description,
          ),
          (
            'e1',
            (s, u) => s.startEventEdit(u, focusBody: true),
            (s) => s.eventById('e1')!.description,
          ),
        ];

    Future<AppState> open(WidgetTester t, {MemoryStorage? prefs}) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      return pumpTasksApp(
        t,
        prefs: prefs,
        notes: [Note(uid: 'n1', summary: 'Note one')],
        tasks: [mkTask('k1', days: 0, description: 'hello world\nsecond')],
        events: [
          mkEvent('e1', days: 0, hour: 9, description: 'hello world\nsecond'),
        ],
      );
    }

    for (final (uid, start, read) in kinds) {
      testWidgets('$uid: opens in NORMAL, keys move and edit, no typing', (
        t,
      ) async {
        final s = await open(t);
        s.select(uid);
        await t.pumpAndSettle();
        start(s, uid);
        await t.pumpAndSettle();
        expect(t.widget<InlineText>(_k('edit-body')).multiline, isTrue);
        expect(_k('inline-text-editing'), findsOneWidget);
        expect(_mode(t), 'NORMAL');
        await _keys(t, 'qz');
        expect(_mode(t), 'NORMAL');
        await _keys(t, 'gg0xjdd');
        await t.pump(const Duration(milliseconds: 900));
        await t.pumpAndSettle();
        expect(read(s), 'ello world');
        expect(_k('inline-text-editing'), findsOneWidget);
      });

      testWidgets(
        '$uid: Esc INSERT to NORMAL, Esc in NORMAL commits and leaves',
        (t) async {
          final s = await open(t);
          s.select(uid);
          await t.pumpAndSettle();
          start(s, uid);
          await t.pumpAndSettle();
          await _keys(t, 'GA');
          expect(_mode(t), 'INSERT');
          await t.enterText(_k('edit-body'), 'hello world\nsecondX');
          await t.pump();
          await _esc(t);
          expect(_mode(t), 'NORMAL');
          expect(_k('inline-text-editing'), findsOneWidget);
          // Esc in NORMAL leaves the field and commits at once (no debounce).
          await _esc(t);
          expect(_k('inline-text-editing'), findsNothing);
          expect(_k('vim-mode'), findsNothing);
          expect(read(s), 'hello world\nsecondX');
        },
      );

      testWidgets('$uid: opening from the page is NORMAL, a click is INSERT', (
        t,
      ) async {
        final s = await open(t);
        s.select(uid);
        await t.pumpAndSettle();
        start(s, uid);
        await t.pumpAndSettle();
        await _esc(t);
        await _esc(t);
        expect(_k('inline-text-editing'), findsNothing);
        await t.pumpAndSettle();
        await t.tap(_k('${uid == 'k1' ? 'task' : 'event'}-description-tap'));
        await t.pumpAndSettle();
        expect(_mode(t), 'NORMAL');
        await t.tap(_k('edit-body'));
        await t.pumpAndSettle();
        expect(_mode(t), 'INSERT');
        await _esc(t);
        await _esc(t);
        expect(_k('inline-text-editing'), findsNothing);
      });

      testWidgets('$uid: :wq saves and leaves the field', (t) async {
        final s = await open(t);
        s.select(uid);
        await t.pumpAndSettle();
        start(s, uid);
        await t.pumpAndSettle();
        await _keys(t, 'xx:wq');
        await _enter(t);
        expect(_k('inline-text-editing'), findsNothing);
        expect(read(s), 'llo world\nsecond');
      });

      testWidgets('$uid: setting off, plain field, Esc reverts and leaves', (
        t,
      ) async {
        final prefs = MemoryStorage();
        final s = await open(t, prefs: prefs);
        s.setVimEditor(false);
        s.select(uid);
        await t.pumpAndSettle();
        start(s, uid);
        await t.pumpAndSettle();
        expect(_k('vim-mode'), findsNothing);
        await t.enterText(_k('edit-body'), 'typed');
        await t.pump();
        await _esc(t);
        expect(_k('inline-text-editing'), findsNothing);
        expect(read(s), 'hello world\nsecond');
      });
    }

    testWidgets('touch platform: plain field even with the setting on', (
      t,
    ) async {
      final s = await open(t);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await t.pumpAndSettle();
      s.select('k1');
      await t.pumpAndSettle();
      s.startTaskEdit('k1', focusBody: true);
      await t.pumpAndSettle();
      expect(_k('vim-mode'), findsNothing);
    });
  });

  group('vim field: help and palette', () {
    testWidgets('the help has a Vim editing group from the static table', (
      t,
    ) async {
      final s = await pumpTasksApp(t);
      final rows = helpRows(buildActions(s));
      final g = rows.where((r) => r.$1 == 'Vim editing').toList();
      expect(g, hasLength(1));
      expect(g.first.$2.any((r) => r.$1.contains(':wq')), isTrue);
    });

    testWidgets('a palette action toggles Vim editing', (t) async {
      final s = await pumpTasksApp(t);
      final a = buildActions(s).firstWhere((a) => a.id == 'setting.vim-editor');
      expect(a.title, 'Turn Vim editing off');
      s.setVimEditor(false);
      expect(
        buildActions(s).firstWhere((a) => a.id == 'setting.vim-editor').title,
        'Turn Vim editing on',
      );
    });
  });
}
