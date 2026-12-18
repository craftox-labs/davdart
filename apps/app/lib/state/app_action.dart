import 'dart:async';

import 'package:flutter/widgets.dart';

import 'app_state.dart';
import 'key_bindings.dart' show isBareKeyLabel, isVimLabel;
import 'vim_editor/vim_keys.dart';

/// What the palette searches or lists. A plain query is [scope] (the open
/// Space); a leading `/` is [all] Spaces and `>` is [commands] only. [projects]
/// is the project picker (`g p`), not part of the Tab cycle. Later prefixes
/// (`#` project, `@` person or agent) add a mode here.
enum PaletteMode {
  scope('Space', ''),
  all('All Spaces', '/'),
  commands('Commands', '>'),
  projects('Projects', '');

  const PaletteMode(this.label, this.prefix);
  final String label;
  final String prefix;

  /// The modes Tab steps through, in order.
  static const cycle = [scope, all, commands];

  /// The mode a typed first character selects, or null.
  static PaletteMode? forPrefix(String ch) {
    for (final m in cycle) {
      if (m.prefix.isNotEmpty && m.prefix == ch) return m;
    }
    return null;
  }

  /// The next mode on Tab (the picker leaves to [scope]).
  PaletteMode get next {
    final i = cycle.indexOf(this);
    return i < 0 ? scope : cycle[(i + 1) % cycle.length];
  }
}

/// What an action runs with: the app state, plus a [context] below the
/// Navigator for the actions that open a dialog. [openPalette] reopens the
/// command palette (set by the UI that hosts it).
class ActionContext {
  const ActionContext(this.state, this.context, {this.openPalette});
  final AppState state;
  final BuildContext context;
  final void Function({PaletteMode? mode})? openPalette;
}

/// One thing the user can do, by name: the unit the command palette lists
/// and a later key map binds. Actions hold no logic of their own: [run] calls
/// the same [AppState] methods and dialogs the menus and buttons use.
///
/// The list is rebuilt from the state each time it is needed (see
/// `buildActions`), so [title] and [enabled] may read the state freely.
class AppAction {
  const AppAction({
    required this.id,
    required this.title,
    required this.group,
    required this.enabled,
    required this.run,
    this.keywords = const [],
    this.shortcuts = const [],
    this.listed = true,
    this.chords = const [],
    this.destructive = false,
  });

  /// Stable, dotted id (`go.tasks`, `item.delete`); persisted in recents and
  /// the key a phase-2 key map refers to. Never rename one.
  final String id;
  final String title;

  /// The palette's heading and what a help list groups by (Go to, Create...).
  final String group;

  /// Extra words the palette also matches (not shown).
  final List<String> keywords;

  /// Display labels of the keys bound to this action, `Ctrl+K`, `Cmd+K`.
  /// Labels only: binding happens where the action is wired.
  final List<String> shortcuts;

  /// Labels of the global chords (they work while typing) for the active
  /// platform: `Alt+J`, `Ctrl+Shift+J`. Set by `buildActions` from the
  /// chord keymap.
  final List<String> chords;

  /// A copy with [chords] set.
  AppAction withChords(List<String> chords) => AppAction(
    id: id,
    title: title,
    group: group,
    enabled: enabled,
    run: run,
    keywords: keywords,
    shortcuts: shortcuts,
    listed: listed,
    chords: chords,
    destructive: destructive,
  );

  /// Deletes or discards something: the palette lists it last in its section.
  final bool destructive;

  /// False for key-only actions (cursor moves) the palette does not list.
  final bool listed;

  /// Whether the action applies now. Disabled actions are not listed.
  final bool Function(AppState state) enabled;

  final FutureOr<void> Function(ActionContext c) run;

  /// What the help dialog calls it.
  String get helpTitle => title;

  /// The label to show beside the title: the Cmd one on Apple platforms,
  /// else the first other one. Where there is no modifier shortcut it is the
  /// first key the help lists (a bare key that works: Vim keys count only
  /// while [vim] is on), else the global chord. With Vim off no branch names
  /// a key that no longer has a binding.
  String? shortcutHint({required bool apple, bool vim = true}) {
    final shown = [
      for (final s in shortcuts)
        if (vim || !isVimLabel(s)) s,
    ];
    String? chord() => chords.isEmpty
        ? null
        : apple
        ? chords.first.replaceAll('Cmd+', '⌘')
        : chords.first;
    if (!shown.any((s) => s.contains('+'))) {
      return shown.where(isBareKeyLabel).firstOrNull ?? chord();
    }
    for (final s in shown) {
      if (s.startsWith('Cmd') == apple) {
        return apple ? s.replaceFirst('Cmd+', '⌘') : s;
      }
    }
    return shown.first;
  }
}

/// Shortcuts bound outside the registry (not actions), for the help dialog:
/// the key chips (one each) and what they do.
const knownShortcuts = <(List<String>, String)>[
  (['Ctrl+S', 'Cmd+S'], 'Save the open edit'),
  (['Up', 'Down', 'Enter', 'Esc'], 'Palette: move, run and close'),
  (['Tab'], 'Palette: switch mode (Space, all Spaces, commands)'),
  (['/', '>'], 'Palette: a first / searches all Spaces, > lists commands'),
];

/// Keys of an open edit that live in the editors, for the Edit group of the
/// help dialog (Ctrl/Cmd+Enter is a registry action).
const editShortcuts = <(String, String)>[
  (
    'Esc',
    'Leave edit mode (asks first if unsaved); in the Vim editor: leave Insert',
  ),
];

/// The help dialog's groups, in reading order: the first column holds App,
/// Navigation and Panes, the second Open, Go to and Edit, the third the Vim
/// editing table (see [helpColumnOf]). An action sits in the group named by
/// [helpGroupOf] its own group.
const helpGroups = [
  'App',
  'Navigation',
  'Panes',
  'Open',
  'Go to',
  'Edit',
  vimHelpGroup,
];

/// The column (0 to 2) a help group takes in the three-column layout.
int helpColumnOf(String group) => switch (group) {
  'App' || 'Navigation' || 'Panes' => 0,
  'Open' || 'Go to' || 'Edit' => 1,
  _ => 2,
};

String helpGroupOf(String group) => switch (group) {
  'Navigation' || 'Open' || 'Edit' || 'Go to' || 'Panes' => group,
  'Tabs' => 'Panes',
  'Selected item' || 'Create' => 'Edit',
  _ => 'App',
};

/// The help dialog's rows, from the registry (the single source of truth):
/// per group, `(keys, what)` for every action that has shortcuts. An action's
/// global chords (they also work while typing) are extra keys on its own row,
/// next to the single-key command they duplicate; one with no such twin gets
/// a row in its group. Chords of `edit.leave` join the Esc row of Edit.
List<(String, List<(String, String)>)> helpRows(List<AppAction> actions) {
  final by = <String, List<(String, String)>>{
    for (final g in helpGroups) g: [],
  };
  var leaveChords = const <String>[];
  for (final a in actions) {
    if (a.id == 'edit.leave') {
      leaveChords = a.chords;
      continue;
    }
    final keys = [
      ...a.shortcuts,
      ...a.chords.where((c) => !a.shortcuts.contains(c)),
    ];
    if (keys.isEmpty) continue;
    by[helpGroupOf(a.group)]!.add((keys.join(' / '), a.helpTitle));
  }
  for (final (keys, what) in editShortcuts) {
    by['Edit']!.add((
      keys == 'Esc' ? ['Esc', ...leaveChords].join(' / ') : keys,
      what,
    ));
  }
  by['App']!.addAll([
    for (final (keys, what) in knownShortcuts) (keys.join(' / '), what),
  ]);
  by[vimHelpGroup]!.addAll(vimHelpRows);
  return [
    for (final g in helpGroups)
      if (by[g]!.isNotEmpty) (g, by[g]!),
  ];
}
