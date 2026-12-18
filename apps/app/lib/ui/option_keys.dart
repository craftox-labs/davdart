import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'theme.dart';

/// Carries the Vim-keys setting to popups (pickers, menus, sheets), which are
/// not always below the key handler: with it off only the arrows move through
/// options. Without a scope the letters are off.
class VimKeysScope extends InheritedWidget {
  const VimKeysScope({super.key, required this.vim, required super.child});
  final bool vim;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<VimKeysScope>()?.vim ?? false;

  @override
  bool updateShouldNotify(VimKeysScope old) => vim != old.vim;
}

/// True while a text field holds the focus: it keeps every letter, Space and
/// Enter.
bool typingInField() {
  final c = FocusManager.instance.primaryFocus?.context;
  if (c == null) return false;
  return c.widget is EditableText ||
      c.findAncestorWidgetOfExactType<EditableText>() != null;
}

/// True for a key press without a chord (Ctrl, Cmd, Alt) that is not a
/// release.
bool _plainPress(KeyEvent e) {
  if (e is KeyUpEvent) return false;
  final kb = HardwareKeyboard.instance;
  return !(kb.isControlPressed || kb.isMetaPressed || kb.isAltPressed);
}

/// True for a plain letter press: no chord, no Shift, no text field.
bool plainLetter(KeyEvent e) =>
    _plainPress(e) &&
    !HardwareKeyboard.instance.isShiftPressed &&
    !typingInField();

/// The step a key asks for through options: 1 (Down, `j`), -1 (Up, `k`), or
/// null. Down and Up always count (unless [arrows] is false, for popups whose
/// own widgets already take them), the letters only with [vim] and when no
/// text field holds the focus. Chords with Ctrl, Cmd or Alt are not steps.
int? optionStep(KeyEvent e, {required bool vim, bool arrows = true}) {
  if (!_plainPress(e)) return null;
  final k = e.logicalKey;
  if (arrows && k == LogicalKeyboardKey.arrowDown) return 1;
  if (arrows && k == LogicalKeyboardKey.arrowUp) return -1;
  if (!vim || !plainLetter(e)) return null;
  if (k == LogicalKeyboardKey.keyJ) return 1;
  if (k == LogicalKeyboardKey.keyK) return -1;
  return null;
}

/// A non-focusable, non-traversable [Focus] that only listens for keys of its
/// subtree.
Widget _keyListener(
  KeyEventResult Function(FocusNode node, KeyEvent e) onKey,
  Widget child,
) => Focus(
  canRequestFocus: false,
  skipTraversal: true,
  onKeyEvent: onKey,
  child: child,
);

/// Draws the keyboard cursor (the same look as a key-list row) over [child]
/// while [on].
class KeyCursor extends StatelessWidget {
  const KeyCursor({super.key, required this.on, required this.child});
  final bool on;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: on
        ? keyCursorDecoration(tokensOf(context))
        : const BoxDecoration(),
    child: child,
  );
}

/// The one keyboard mechanism of the option popups (pickers): a cursor over
/// [count] options that starts on [initial], moves with Down/Up (and `j`/`k`
/// when Vim keys are on), wraps at the ends, skips options that are not
/// [enabled], and picks with Enter or Space ([onSelect]). Esc is left to the
/// popover. Letters, Space and Enter stay with a text field that has the
/// focus, while Down and Up still move the cursor.
///
/// [builder] draws the options and marks the one at `cursor` (see
/// [KeyCursor]).
class OptionKeys extends StatefulWidget {
  const OptionKeys({
    super.key,
    required this.count,
    required this.builder,
    required this.onSelect,
    this.initial = -1,
    this.enabled,
    this.autofocus = true,
    this.startNone = false,
  });
  final int count;

  /// The cursor starts on no option (Enter then does nothing until an arrow
  /// key has moved it): the current value is not one of the options.
  final bool startNone;

  /// The option the cursor starts on (the current value); the first enabled
  /// one when negative or not enabled.
  final int initial;
  final bool Function(int index)? enabled;
  final void Function(int index) onSelect;
  final Widget Function(BuildContext context, int cursor) builder;

  /// Takes the focus when it shows, so the keys work at once.
  final bool autofocus;

  @override
  State<OptionKeys> createState() => _OptionKeysState();
}

class _OptionKeysState extends State<OptionKeys> {
  late int _cursor = _start();
  final _node = FocusNode(debugLabel: 'OptionKeys');

  bool _ok(int i) =>
      i >= 0 && i < widget.count && (widget.enabled?.call(i) ?? true);

  int _start() {
    if (widget.startNone) return -1;
    if (_ok(widget.initial)) return widget.initial;
    for (var i = 0; i < widget.count; i++) {
      if (_ok(i)) return i;
    }
    return -1;
  }

  @override
  void didUpdateWidget(OptionKeys old) {
    super.didUpdateWidget(old);
    // The options changed (a search narrowed them): start over.
    if (old.count != widget.count) _cursor = _start();
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  void _move(int step) {
    if (widget.count == 0) return;
    var i = _cursor;
    for (var n = 0; n < widget.count; n++) {
      i = (i + step) % widget.count;
      if (i < 0) i += widget.count;
      if (_ok(i)) {
        setState(() => _cursor = i);
        return;
      }
    }
  }

  KeyEventResult _key(FocusNode node, KeyEvent e) {
    final step = optionStep(e, vim: VimKeysScope.of(context));
    if (step != null) {
      _move(step);
      return KeyEventResult.handled;
    }
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final pick =
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter ||
        k == LogicalKeyboardKey.space;
    // A focused control (a row reached with Tab) or a text field owns them.
    if (pick && _node.hasPrimaryFocus && !typingInField() && _ok(_cursor)) {
      if (e is KeyDownEvent) widget.onSelect(_cursor);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _node,
    autofocus: widget.autofocus,
    onKeyEvent: _key,
    child: widget.builder(context, _cursor),
  );
}

/// `j`/`k` (Vim keys on) and Down/Up move the focus between the focusable
/// controls below, wrapping at the ends: for popups made of forui items
/// (menus, which already move with the arrows) and for the segmented
/// switcher, where Enter and Space then press the focused one.
///
/// With [scoped] the controls are those of the focused node's own scope (a
/// menu's popup, which shows outside this widget's subtree); [active] says
/// whether the popup is open, so keys of whatever sits under it are not
/// taken.
class FocusKeys extends StatelessWidget {
  const FocusKeys({
    super.key,
    required this.child,
    this.scoped = false,
    this.active,
    this.arrows = true,
  });
  final Widget child;
  final bool scoped;

  /// False for forui menus, which move with Up and Down themselves: only
  /// `j`/`k` are taken, so the arrows count once.
  final bool arrows;
  final bool Function()? active;

  KeyEventResult _key(BuildContext context, FocusNode node, KeyEvent e) {
    final step = optionStep(e, vim: VimKeysScope.of(context), arrows: arrows);
    if (step == null) return KeyEventResult.ignored;
    if (active != null && !active!()) return KeyEventResult.ignored;
    final primary = FocusManager.instance.primaryFocus;
    final FocusNode root = scoped ? (primary?.enclosingScope ?? node) : node;
    final items = ReadingOrderTraversalPolicy()
        .sortDescendants(
          root.traversalDescendants.where(
            (n) =>
                n is! FocusScopeNode && (!scoped || n.enclosingScope == root),
          ),
          root,
        )
        .toList();
    if (items.isEmpty) return KeyEventResult.ignored;
    final at = items.indexWhere((n) => n.hasFocus);
    final next = at < 0
        ? (step > 0 ? 0 : items.length - 1)
        : (at + step) % items.length;
    items[math.max(next, 0)].requestFocus();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) =>
      _keyListener((node, e) => _key(context, node, e), child);
}

/// An [FPopoverMenu] whose open popup also moves with `j`/`k` (Vim keys on),
/// like the arrows: it owns the controller so [FocusKeys] knows when the popup
/// is open.
class KeyPopoverMenu extends StatefulWidget {
  const KeyPopoverMenu({
    super.key,
    required this.menuBuilder,
    required this.builder,
    this.menuAnchor = Alignment.topCenter,
    this.childAnchor = Alignment.bottomCenter,
  });
  final Alignment menuAnchor;
  final Alignment childAnchor;
  final List<FItemGroupMixin> Function(
    BuildContext context,
    FPopoverController controller,
    List<FItemGroupMixin>? menu,
  )
  menuBuilder;
  final Widget Function(
    BuildContext context,
    FPopoverController controller,
    Widget? child,
  )
  builder;

  @override
  State<KeyPopoverMenu> createState() => _KeyPopoverMenuState();
}

class _KeyPopoverMenuState extends State<KeyPopoverMenu>
    with SingleTickerProviderStateMixin {
  late final FPopoverController _controller = FPopoverController(vsync: this);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FocusKeys(
    scoped: true,
    arrows: false,
    active: () => _controller.status.isForwardOrCompleted,
    child: FPopoverMenu(
      control: FPopoverControl.managed(controller: _controller),
      // A phone's outside tap closes the menu and stops there: a barrier
      // (no blur) takes it, so it never reaches the row beneath.
      style: narrowLayout(context)
          ? FPopoverMenuStyleDelta.delta(
              barrierFilter: () =>
                  (_, _) => ImageFilter.blur(),
            )
          : const .context(),
      menuAnchor: widget.menuAnchor,
      childAnchor: widget.childAnchor,
      menuBuilder: widget.menuBuilder,
      builder: widget.builder,
    ),
  );
}

/// Vim keys for a grid that already moves its focus with the arrows (the
/// calendar): with Vim keys on, `h`/`l` step a cell left and right, `k`/`j`
/// up and down (a week in a calendar). Without them, or in a text field, the
/// keys pass.
class GridKeys extends StatelessWidget {
  const GridKeys({super.key, required this.child});
  final Widget child;

  KeyEventResult _key(BuildContext context, FocusNode node, KeyEvent e) {
    if (!VimKeysScope.of(context)) return KeyEventResult.ignored;
    final step = optionStep(e, vim: true, arrows: false);
    final k = e.logicalKey;
    final TraversalDirection? dir = step != null
        ? (step > 0 ? TraversalDirection.down : TraversalDirection.up)
        : k == LogicalKeyboardKey.keyH && plainLetter(e)
        ? TraversalDirection.left
        : k == LogicalKeyboardKey.keyL && plainLetter(e)
        ? TraversalDirection.right
        : null;
    final from = FocusManager.instance.primaryFocus;
    if (dir == null || from?.context == null) return KeyEventResult.ignored;
    if (e is KeyUpEvent) return KeyEventResult.handled;
    final done = Actions.maybeInvoke(
      from!.context!,
      DirectionalFocusIntent(dir),
    );
    // Nothing to move (no action, or the edge of the grid): the letter passes.
    final moved = done != null && FocusManager.instance.primaryFocus != from;
    return moved ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) =>
      _keyListener((node, e) => _key(context, node, e), child);
}
