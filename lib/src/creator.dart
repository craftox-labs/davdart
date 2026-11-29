import 'comment.dart' show authorKinds, cleanName;
import 'extra_lines.dart';

/// Extra property: the name of who created the item (an app user, a CLI
/// actor, an agent). Absent on items made before this existed or by clients
/// that do not set it: those count as the viewer's own.
const creatorProperty = 'X-DAVDART-CREATOR';

/// Extra property: `human` or `agent` (the same kinds as comment authors).
const creatorKindProperty = 'X-DAVDART-CREATOR-KIND';

/// Writes the creator lines into [lines] (a note, task or event's
/// `extraLines`). A name that cleans to nothing leaves [lines] untouched; an
/// unknown [kind] is written as `human`.
void stampCreator(List<String> lines, String? name, String kind) {
  final n = cleanName(name);
  if (n == null) return;
  setExtraValue(lines, creatorProperty, n);
  setExtraValue(
    lines,
    creatorKindProperty,
    authorKinds.contains(kind) ? kind : 'human',
  );
}

/// The creator name of an item's [lines], or null when not recorded.
String? creatorOf(List<String> lines) =>
    cleanName(extraValue(lines, creatorProperty));

/// `agent` or `human` for an item whose creator is recorded, else null.
String? creatorKindOf(List<String> lines) {
  if (creatorOf(lines) == null) return null;
  return extraValue(lines, creatorKindProperty) == 'agent' ? 'agent' : 'human';
}

/// True when [lines] record a creator who is not [me]: an agent, or a name
/// other than the viewer's. Items without a creator are the viewer's own.
bool createdByOther(List<String> lines, String? me) {
  final c = creatorOf(lines);
  if (c == null) return false;
  return creatorKindOf(lines) == 'agent' || c != (cleanName(me) ?? 'tm');
}
