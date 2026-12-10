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
    Key? key,
    this.status,
    this.muted = false,
  }) : textKey = key;
  final String text;

  /// The key given to the widget lands on its text, so tests find the value.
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
