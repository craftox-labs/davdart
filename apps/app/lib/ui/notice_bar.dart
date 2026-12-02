import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../data/storage_status.dart';
import 'theme.dart';

/// The one line of the shell's storage notice for [status]: what is wrong, and
/// the one thing the user can do about it.
String storageNotice(StorageStatus status) =>
    status == StorageStatus.readOnlyWaiting
    ? 'Another tab is still upgrading your data. Reload to continue.'
    : 'Storage is unavailable in this browser session. '
          'Changes will not be saved.';

/// The one standing notice of the app shell: a tinted strip across the top of
/// the panel with a warning icon and [message]. It is a bar, not a toast, so a
/// condition that lasts the session stays visible instead of being missed.
class NoticeBar extends StatelessWidget {
  const NoticeBar({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return ColoredBox(
      color: t.dangerTint,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: t.space.pagePaddingH,
          vertical: t.space.cardPadding,
        ),
        child: Row(
          spacing: t.space.inlineGap,
          children: [
            Icon(FLucideIcons.triangleAlert, size: t.icons.md, color: t.error),
            Expanded(
              child: Text(
                message,
                style: t.type.captionStyle.copyWith(color: t.error),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
