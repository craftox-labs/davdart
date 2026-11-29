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
class FadeSize extends StatefulWidget {
  const FadeSize({
    super.key,
    required this.child,
    this.visible = true,
    this.appear = true,
    this.axis = Axis.vertical,
  });

  final Widget child;
  final bool visible;
  final bool appear;
  final Axis axis;

  @override
  State<FadeSize> createState() => _FadeSizeState();
}

class _FadeSizeState extends State<FadeSize>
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
      if (!widget.visible) {
        _c.value = 0;
      } else if (widget.appear && !motionOff(context)) {
        _c.forward();
      } else {
        _c.value = 1;
      }
    }
  }

  @override
  void didUpdateWidget(FadeSize old) {
    super.didUpdateWidget(old);
    if (widget.visible == old.visible) return;
    if (motionOff(context)) {
      _c.value = widget.visible ? 1 : 0;
    } else if (widget.visible) {
      _c.forward();
    } else {
      _c.reverse();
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
    final enter = CurvedAnimation(
      parent: _c,
      curve: m.curve,
      reverseCurve: m.exitCurve,
    );
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) => _c.isDismissed
          ? const SizedBox.shrink()
          : SizeTransition(
              sizeFactor: enter,
              axis: widget.axis,
              alignment: AlignmentDirectional.topStart,
              child: FadeTransition(opacity: enter, child: child),
            ),
      child: widget.child,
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

/// A short accent tint behind [child] that fades out, to show where an opened
/// item landed. Plays once on first build when [active] (and again whenever
/// [trigger] changes while active); under reduced motion it never shows.
class ArrivalHighlight extends StatefulWidget {
  const ArrivalHighlight({
    super.key,
    required this.child,
    this.active = true,
    this.trigger,
    this.radius,
  });

  final Widget child;
  final bool active;

  /// Replays the highlight when it changes.
  final Object? trigger;

  /// Corner radius of the tint; defaults to [RadiusTokens.small].
  final double? radius;

  @override
  State<ArrivalHighlight> createState() => _ArrivalHighlightState();
}

class _ArrivalHighlightState extends State<ArrivalHighlight>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this);
  bool _init = false;

  void _play() {
    if (!widget.active || motionOff(context)) return;
    _c.duration = tokensOf(context).motion.highlight;
    _c.forward(from: 0);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_init) {
      _init = true;
      _c.value = 1;
      _play();
    }
  }

  @override
  void didUpdateWidget(ArrivalHighlight old) {
    super.didUpdateWidget(old);
    if (widget.trigger != old.trigger || (widget.active && !old.active)) {
      _play();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final fade = CurvedAnimation(parent: _c, curve: t.motion.exitCurve);
    // The child is cached behind a repaint boundary; only the thin tint layer
    // above it repaints while it fades, and it takes no pointer or focus.
    return Stack(
      fit: StackFit.passthrough,
      children: [
        RepaintBoundary(child: widget.child),
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedBuilder(
              animation: fade,
              builder: (context, _) => DecoratedBox(
                decoration: BoxDecoration(
                  color: t.accent.withValues(
                    alpha: (1 - fade.value) * t.motion.highlightAlpha,
                  ),
                  borderRadius: BorderRadius.circular(
                    widget.radius ?? t.radii.small,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Tells the rows of a list which of them were inserted since the last build,
/// so only those animate in ([InsertItem]); rows that were there at the start,
/// or scroll into view later, appear plainly. [ids] are the ids of every row
/// the list shows now.
class InsertScope extends StatefulWidget {
  const InsertScope({super.key, required this.ids, required this.child});

  final Iterable<String> ids;
  final Widget child;

  @override
  State<InsertScope> createState() => _InsertScopeState();
}

class _InsertScopeState extends State<InsertScope> {
  late Set<String> _known;
  Set<String> _fresh = const {};

  @override
  void initState() {
    super.initState();
    _known = widget.ids.toSet();
  }

  @override
  void didUpdateWidget(InsertScope old) {
    super.didUpdateWidget(old);
    final now = widget.ids.toSet();
    _fresh = now.difference(_known);
    _known = now;
  }

  @override
  Widget build(BuildContext context) =>
      _Fresh(fresh: _fresh, child: widget.child);
}

class _Fresh extends InheritedWidget {
  const _Fresh({required this.fresh, required super.child});
  final Set<String> fresh;

  @override
  bool updateShouldNotify(_Fresh old) => false;
}

/// One row of a list under an [InsertScope]: grows and fades in when [id] was
/// just inserted, otherwise is simply there. Put the row's own key inside,
/// and a `ValueKey` of the id on this wrapper.
class InsertItem extends StatelessWidget {
  const InsertItem({super.key, required this.id, required this.child});

  final String id;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<_Fresh>();
    return FadeSize(appear: scope?.fresh.contains(id) ?? false, child: child);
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
