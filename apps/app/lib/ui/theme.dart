import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../theme/tokens.dart';

/// Replaces the tokens below it (a preview or a test); without one,
/// [tokensOf] picks [Tokens.light] or [Tokens.dark] by brightness.
class TokensScope extends InheritedWidget {
  const TokensScope({super.key, required this.tokens, required super.child});
  final Tokens tokens;

  @override
  bool updateShouldNotify(TokensScope old) => tokens != old.tokens;
}

/// The one accessor: our [Tokens] for the surrounding forui theme.
///
/// Below [Tokens.wideBreakpoint] it is the [Tokens.phone] variant (tighter
/// type and spacing); wide layouts get the base tokens unchanged.
Tokens tokensOf(BuildContext context) {
  final base =
      context.dependOnInheritedWidgetOfExactType<TokensScope>()?.tokens ??
      (context.theme.colors.brightness == Brightness.dark
          ? Tokens.dark
          : Tokens.light);
  final w = MediaQuery.maybeSizeOf(context)?.width;
  return w != null && w < Tokens.wideBreakpoint ? base.phone : base;
}

/// The keyboard cursor's look: an accent outline and tint over a row (shared
/// by key-list rows and the option pickers).
BoxDecoration keyCursorDecoration(Tokens t, {double? radius}) => BoxDecoration(
  color: t.accentTint,
  border: Border.all(color: t.accent, width: t.borders.hairline),
  borderRadius: BorderRadius.circular(radius ?? t.radii.small),
);

/// True below [Tokens.wideBreakpoint]: the narrow (drawer, phone) layout,
/// where controls get touch-sized hit targets. Desktop is unaffected.
bool narrowLayout(BuildContext context) =>
    MediaQuery.sizeOf(context).width < Tokens.wideBreakpoint;

/// Bottom room a scrollable leaves for the floating + button: [SizeTokens.fabClearance]
/// on the narrow layout, 0 on wide.
double fabInset(BuildContext context) =>
    narrowLayout(context) ? tokensOf(context).sizes.fabClearance : 0;

/// Wraps a button so it is at least [Tokens.sizes] touchTarget tall (and wide
/// when [square]) on the narrow layout; unchanged on desktop. Tight
/// constraints make the button itself fill the box, so the whole box is its
/// hit area.
Widget touchBox(BuildContext context, Widget child, {bool square = false}) {
  if (!narrowLayout(context)) return child;
  final m = tokensOf(context).sizes.touchTarget;
  return SizedBox(width: square ? m : null, height: m, child: child);
}

/// The width of a list row's ⋯ column: [SizeTokens.listColMore] on desktop, a
/// full touch target on the narrow layout (the button fills its column).
double listMoreWidth(BuildContext context) => narrowLayout(context)
    ? tokensOf(context).sizes.touchTarget
    : tokensOf(context).sizes.listColMore;

/// [base] on desktop; at least a touch target wide on the narrow layout (a
/// tap column that is a hit target, like a tree row's chevron).
double touchWide(BuildContext context, double base) {
  if (!narrowLayout(context)) return base;
  final m = tokensOf(context).sizes.touchTarget;
  return base > m ? base : m;
}

FColors _colors(Tokens t, FColors base) => base.copyWith(
  barrier: t.barrier,
  background: t.panel,
  foreground: t.fg,
  primary: t.accent,
  primaryForeground: t.onAccent,
  secondary: t.selected,
  secondaryForeground: t.fg,
  muted: t.hover,
  mutedForeground: t.muted,
  destructive: t.destructive,
  destructiveForeground: t.onDestructive,
  error: t.error,
  errorForeground: t.onError,
  // forui fills text fields and popovers with `card`.
  card: t.field,
  border: t.divider,
);

FBorderRadius _radius(Tokens t) {
  BorderRadius r(double v) => BorderRadius.all(Radius.circular(v));
  return FBorderRadius(
    xs: r(t.radii.small),
    sm: r(t.radii.control),
    md: r(t.radii.card),
    lg: r(t.radii.panel),
  );
}

final _cache = <(Brightness, bool), FThemeData>{};

/// The forui theme for a brightness, built only from [Tokens]: colours,
/// font family, corner radii and border width. [touch] picks the
/// touch-sized variant. Pass [tokens] to override the defaults (not cached).
FThemeData buildTheme(Brightness b, {required bool touch, Tokens? tokens}) {
  FThemeData make() {
    final dark = b == Brightness.dark;
    final t = tokens ?? (dark ? Tokens.dark : Tokens.light);
    final colors = _colors(
      t,
      dark ? FColors.neutralDark : FColors.neutralLight,
    );
    final base = FTypeface.inherit(
      colors: colors,
      touch: touch,
      fontFamily: t.type.fontFamily,
      fontFamilyFallback: t.type.fontFamilyFallback,
    );
    // One letter spacing for all UI text, set on every step of the typeface.
    TextStyle sp(TextStyle s) => s.copyWith(letterSpacing: t.type.bodySpacing);
    final typeface = base.copyWith(
      xs3: sp(base.xs3),
      xs2: sp(base.xs2),
      xs: sp(base.xs),
      sm: sp(base.sm),
      md: sp(base.md),
      lg: sp(base.lg),
      xl: sp(base.xl),
      xl2: sp(base.xl2),
      xl3: sp(base.xl3),
      xl4: sp(base.xl4),
      xl5: sp(base.xl5),
      xl6: sp(base.xl6),
      xl7: sp(base.xl7),
      xl8: sp(base.xl8),
    );
    final typography = FTypography(display: typeface, body: typeface);
    return FThemeData(
      touch: touch,
      debugLabel: 'davdart ${dark ? 'dark' : 'light'}',
      colors: colors,
      typography: typography,
      // The one pointer rule: anything pressable (rows, cards, buttons, every
      // FTappable) shows the click cursor, a disabled one the arrow.
      tappableStyle: FTappableStyle(
        cursor: FVariants.raw(SystemMouseCursors.click, {
          FTappableVariant.disabled: SystemMouseCursors.basic,
        }),
      ),
      style: FStyle.inherit(
        colors: colors,
        typography: typography,
        touch: touch,
      ).copyWith(borderRadius: _radius(t), borderWidth: t.borders.hairline),
    ).copyWith(
      tooltipStyle: FTooltipStyleDelta.delta(
        decoration: DecorationDelta.shapeDelta(color: t.tooltipBackground),
        textStyle: TextStyleDelta.delta(color: t.tooltipText),
      ),
    );
  }

  return tokens != null ? make() : _cache.putIfAbsent((b, touch), make);
}

/// Phones and tablets get touch sizing, desktops the compact one.
bool get isTouchPlatform =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;
