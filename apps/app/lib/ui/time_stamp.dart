import 'package:flutter/widgets.dart';

import 'theme.dart';

/// The one relative-time label ("5 min ago", a date): the body text size of
/// the text beside it, muted, one line. Comments and Activity entries put it
/// at the right end of their row. It takes its own width, capped at
/// [maxShare] of the screen, so the neighbouring text gives way first and a
/// long time ellipsises instead of squeezing the row on a phone.
class TimeStamp extends StatelessWidget {
  const TimeStamp(this.text, {super.key});
  final String text;

  /// The widest it may get, as a share of the screen width.
  static const maxShare = 0.3;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * maxShare,
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: t.type.bodyStyle.copyWith(color: t.muted),
      ),
    );
  }
}
