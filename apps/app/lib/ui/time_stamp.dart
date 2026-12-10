import 'package:flutter/widgets.dart';

import 'theme.dart';

/// The one relative-time label ("5 min ago", a date): muted, one line. By
/// default the body text size of the text beside it (comments and Activity
/// entries put it at the right end of their row); [dense] is the caption size
/// for list-row time columns. It takes its own width, capped at
/// [maxShare] of the screen, so the neighbouring text gives way first and a
/// long time ellipsises instead of squeezing the row on a phone.
class TimeStamp extends StatelessWidget {
  const TimeStamp(this.text, {this.dense = false, super.key});
  final String text;
  final bool dense;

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
        style: (dense ? t.type.captionStyle : t.type.bodyStyle).copyWith(
          color: t.muted,
        ),
      ),
    );
  }
}
