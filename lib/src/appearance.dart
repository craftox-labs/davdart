import 'extra_lines.dart';

/// Extra properties for how a project looks: a palette colour key (such as
/// `teal`) and an icon name (such as `rocket`). Stored as raw lines in the
/// folder note's `extraLines` like `X-DAVDART-RANK`: they sync with the note,
/// survive the merge (the unknown-lines rule) and other clients keep them
/// without reading them. Absent means "no choice": the app derives a colour
/// from the uid and shows the initial.
const colorProperty = 'X-DAVDART-COLOR';
const iconProperty = 'X-DAVDART-ICON';

/// The colour key in [lines], or null.
String? colorOfLines(List<String> lines) =>
    _clean(extraValue(lines, colorProperty));

/// The icon name in [lines], or null.
String? iconOfLines(List<String> lines) =>
    _clean(extraValue(lines, iconProperty));

/// Writes (or, for null or empty, removes) the colour line in [lines]; an
/// existing line keeps its position.
void setColorLine(List<String> lines, String? key) =>
    setExtraValueInPlace(lines, colorProperty, _clean(key));

/// Writes (or, for null or empty, removes) the icon line in [lines].
void setIconLine(List<String> lines, String? name) =>
    setExtraValueInPlace(lines, iconProperty, _clean(name));

String? _clean(String? v) {
  final t = v?.trim();
  return t == null || t.isEmpty ? null : t;
}
