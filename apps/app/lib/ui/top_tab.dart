import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'shell_frame.dart' show JoinedTab;
import 'theme.dart';

/// The narrow top bar's one joined pill: an icon and a label, on the bar's
/// bottom edge. The Space and the current page both use it, so the bar keeps
/// one look; only the icon and label change. A tap opens the Projects picker.
class TopTabPill extends StatelessWidget {
  const TopTabPill({
    super.key,
    required this.icon,
    required this.label,
    required this.onPress,
    this.labelKey,
    this.subtitle,
  });

  /// A small muted line under the label (the workspace the page belongs to).
  final String? subtitle;

  final IconData icon;
  final String label;

  /// Key for the label text (defaults to `top-title`).
  final Key? labelKey;

  final VoidCallback onPress;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    // Title size: the label stands as tall as the icon beside it.
    final style = t.type.titleStyle.copyWith(color: t.fg);
    // Panel tone, flared concave bottom corners, flush on the top bar's
    // bottom edge (over its hairline).
    return Align(
      alignment: Alignment.bottomCenter,
      child: Transform.translate(
        offset: Offset(0, t.borders.hairline),
        // No side margin: the tab's outer edges stand on the rail's right
        // edge and the reload slot's left edge.
        child: Padding(
          padding: EdgeInsets.zero,
          child: FTappable(
            key: const Key('space-chip'),
            semanticsLabel: label,
            behavior: HitTestBehavior.opaque,
            onPress: onPress,
            // The tab takes the whole header height (it is its own hit box)
            // and its content sits on the logo's centre line.
            child: Align(
              alignment: Alignment.bottomCenter,
              child: JoinedTab(
                active: true,
                height: t.sizes.paneHeader,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: t.space.lg),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: t.space.sm,
                    children: [
                      // Same size as the logo.
                      Icon(icon, size: t.icons.lg, color: t.fg),
                      Flexible(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              label,
                              key: labelKey ?? const Key('top-title'),
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                              style: style,
                            ),
                            // Two lines do not fit the fixed tab at a large
                            // text size: the title alone then.
                            if (subtitle != null &&
                                MediaQuery.textScalerOf(context).scale(1) <=
                                    1.25)
                              Text(
                                subtitle!,
                                key: const Key('top-subtitle'),
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                                style: t.type.microStyle.copyWith(
                                  color: t.muted,
                                ),
                              ),
                          ],
                        ),
                      ),
                      // The pill opens the Space switcher: the chevron says so.
                      Icon(
                        FLucideIcons.chevronDown,
                        key: const Key('space-chip-chevron'),
                        size: t.icons.md,
                        color: t.muted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
