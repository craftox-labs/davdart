import 'package:flutter/widgets.dart';

import 'chips.dart' show StatusDot;
import 'theme.dart';

/// The value of a property row that is not a picker: one line of body text,
/// muted when [muted], with a [StatusDot] before it when [status] is given.
/// Item pages, task and event details and the details card all show their
/// plain and status values through it.
class PropertyValue extends StatelessWidget {
  const PropertyValue(
    this.text, {
    super.key,
    this.textKey,
    this.status,
    this.muted = false,
  });
  final String text;

  /// Key of the value's text, so tests find the value.
  final Key? textKey;
  final String? status;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final label = Text(
      text,
      key: textKey,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: t.type.bodyStyle.copyWith(color: muted ? t.muted : null),
    );
    if (status == null) return label;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        StatusDot(status!),
        SizedBox(width: t.space.inlineGap),
        Flexible(child: label),
      ],
    );
  }
}
