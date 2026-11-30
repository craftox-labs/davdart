import 'comment.dart' show cleanName, reservedRecipient;
import 'extra_lines.dart';

/// Extra property: the name of who the item is assigned to (an app user, a
/// CLI actor, an agent). Absent means unassigned, which every viewer counts
/// as their own. The creator stays as provenance; no assigner is stored on
/// the item (the inbox item that an assignment creates names the sender).
const assigneeProperty = 'X-DAVDART-ASSIGNEE';

/// The assignee name of an item's [lines], or null when unassigned.
String? assigneeOf(List<String> lines) =>
    cleanName(extraValue(lines, assigneeProperty));

/// Writes [name] as the assignee into [lines] (a note, task or event's
/// `extraLines`); null or a name that cleans to nothing removes it.
void setAssigneeLine(List<String> lines, String? name) =>
    setExtraValue(lines, assigneeProperty, cleanName(name));

/// The one "is this mine" rule: unassigned, or assigned to [me] (default
/// `tm`). Items assigned to anyone else are not.
bool assignedToMe(List<String> lines, String? me) {
  final a = assigneeOf(lines);
  return a == null || a == (cleanName(me) ?? 'tm');
}

/// A trimmed assignee name checked for use: empty or null means "none".
/// Throws [FormatException] for a name with characters outside letters,
/// digits and `._-` (a leading `@` is allowed and dropped), for `none` (the
/// word that means no assignee in a filter) and for [reservedRecipient]
/// (`all` means everyone in an inbox listing, so nobody can be it).
String? validAssignee(String? name) {
  final t = name?.trim();
  if (t == null || t.isEmpty) return null;
  final bare = t.replaceFirst(RegExp(r'^@+'), '');
  if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$').hasMatch(bare)) {
    throw FormatException(
      'assignee must be letters, digits, . _ - (max 64): "$t"',
    );
  }
  final c = cleanName(bare);
  if (c == 'none') throw const FormatException('"none" is not a name');
  if (c == reservedRecipient) {
    throw FormatException(
      '"$reservedRecipient" is not a name: it means everyone in an inbox listing',
    );
  }
  return c;
}
