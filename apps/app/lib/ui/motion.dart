import 'package:flutter/widgets.dart';

import '../theme/tokens.dart';
import 'theme.dart';

/// The motion kit: the only place durations and curves are applied. Values
/// come from [MotionTokens]; every wrapper here runs at zero duration under
/// reduced motion ([MediaQuery.disableAnimations]) and when [Motion.off] is
/// set. Animate opacity, offset and size of small widgets only; never wrap a
/// whole page, and never delay input or focus (all wrappers pass pointer and
/// focus straight through).
class Motion {
  const Motion._();

  /// Global off switch. Tests set it once (test/flutter_test_config.dart) so
  /// pumpAndSettle is instant and deterministic; a test that measures motion
  /// clears it.
  static bool off = false;

  /// Lists longer than this keep their lazy ListView and no row or fold
  /// animation (an eager column of that many rows would cost more than the
  /// motion is worth): see [motionRowList] and the notes tree.
  static const maxRows = 60;

  /// More folders than this changing at once (collapse or expand all) skip
  /// the fold animation.
  static const maxFolds = 8;
}

/// True when motion is off for [context]: reduced motion or [Motion.off].
bool motionOff(BuildContext context) =>
    Motion.off || MediaQuery.disableAnimationsOf(context);

/// [d], or [Duration.zero] when motion is off.
Duration motionDuration(BuildContext context, Duration d) =>
    motionOff(context) ? Duration.zero : d;

/// Animated fill, border and radius of a small box (hover, selection).
/// A plain [DecoratedBox] that eases between decorations in [MotionTokens.fast].
class MotionFill extends StatelessWidget {
  const MotionFill({
    super.key,
    required this.decoration,
    required this.child,
    this.slow = false,
    this.width,
    this.height,
    this.alignment,
  });

  final BoxDecoration decoration;
  final Widget child;

  /// Optional box size and child alignment (a round day number).
  final double? width, height;
  final AlignmentGeometry? alignment;

  /// Use the medium duration (tabs, panels) instead of fast.
  final bool slow;

  @override
  Widget build(BuildContext context) {
    final m = tokensOf(context).motion;
    return AnimatedContainer(
      duration: motionDuration(context, slow ? m.medium : m.fast),
      curve: m.curve,
      width: width,
      height: height,
      alignment: alignment,
      decoration: decoration,
      child: child,
    );
  }
}

/// Fades [child] to [opacity] in [MotionTokens.fast].
class MotionOpacity extends StatelessWidget {
  const MotionOpacity({super.key, required this.opacity, required this.child});
  final double opacity;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final m = tokensOf(context).motion;
    return AnimatedOpacity(
      opacity: opacity,
      duration: motionDuration(context, m.fast),
      curve: m.curve,
      child: child,
    );
  }
}

/// Fade plus size for something inserted or removed: [visible] grows and fades
/// the child in, then out again, and drops it from the tree once hidden.
/// [appear] also animates the first build (a list row that was just added);
/// without it the first build is simply there.
///
/// At rest this is the bare child (no controller, ticker, clip or size
/// wrapper, so focus rings and shadows are never cut); the controller and the
/// clip exist only while a change runs. The child keeps its state across the
/// switch (a GlobalKey), and is not hit-testable, focusable or announced while
/// it leaves.
class FadeSize extends StatefulWidget {
  const FadeSize({
    super.key,
    required this.child,
    this.visible = true,
    this.appear = true,
    this.axis = Axis.vertical,
    this.onGone,
    this.animate = true,
  });

  final Widget child;
  final bool visible;
  final bool appear;
  final Axis axis;

  /// Called once the leave animation has finished and the child is dropped
  /// (never when motion is off: nothing animates then).
  final VoidCallback? onGone;

  /// False: a change of [visible] is applied at once (a bulk change).
  final bool animate;

  @override
  State<FadeSize> createState() => _FadeSizeState();
}

class _FadeSizeState extends State<FadeSize> with TickerProviderStateMixin {
  final GlobalKey _slot = GlobalKey();
  AnimationController? _c;
  bool _init = false;

  /// A run reversed midway uses one curve both ways (the exit curve would
  /// make the value jump at the turn).
  bool _turned = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_init) return;
    _init = true;
    if (widget.visible && widget.appear && !motionOff(context)) _run(true);
  }

  @override
  void didUpdateWidget(FadeSize old) {
    super.didUpdateWidget(old);
    if (widget.visible == old.visible) return;
    if (!widget.animate || motionOff(context)) {
      final leaving = _c != null && !widget.visible;
      _c?.dispose();
      _c = null;
      // A row leaving when motion turns off still reports gone, or its ghost
      // would stay and hold its group open.
      if (leaving) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onGone?.call();
        });
      }
      return;
    }
    // A change mid-run resumes from where the animation is, no jump.
    final c = _c;
    if (c == null) {
      _run(widget.visible);
    } else if (widget.visible) {
      if (!_turned && c.status == AnimationStatus.reverse) {
        // Pick the value whose entry-curve output equals what the exit curve
        // shows now, so the turn does not jump.
        final m = tokensOf(context).motion;
        final shown = m.exitCurve.transform(c.value);
        var lo = 0.0, hi = 1.0;
        for (var i = 0; i < 14; i++) {
          final mid = (lo + hi) / 2;
          if (m.curve.transform(mid) < shown) {
            lo = mid;
          } else {
            hi = mid;
          }
        }
        c.value = (lo + hi) / 2;
      }
      _turned = true;
      c.forward();
    } else {
      _turned = true;
      c.reverse();
    }
  }

  void _run(bool show) {
    final c = AnimationController(
      vsync: this,
      duration: tokensOf(context).motion.medium,
      value: show ? 0 : 1,
    );
    _c = c;
    _turned = false;
    c.addStatusListener((st) {
      if (st.isCompleted || st.isDismissed) {
        if (identical(_c, c)) {
          _c = null;
          // Not inside the controller's own notification.
          WidgetsBinding.instance.addPostFrameCallback((_) => c.dispose());
          if (mounted) {
            setState(() {});
            if (!widget.visible) widget.onGone?.call();
          }
        }
      }
    });
    if (show) {
      c.forward();
    } else {
      c.reverse();
    }
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inner = KeyedSubtree(key: _slot, child: widget.child);
    final c = _c;
    if (c == null) {
      return widget.visible ? inner : const SizedBox.shrink();
    }
    final m = tokensOf(context).motion;
    final a = CurvedAnimation(
      parent: c,
      curve: m.curve,
      reverseCurve: _turned ? m.curve : m.exitCurve,
    );
    final leaving = !widget.visible;
    return IgnorePointer(
      ignoring: leaving,
      child: ExcludeFocus(
        excluding: leaving,
        child: ExcludeSemantics(
          excluding: leaving,
          child: SizeTransition(
            sizeFactor: a,
            axis: widget.axis,
            alignment: AlignmentDirectional.topStart,
            child: FadeTransition(opacity: a, child: inner),
          ),
        ),
      ),
    );
  }
}

/// Slide plus fade in on first build (toast, sheet, popover content): travels
/// [MotionTokens.slideOffset] of its own size from [from] while fading in.
class SlideFade extends StatefulWidget {
  const SlideFade({
    super.key,
    required this.child,
    this.from = AxisDirection.down,
  });

  final Widget child;

  /// The side it arrives from.
  final AxisDirection from;

  @override
  State<SlideFade> createState() => _SlideFadeState();
}

class _SlideFadeState extends State<SlideFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this);
  bool _init = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final m = tokensOf(context).motion;
    _c.duration = motionDuration(context, m.medium);
    if (!_init) {
      _init = true;
      if (motionOff(context)) {
        _c.value = 1;
      } else {
        _c.forward();
      }
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = tokensOf(context).motion;
    final k = m.slideOffset;
    final begin = switch (widget.from) {
      AxisDirection.down => Offset(0, k),
      AxisDirection.up => Offset(0, -k),
      AxisDirection.left => Offset(-k, 0),
      AxisDirection.right => Offset(k, 0),
    };
    final a = CurvedAnimation(parent: _c, curve: m.curve);
    return SlideTransition(
      position: Tween(begin: begin, end: Offset.zero).animate(a),
      child: FadeTransition(opacity: a, child: widget.child),
    );
  }
}

/// Tells the rows of a list which of them were really inserted, so only those
/// animate in ([InsertItem]). Never on first mount, and not when the list
/// changed wholesale: a row is fresh only when the previous id set was
/// non-empty and shares at least one id with the new one (so a Space switch
/// or a first load is not an insert), there are at most [maxFresh] new ids (a
/// filter or search change brings many), and [enabled] is true (pass false
/// while data is loading). [ids] are the ids of every row the list shows now.
///
/// It also says which rows really left ([MotionRows] keeps those as a leaving
/// ghost): the same guard, with at most [maxFresh] ids gone, and a list that
/// emptied only counts when a single row left it.
class InsertScope extends StatefulWidget {
  const InsertScope({
    super.key,
    required this.ids,
    required this.child,
    this.enabled = true,
  });

  /// Most new rows that still count as an insert.
  static const maxFresh = 5;

  final Iterable<String> ids;
  final Widget child;
  final bool enabled;

  @override
  State<InsertScope> createState() => _InsertScopeState();
}

class _InsertScopeState extends State<InsertScope> {
  late Set<String> _known;
  Set<String> _fresh = const {};
  Set<String> _gone = const {};

  @override
  void initState() {
    super.initState();
    _known = widget.ids.toSet();
  }

  @override
  void didUpdateWidget(InsertScope old) {
    super.didUpdateWidget(old);
    final now = widget.ids.toSet();
    final added = now.difference(_known);
    final overlap = now.length - added.length;
    _fresh =
        widget.enabled &&
            _known.isNotEmpty &&
            overlap > 0 &&
            added.length <= InsertScope.maxFresh
        ? added
        : const {};
    final gone = _known.difference(now);
    _gone =
        widget.enabled &&
            _known.isNotEmpty &&
            gone.isNotEmpty &&
            gone.length <= InsertScope.maxFresh &&
            (overlap > 0 || (now.isEmpty && gone.length == 1))
        ? gone
        : const {};
    _known = now;
  }

  @override
  Widget build(BuildContext context) =>
      _Fresh(fresh: _fresh, gone: _gone, child: widget.child);
}

class _Fresh extends InheritedWidget {
  const _Fresh({required this.fresh, required this.gone, required super.child});
  final Set<String> fresh, gone;

  @override
  bool updateShouldNotify(_Fresh old) => false;
}

/// One row of a list under an [InsertScope]: grows and fades in when [id] was
/// just inserted, otherwise is simply there. Put the row's own key inside,
/// and a `ValueKey` of the id on this wrapper.
class InsertItem extends StatelessWidget {
  const InsertItem({
    super.key,
    required this.id,
    required this.child,
    this.visible = true,
    this.onGone,
  });

  final String id;
  final Widget child;

  /// False for a row that is leaving ([MotionRows]); [onGone] fires when its
  /// fade and collapse are over.
  final bool visible;
  final VoidCallback? onGone;

  @override
  Widget build(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<_Fresh>();
    return FadeSize(
      visible: visible,
      appear: scope?.fresh.contains(id) ?? false,
      onGone: onGone,
      child: child,
    );
  }
}

/// One row for [MotionRows]: the scope [id], the wrapper's [key] and content.
class MotionRow {
  const MotionRow(this.id, this.key, this.child);
  final String id;
  final Key key;
  final Widget child;
}

/// The children for a lazy list ([ListView] children, spread in): a
/// [MotionRows] column up to [Motion.maxRows] rows, and above that plain
/// [InsertItem]s, so a long list stays lazy and has no removal animation.
List<Widget> motionRowList(List<MotionRow> rows, {VoidCallback? onIdle}) =>
    rows.length > Motion.maxRows
    ? [for (final r in rows) InsertItem(key: r.key, id: r.id, child: r.child)]
    : [MotionRows(rows: rows, onIdle: onIdle)];

/// The rows of a list under an [InsertScope], as a column of [InsertItem]s
/// that also animates removal: a row the scope reports as really gone stays as
/// a ghost (its last content, not hit-testable, focusable or announced) while
/// it fades and collapses ([FadeSize] reverse), then drops out. Everything
/// else (Space switch, filter or search change, loading, motion off) removes
/// rows at once. The ghost holds no data: keep key navigation and counts on
/// the real rows.
class MotionRows extends StatefulWidget {
  const MotionRows({super.key, required this.rows, this.onIdle});
  final List<MotionRow> rows;

  /// Called after a frame in which [rows] is empty and no ghost is left (a
  /// group that waited for its last row to leave can go now).
  final VoidCallback? onIdle;

  @override
  State<MotionRows> createState() => _MotionRowsState();
}

class _MotionRowsState extends State<MotionRows> {
  List<String> _order = const [];
  final Map<String, MotionRow> _last = {};
  final Set<String> _ghosts = {};

  void _drop(String id) {
    if (!mounted || !_ghosts.remove(id)) return;
    setState(() {
      _order = [
        for (final o in _order)
          if (o != id) o,
      ];
      _last.remove(id);
    });
  }

  void _sync(BuildContext context) {
    final live = [for (final r in widget.rows) r.id];
    final liveSet = live.toSet();
    final scope = context.getInheritedWidgetOfExactType<_Fresh>();
    final off = motionOff(context);
    _ghosts.removeWhere(liveSet.contains);
    final ghosts = <String>{..._ghosts};
    for (final id in _order) {
      if (liveSet.contains(id) || _ghosts.contains(id)) continue;
      if (!off && (scope?.gone.contains(id) ?? false)) ghosts.add(id);
    }
    for (final r in widget.rows) {
      _last[r.id] = r;
    }
    // Ghosts keep their place after the live row that preceded them.
    final after = <String?, List<String>>{};
    String? anchor;
    for (final id in _order) {
      if (ghosts.contains(id)) {
        (after[anchor] ??= []).add(id);
      } else if (liveSet.contains(id)) {
        anchor = id;
      }
    }
    final merged = <String>[...?after[null]];
    for (final id in live) {
      merged.add(id);
      final g = after[id];
      if (g != null) merged.addAll(g);
    }
    final mergedSet = merged.toSet();
    _last.removeWhere((id, _) => !mergedSet.contains(id));
    _ghosts
      ..clear()
      ..addAll(ghosts);
    _order = merged;
  }

  @override
  Widget build(BuildContext context) {
    _sync(context);
    if (widget.onIdle != null && widget.rows.isEmpty && _ghosts.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.rows.isEmpty && _ghosts.isEmpty) {
          widget.onIdle!();
        }
      });
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final id in _order)
          InsertItem(
            key: _last[id]!.key,
            id: id,
            visible: !_ghosts.contains(id),
            onGone: _ghosts.contains(id) ? () => _drop(id) : null,
            child: _last[id]!.child,
          ),
      ],
    );
  }
}

/// A light fade-in of [child] on first build, for a page-level switch (a
/// section's panel). Only opacity moves: the child is laid out, hit-tested and
/// focusable from the first frame, so input and key navigation are never
/// delayed. Give it a key per page so a switch remounts it and fades again.
class FadeIn extends StatefulWidget {
  const FadeIn({super.key, required this.child});
  final Widget child;

  @override
  State<FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<FadeIn> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this);
  bool _init = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_init) return;
    _init = true;
    final m = tokensOf(context).motion;
    _c.duration = motionDuration(context, m.slow);
    if (motionOff(context)) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: CurvedAnimation(parent: _c, curve: tokensOf(context).motion.curve),
    child: widget.child,
  );
}
