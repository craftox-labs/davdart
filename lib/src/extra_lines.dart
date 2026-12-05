/// Helpers for single-property raw lines kept in `Note.extraLines` (the same
/// mechanism as `X-DAVDART-RANK`): they survive every round trip and other
/// clients, and need no parser support.
library;

bool _isLine(String l, String prop) {
  final u = l.toUpperCase();
  return u.startsWith('$prop:') || u.startsWith('$prop;');
}

String _value(String l) => l.substring(l.indexOf(':') + 1).trim();

String _oneLine(String v) => v.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();

/// The value of the first [prop] line in [lines], or null.
String? extraValue(List<String> lines, String prop) {
  final p = prop.toUpperCase();
  for (final l in lines) {
    if (_isLine(l, p) && l.contains(':')) return _value(l);
  }
  return null;
}

/// Every value of [prop] in [lines], in order.
List<String> extraValues(List<String> lines, String prop) {
  final p = prop.toUpperCase();
  return [
    for (final l in lines)
      if (_isLine(l, p) && l.contains(':')) _value(l),
  ];
}

/// Replaces every [prop] line in [lines] with one line per value; null or
/// empty values are dropped. Newlines in a value become spaces.
void setExtraValues(List<String> lines, String prop, Iterable<String?> values) {
  final p = prop.toUpperCase();
  lines.removeWhere((l) => _isLine(l, p));
  for (final v in values) {
    if (v == null) continue;
    final c = _oneLine(v);
    if (c.isNotEmpty) lines.add('$p:$c');
  }
}

/// Sets (or, for null or empty, removes) the single [prop] line.
void setExtraValue(List<String> lines, String prop, String? value) =>
    setExtraValues(lines, prop, [value]);

/// Like [setExtraValue], but an existing [prop] line keeps its position (a
/// changed value is replaced where it stands, extra copies are dropped); a
/// new one is appended. A save that changes one line never reorders others.
void setExtraValueInPlace(List<String> lines, String prop, String? value) {
  final p = prop.toUpperCase();
  final c = value == null ? '' : _oneLine(value);
  final at = lines.indexWhere((l) => _isLine(l, p));
  if (c.isEmpty) {
    lines.removeWhere((l) => _isLine(l, p));
    return;
  }
  if (at < 0) {
    lines.add('$p:$c');
    return;
  }
  var seen = false;
  lines.removeWhere((l) {
    if (!_isLine(l, p)) return false;
    final drop = seen;
    seen = true;
    return drop;
  });
  final i = lines.indexWhere((l) => _isLine(l, p));
  if (extraValue(lines, p) != c) lines[i] = '$p:$c';
}
