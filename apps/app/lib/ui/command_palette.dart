import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyEvent, KeyUpEvent, LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_action.dart';
import '../state/app_state.dart';
import '../state/palette_model.dart';
import '../state/palette_recents.dart';
import 'app_actions.dart';
import 'chips.dart';
import 'menu_row.dart';
import 'parts.dart';
import 'empty_state.dart';
import 'home_board.dart' show eventKindIcon, kindIcon;
import 'section_label.dart';
import 'task_parts.dart' show dueDayLabel;
import 'theme.dart';

/// Between the parts of a result's secondary text.
const paletteDetailSeparator = ' \u00b7 ';

bool get _apple =>
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.iOS;

/// Binds Ctrl+K and Cmd+K (the only shortcuts bound so far) to the command
/// palette for everything below it. The shell supplies the autofocused node
/// that makes the chord work before anything is clicked. The chord also works while a text field
/// has focus: no other key is taken from the field.
class PaletteShortcuts extends StatelessWidget {
  const PaletteShortcuts({super.key, required this.state, required this.child});
  final AppState state;
  final Widget child;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
          showCommandPalette(context, state),
      const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () =>
          showCommandPalette(context, state),
    },
    child: child,
  );
}

/// Navigators that have a palette open (a second chord does nothing).
final _open = Expando<bool>('palette open');

/// Whether the palette is the route on top of [context]'s Navigator.
bool paletteOpen(BuildContext context) => _open[Navigator.of(context)] == true;

/// The `openPalette` callback of an [ActionContext]: reopens the palette
/// (in the asked mode) from [context].
void Function({PaletteMode? mode}) paletteOpener(
  BuildContext context,
  AppState state,
) =>
    ({mode}) =>
        showCommandPalette(context, state, mode: mode ?? PaletteMode.scope);

/// Opens the palette over [context]'s Navigator, in [mode]. On close the focus
/// returns to what had it, then the chosen entry runs.
Future<void> showCommandPalette(
  BuildContext context,
  AppState state, {
  PaletteMode mode = PaletteMode.scope,
}) async {
  final nav = Navigator.of(context);
  if (_open[nav] == true) {
    // The palette chord again closes it.
    nav.pop();
    return;
  }
  // Never over a dialog or another route: its actions would run behind it.
  if (nav.canPop()) return;
  _open[nav] = true;
  final before = FocusManager.instance.primaryFocus;
  final recents = PaletteRecents(state.prefs);
  PaletteEntry? picked;
  try {
    picked = await showGeneralDialog<PaletteEntry>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close command palette',
      barrierColor: tokensOf(context).barrier,
      transitionDuration: Duration.zero,
      pageBuilder: (ctx, _, _) => CommandPalette(
        state: state,
        actions: buildActions(state),
        recents: recents.read(),
        mode: mode,
      ),
    );
  } finally {
    _open[nav] = false;
  }
  if (before != null && before.context != null && before.canRequestFocus) {
    before.requestFocus();
  }
  if (picked == null || !context.mounted) return;
  if (picked.id != null) recents.add(picked.id!);
  await picked.run(
    ActionContext(state, context, openPalette: paletteOpener(context, state)),
  );
}

/// The palette's content: a search field over a list of results.
class CommandPalette extends StatefulWidget {
  const CommandPalette({
    super.key,
    required this.state,
    required this.actions,
    this.recents = const [],
    this.mode = PaletteMode.scope,
  });
  final AppState state;
  final List<AppAction> actions;
  final List<String> recents;

  /// The mode it opens in.
  final PaletteMode mode;

  @override
  State<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<CommandPalette> {
  final _text = TextEditingController();
  final _scroll = ScrollController();
  var _index = 0;
  var _entries = <PaletteEntry>[];
  final _keys = <int, GlobalKey>{};
  late PaletteMode _mode = widget.mode;
  var _hits = <SpaceHit>[];
  var _searching = false;
  var _run = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _refresh() {
    _entries = paletteEntries(
      widget.state,
      widget.actions,
      _text.text,
      recents: widget.recents,
      apple: _apple,
      mode: _mode,
      hits: _hits,
    );
    _index = 0;
    _keys.clear();
    // New results start at the top with the cursor on the first one.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  /// The field's text before the latest change.
  var _before = '';

  /// Typing: a `/` or `>` typed as the first character of an empty field is a
  /// prefix, it picks the mode and leaves the field. A paste, an edit in the
  /// middle of text and an IME composition are plain text. The all-Spaces
  /// search runs after a pause in typing, and old hits go at once so they
  /// never pass for the new query's results.
  void _typed(String v) {
    final before = _before;
    _before = v;
    final composing = _text.value.composing;
    if (_mode != PaletteMode.projects &&
        before.isEmpty &&
        v.length == 1 &&
        !(composing.isValid && !composing.isCollapsed)) {
      final m = PaletteMode.forPrefix(v);
      if (m != null) {
        _text.clear();
        _before = '';
        _setMode(m);
        return;
      }
    }
    if (_mode == PaletteMode.all) _hits = [];
    setState(_refresh);
    _schedule();
  }

  void _setMode(PaletteMode m) {
    if (m == _mode) return;
    setState(() {
      _mode = m;
      _hits = [];
      _refresh();
    });
    _schedule();
  }

  /// Runs the all-Spaces search for the text after a short pause (the motion token `medium`; it loads the other Spaces, too heavy per keystroke).
  void _schedule() {
    _timer?.cancel();
    final q = _text.text.trim();
    _run++;
    if (_mode != PaletteMode.all || q.isEmpty) {
      if (_searching) setState(() => _searching = false);
      return;
    }
    if (!_searching) setState(() => _searching = true);
    final mine = _run;
    _timer = Timer(tokensOf(context).motion.medium, () async {
      final found = await widget.state.searchAllSpaces(q, allSpaces: true);
      if (!mounted || mine != _run) return; // a newer query is waiting
      setState(() {
        _hits = found;
        _searching = false;
        _refresh();
      });
    });
  }

  /// Moves the cursor by [by] rows and keeps it in view: the list scrolls the
  /// least it can, so the highlight travels down the window and the list only
  /// follows once it reaches an edge (see [revealCursorRow]).
  void _move(int by) {
    if (_entries.isEmpty) return;
    final next = (_index + by).clamp(0, _entries.length - 1);
    if (next == _index) return;
    setState(() => _index = next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final c = _keys[_index]?.currentContext;
      if (c != null) revealCursorRow(c, by);
    });
  }

  void _choose(int i) {
    if (i < 0 || i >= _entries.length) return;
    Navigator.of(context).pop(_entries[i]);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (widget.state.chords.idFor(e, HardwareKeyboard.instance) ==
        'palette.open') {
      Navigator.of(context).pop();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown) {
      _move(1);
    } else if (k == LogicalKeyboardKey.arrowUp) {
      _move(-1);
    } else if (k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter) {
      _choose(_index);
    } else if (k == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop();
    } else if (k == LogicalKeyboardKey.tab) {
      _setMode(_mode.next);
    } else if (k == LogicalKeyboardKey.backspace &&
        _text.text.isEmpty &&
        _mode != PaletteMode.scope) {
      // Backspace on an empty field drops the prefix, like deleting it.
      _setMode(PaletteMode.scope);
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final rows = <Widget>[];
    final now = DateTime.now();
    String? last;
    for (var i = 0; i < _entries.length; i++) {
      final e = _entries[i];
      if (e.group != last) {
        last = e.group;
        rows.add(
          Padding(
            padding: EdgeInsets.fromLTRB(
              t.space.menuGroupInset,
              t.space.menuGroupTop,
              t.space.menuGroupInset,
              t.space.menuGroupBottom,
            ),
            child: SectionLabel(e.group),
          ),
        );
      }
      rows.add(
        _Row(
          key: _keys.putIfAbsent(i, GlobalKey.new),
          entry: e,
          now: now,
          selected: i == _index,
          onHover: () {
            if (_index != i) setState(() => _index = i);
          },
          onTap: () => _choose(i),
        ),
      );
    }
    final narrow = narrowLayout(context);
    final empty = _emptyText();
    final results = _entries.isEmpty
        ? EmptyState(
            empty,
            key: const Key('palette-empty'),
            large: true,
            padding: EdgeInsets.all(t.space.menuEmptyPad),
          )
        : ListView(
            key: const Key('palette-list'),
            controller: _scroll,
            shrinkWrap: !narrow,
            padding: EdgeInsets.only(bottom: t.space.menuListBottom),
            children: rows,
          );
    final panel = DecoratedBox(
      key: const Key('palette'),
      decoration: BoxDecoration(
        color: t.panelSurface.fill,
        borderRadius: narrow ? null : BorderRadius.circular(t.radii.card),
        border: narrow
            ? null
            : Border.all(
                color: t.panelSurface.border,
                width: t.borders.hairline,
              ),
      ),
      child: Focus(
        onKeyEvent: _onKey,
        child: Column(
          mainAxisSize: narrow ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.all(t.space.menuRowPad),
              // Stretch inside an intrinsic height: the mode pill is as tall
              // as the input beside it.
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: t.space.inlineGap,
                  children: [
                    Expanded(
                      child: field(
                        key: const Key('palette-field'),
                        controller: _text,
                        autofocus: true,
                        hint: switch (_mode) {
                          PaletteMode.scope => 'Type a command or search',
                          PaletteMode.all => 'Search all Spaces',
                          PaletteMode.commands => 'Run a command',
                          PaletteMode.projects => 'Go to a project',
                        },
                        onChange: _typed,
                      ),
                    ),
                    FTappable(
                      key: const Key('palette-mode'),
                      semanticsLabel: 'Search mode: ${_mode.label}. Switch.',
                      onPress: () => _setMode(_mode.next),
                      child: TagChip(_mode.label, fieldCorners: true),
                    ),
                    if (narrow)
                      IconAction(
                        key: const Key('palette-close'),
                        tooltip: 'Close',
                        icon: FLucideIcons.x,
                        onPress: () => Navigator.of(context).pop(),
                      ),
                  ],
                ),
              ),
            ),
            if (narrow)
              Expanded(child: results)
            else
              Flexible(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    // Keyboard up: the list stays above it.
                    maxHeight:
                        (MediaQuery.sizeOf(context).height -
                            MediaQuery.viewInsetsOf(context).bottom) *
                        0.6,
                  ),
                  child: results,
                ),
              ),
            // The footer names keys a phone does not have.
            if (!narrow)
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: t.space.cardGap,
                  vertical: t.space.rowGap,
                ),
                child: Text(
                  _mode == PaletteMode.projects
                      ? 'Enter go to project, Esc close'
                      : '/ all Spaces, > commands, Tab switch mode',
                  key: const Key('palette-hint'),
                  style: t.type.captionStyle.copyWith(color: t.muted),
                ),
              ),
          ],
        ),
      ),
    );
    if (narrow) {
      // A phone: a full-screen sheet, the list above the keyboard.
      return SafeArea(
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: panel,
        ),
      );
    }
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            t.space.overlayInset,
            t.space.overlayTop,
            t.space.overlayInset,
            t.space.overlayInset,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: t.sizes.dialogWide),
            child: panel,
          ),
        ),
      ),
    );
  }

  String _emptyText() {
    final typed = _text.text.trim().isNotEmpty;
    if (_mode == PaletteMode.all) {
      if (!typed) return 'Type to search all Spaces';
      if (_searching) return 'Searching...';
    }
    return EmptyText.noMatches;
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.entry,
    required this.selected,
    required this.onHover,
    required this.onTap,
    required this.now,
  });
  final PaletteEntry entry;

  /// The clock the due day is read against.
  final DateTime now;
  final bool selected;
  final VoidCallback onHover, onTap;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final kind = entry.kind;
    final due = entry.due;
    // Secondary text: the Space of a cross-Space hit, the project, the due day.
    final detail = [
      ?entry.detail,
      ?entry.project,
      if (due != null) dueDayLabel(due, now),
    ].join(paletteDetailSeparator);
    return MouseRegion(
      onEnter: (_) => onHover(),
      child: FTappable(
        onPress: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: t.space.menuInset),
          child: MenuRow(
            key: Key('palette-row-${entry.id ?? entry.uid}'),
            kind: MenuRowKind.command,
            selected: selected,
            label: entry.title.isEmpty ? 'Untitled' : entry.title,
            labelColor: t.fg,
            leading: kind == null
                ? null
                : Padding(
                    padding: EdgeInsets.only(right: t.space.inlineGap),
                    child: Icon(
                      switch (kind) {
                        PaletteKind.note => kindIcon(false),
                        PaletteKind.task => kindIcon(true),
                        PaletteKind.event => eventKindIcon,
                      },
                      key: Key('palette-kind-${entry.uid}'),
                      size: t.icons.lg,
                      color: t.muted,
                    ),
                  ),
            detail: detail.isEmpty ? null : detail,
            detailKey: Key('palette-space-${entry.uid}'),
            // Key hints are for a keyboard; a phone has none.
            hint: narrowLayout(context) ? null : entry.hint,
          ),
        ),
      ),
    );
  }
}
