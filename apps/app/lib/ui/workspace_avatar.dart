import 'package:flutter/widgets.dart';

import 'theme.dart';

/// The small tokens-based avatar for a workspace: its initial in a round
/// accent chip. Shared by any place that names a workspace with an avatar;
/// [name] is also the text's semantics label, so the initial reads as the
/// workspace rather than as a lone letter.
class WorkspaceAvatar extends StatelessWidget {
  const WorkspaceAvatar({super.key, required this.name, this.size});

  /// The workspace's name; the first character is shown.
  final String name;

  /// Chip side; the rail icon size when null.
  final double? size;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final text = name.trim();
    final initial = text.isEmpty ? '?' : text.substring(0, 1).toUpperCase();
    return Container(
      width: size ?? t.icons.rail,
      height: size ?? t.icons.rail,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle),
      child: Text(
        initial,
        semanticsLabel: name,
        style: t.type.labelStyle.copyWith(color: t.onAccent),
      ),
    );
  }
}
