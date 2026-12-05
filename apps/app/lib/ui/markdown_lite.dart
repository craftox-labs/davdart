import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../theme/tokens.dart';
import 'open_link.dart';
import 'theme.dart';

/// A link the read view makes tappable: http and https only.
final RegExp _urlPattern = RegExp(
  r'''https?://[^\s<>"'`]+''',
  caseSensitive: false,
);

/// The links in [s], in order, without trailing punctuation or a closing
/// bracket the link does not open itself ("see http://x.test/a." and
/// "(http://x.test/a)" give `http://x.test/a`).
@visibleForTesting
List<String> urlsIn(String s) => [
  for (final m in _urlPattern.allMatches(s)) ?_trimUrl(m.group(0)!),
];

String? _trimUrl(String raw) {
  var u = raw;
  const punct = ".,;:!?'\"`";
  while (u.isNotEmpty && punct.contains(u[u.length - 1])) {
    u = u.substring(0, u.length - 1);
  }
  const pairs = {')': '(', ']': '[', '}': '{'};
  while (u.isNotEmpty && pairs.containsKey(u[u.length - 1])) {
    final close = u[u.length - 1];
    final opens = u.split(pairs[close]!).length - 1;
    final closes = u.split(close).length - 1;
    if (closes <= opens) break;
    u = u.substring(0, u.length - 1);
  }
  // A scheme alone ("http://" then a period) is not a link.
  final scheme = u.indexOf('://');
  return scheme < 0 || u.length == scheme + 3 ? null : u;
}

/// Small renderer for the note text the planning notes use: `#` headings,
/// `-` lists, numbered lists, `**bold**`, `*italic*`, `` `code` ``, `[links](url)`,
/// GFM pipe tables and paragraphs. An
/// http/https link in the text is tappable and opens outside the app.
class MarkdownLite extends StatefulWidget {
  const MarkdownLite(this.text, {super.key, this.onOpenUrl = openExternalUrl});
  final String text;

  /// Opens a link the text holds (a new browser tab by default).
  final ValueChanged<String> onOpenUrl;

  @override
  State<MarkdownLite> createState() => _MarkdownLiteState();
}

class _MarkdownLiteState extends State<MarkdownLite> {
  /// One recognizer per link, for the life of the widget: a span's recognizer
  /// must not be disposed while a render object still points at it.
  final Map<String, TapGestureRecognizer> _links = {};

  @override
  void dispose() {
    for (final r in _links.values) {
      r.dispose();
    }
    super.dispose();
  }

  TapGestureRecognizer _recognizer(String url) => _links.putIfAbsent(
    url,
    () => TapGestureRecognizer()..onTap = () => widget.onOpenUrl(url),
  );

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final base = context.theme.typography.body.sm.copyWith(color: t.fg);
    final out = <Widget>[];
    final para = <String>[];

    void flush() {
      if (para.isEmpty) return;
      out.add(
        Padding(
          padding: EdgeInsets.only(bottom: t.space.rowInset),
          child: Text.rich(_inline(para.join(' '), base, t)),
        ),
      );
      para.clear();
    }

    final lines = widget.text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trimRight();
      // A GFM pipe table: a header row, then a `|---|---|` separator row,
      // then body rows while the lines start with a pipe.
      if (_isRow(line) && i + 1 < lines.length && _isSeparator(lines[i + 1])) {
        flush();
        final rows = [_cells(line)];
        var j = i + 2;
        while (j < lines.length && _isRow(lines[j].trim())) {
          rows.add(_cells(lines[j]));
          j++;
        }
        out.add(_table(rows, _aligns(lines[i + 1]), base, t));
        i = j - 1;
        continue;
      }
      final h = RegExp(r'^(#{1,4})\s+(.*)$').firstMatch(line);
      final li = RegExp(r'^\s*([-*]|\d+\.)\s+(.*)$').firstMatch(line);
      if (line.trim().isEmpty) {
        flush();
      } else if (h != null) {
        flush();
        final size = t.type.markdownHeadings[h.group(1)!.length - 1];
        out.add(
          Padding(
            // The first block starts flush at the top.
            padding: EdgeInsets.only(
              top: out.isEmpty ? 0 : t.space.md,
              bottom: t.space.sm,
            ),
            child: Text.rich(
              _inline(
                h.group(2)!,
                base.copyWith(fontSize: size, fontWeight: t.type.semibold),
                t,
              ),
            ),
          ),
        );
      } else if (li != null) {
        flush();
        final marker = li.group(1)!.endsWith('.') ? li.group(1)! : '•';
        out.add(
          Padding(
            padding: EdgeInsets.only(left: t.space.sm, bottom: t.space.xs),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: t.sizes.listMarker,
                  child: Text(marker, style: base),
                ),
                Expanded(child: Text.rich(_inline(li.group(2)!, base, t))),
              ],
            ),
          ),
        );
      } else {
        para.add(line.trim());
      }
    }
    flush();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: out);
  }

  static bool _isRow(String l) => l.trimLeft().startsWith('|');

  static final _sep = RegExp(r'^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$');
  static bool _isSeparator(String l) => l.contains('-') && _sep.hasMatch(l);

  static List<String> _cells(String l) {
    var t = l.trim();
    if (t.startsWith('|')) t = t.substring(1);
    if (t.endsWith('|') && !t.endsWith(r'\|')) t = t.substring(0, t.length - 1);
    return [
      for (final c in t.split(RegExp(r'(?<!\\)\|')))
        c.trim().replaceAll(r'\|', '|'),
    ];
  }

  static List<TextAlign> _aligns(String sep) => [
    for (final c in _cells(sep))
      c.startsWith(':') && c.endsWith(':')
          ? TextAlign.center
          : c.endsWith(':')
          ? TextAlign.right
          : TextAlign.left,
  ];

  /// A table from [rows] (the first is the header), styled from tokens.
  Widget _table(
    List<List<String>> rows,
    List<TextAlign> aligns,
    TextStyle base,
    Tokens t,
  ) {
    final cols = rows.first.length;
    Widget cell(String text, int c, {bool head = false}) => Padding(
      padding: EdgeInsets.symmetric(
        horizontal: t.space.inlineGap,
        vertical: t.space.rowGap,
      ),
      child: Text.rich(
        _inline(
          text,
          head ? base.copyWith(fontWeight: t.type.semibold) : base,
          t,
        ),
        textAlign: c < aligns.length ? aligns[c] : TextAlign.left,
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: t.space.rowInset),
      child: Table(
        key: const Key('md-table'),
        border: TableBorder.all(
          color: t.divider,
          width: t.borders.hairline,
          borderRadius: BorderRadius.circular(t.radii.small),
        ),
        children: [
          for (final (r, row) in rows.indexed)
            TableRow(
              children: [
                for (var c = 0; c < cols; c++)
                  cell(c < row.length ? row[c] : '', c, head: r == 0),
              ],
            ),
        ],
      ),
    );
  }

  TextSpan _inline(String s, TextStyle base, Tokens t) {
    final spans = <InlineSpan>[];
    final re = RegExp(
      r'\*\*(.+?)\*\*|`([^`]+)`|\[([^\]]+)\]\((https?://[^)\s]+)\)|'
      r'(?<![*\w])\*([^*\s](?:[^*]*[^*\s])?)\*(?![*\w])|'
      r'(?<![\w_])_([^_\s](?:[^_]*[^_\s])?)_(?![\w_])',
    );
    var pos = 0;
    void plain(String text) {
      // Links only in plain text, never inside **bold** or `code`.
      var at = 0;
      for (final m in _urlPattern.allMatches(text)) {
        final url = _trimUrl(m.group(0)!);
        if (url == null) continue;
        if (m.start > at) {
          spans.add(TextSpan(text: text.substring(at, m.start)));
        }
        spans.add(
          TextSpan(
            text: url,
            style: base.copyWith(
              color: t.accent,
              decoration: TextDecoration.underline,
              decorationColor: t.accent,
            ),
            recognizer: _recognizer(url),
            mouseCursor: SystemMouseCursors.click,
          ),
        );
        at = m.start + url.length;
      }
      if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    }

    for (final m in re.allMatches(s)) {
      if (m.start > pos) plain(s.substring(pos, m.start));
      if (m.group(1) != null) {
        spans.add(TextSpan(text: m.group(1), style: t.type.boldStyle));
      } else if (m.group(3) != null) {
        spans.add(
          TextSpan(
            text: m.group(3),
            style: base.copyWith(
              color: t.accent,
              decoration: TextDecoration.underline,
              decorationColor: t.accent,
            ),
            recognizer: _recognizer(m.group(4)!),
            mouseCursor: SystemMouseCursors.click,
          ),
        );
      } else if (m.group(5) != null || m.group(6) != null) {
        spans.add(
          TextSpan(text: m.group(5) ?? m.group(6), style: t.type.italicStyle),
        );
      } else {
        spans.add(
          TextSpan(
            text: m.group(2),
            style: t.type.monoStyle.copyWith(
              fontSize: (base.fontSize ?? t.type.body) - 1,
              color: t.accent,
            ),
          ),
        );
      }
      pos = m.end;
    }
    if (pos < s.length) plain(s.substring(pos));
    return TextSpan(style: base, children: spans);
  }
}
