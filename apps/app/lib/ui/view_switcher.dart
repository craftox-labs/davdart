import 'package:flutter/widgets.dart';

import 'section_registry.dart' show projectViews;
import 'segmented.dart';

/// The four page views shared by Home and project pages. [viewOf] maps a
/// registry id to the page's own view enum; [value] and [onChanged]
/// parameterise the control, so the two pages use the same segments.
class PageViewSwitcher<T> extends StatelessWidget {
  const PageViewSwitcher({
    super.key,
    required this.value,
    required this.onChanged,
    required this.viewOf,
    required this.keyPrefix,
    this.fullWidth = false,
    this.iconsOnly = false,
  });

  final T value;
  final ValueChanged<T> onChanged;
  final T Function(String id) viewOf;

  /// `home` or `proj`: the pill and its four segments keep their existing
  /// keys (`home-tabs`, `proj-tab-events`, ...).
  final String keyPrefix;
  final bool fullWidth;
  final bool iconsOnly;

  @override
  Widget build(BuildContext context) => Segmented<T>(
    key: Key('${keyPrefix}-tabs'),
    value: value,
    onChanged: onChanged,
    fullWidth: fullWidth,
    iconsOnly: iconsOnly,
    segments: [
      for (final v in projectViews)
        Segment<T>(
          viewOf(v.id),
          v.label,
          '${keyPrefix}-tab-${v.id}',
          icon: v.icon,
        ),
    ],
  );
}
