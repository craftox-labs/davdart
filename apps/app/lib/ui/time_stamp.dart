import 'package:flutter/widgets.dart';

import 'theme.dart';

/// The one relative-time label ("5 min ago", a date): the body text size of
/// the text beside it, muted, one line. Comments and Activity entries put it
/// at the right end of their row.
class TimeStamp extends StatelessWidget {
  const TimeStamp(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: t.type.bodyStyle.copyWith(color: t.muted),
    );
  }
}
