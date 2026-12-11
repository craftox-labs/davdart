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

/// Small plain-Dart Markdown renderer: `#`..`####` headings, rules, fenced
/// code, quotes, bullet, ordered, nested and task lists, GFM pipe tables,
/// paragraphs with hard breaks, `**bold**`, `*italic*`, `~~strike~~`,
/// `` `code` ``, `[links](url)`, autolinks and `\\` escapes. No raw HTML and no
/// images (the alt text shows). http, https and mailto links are tappable and
/// open outside the app.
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

  /// The links the latest build used; the rest are disposed after the frame.
  final Set<String> _used = {};

  TapGestureRecognizer _recognizer(String url) {
    _used.add(url);
    return _links.putIfAbsent(
      url,
      () => TapGestureRecognizer()..onTap = () => widget.onOpenUrl(url),
    );
  }

  void _prune() {
    if (!mounted) return;
    for (final url in _links.keys.where((u) => !_used.contains(u)).toList()) {
      _links.remove(url)!.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final base = context.theme.typography.body.sm.copyWith(color: t.fg);
    _used.clear();
    final blocks = _blocks(widget.text.split('\n'), t, base);
    WidgetsBinding.instance.addPostFrameCallback((_) => _prune());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: blocks,
    );
  }

  /// A thematic break: three or more of one of `-`, `*`, `_` on a line (a
  /// lone `--` is not one).
  static final _rule = RegExp(r'^\s{0,3}([-*_])(?:\s*\1){2,}\s*$');
  static final _fence = RegExp(r'^\s{0,3}(```|~~~)');
  static final _listItem = RegExp(r'^(\s*)([-*+]|\d+[.)])\s+(.*)$');
  static final _task = RegExp(r'^\[([ xX])\]\s+(.*)$');

  /// The blocks of [lines]: headings, rules, fenced code, quotes, lists
  /// (nested, ordered, task), tables and paragraphs.
  List<Widget> _blocks(
    List<String> lines,
    Tokens t,
    TextStyle base, [
    int depth = 0,
  ]) {
    final out = <Widget>[];
    final para = <String>[];

    void flush() {
      if (para.isEmpty) return;
      // A line ending in two spaces or a backslash breaks the line; any
      // other line end is a space.
      final b = StringBuffer();
      for (var k = 0; k < para.length; k++) {
        final raw = para[k];
        final hard = raw.endsWith('  ') || raw.endsWith(r'\');
        var text = raw.trim();
        // The backslash is a hard break only before a following line.
        if (raw.endsWith(r'\') && k < para.length - 1) {
          text = text.substring(0, text.length - 1);
        }
        b.write(text);
        if (k < para.length - 1) b.write(hard ? '\n' : ' ');
      }
      out.add(
        Padding(
          padding: EdgeInsets.only(bottom: t.space.rowInset),
          child: Text.rich(_inline(b.toString(), base, t)),
        ),
      );
      para.clear();
    }

    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i];
      final line = raw.trimRight();
      if (_fence.hasMatch(line)) {
        flush();
        final mark = _fence.firstMatch(line)!.group(1)!;
        final code = <String>[];
        var j = i + 1;
        while (j < lines.length && !lines[j].trimLeft().startsWith(mark)) {
          code.add(lines[j]);
          j++;
        }
        out.add(_codeBlock(code.join('\n'), t, base));
        i = j; // past the closing fence (or the end)
        continue;
      }
      // A GFM pipe table: a header row, then a `|---|---|` separator row,
      // then body rows while the lines start with a pipe.
      if (_isRow(line) &&
          i + 1 < lines.length &&
          _isSeparator(lines[i + 1]) &&
          lines[i + 1].contains('|')) {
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
      if (line.trim().isEmpty) {
        flush();
        continue;
      }
      if (_rule.hasMatch(line)) {
        flush();
        out.add(
          Padding(
            padding: EdgeInsets.symmetric(vertical: t.space.rowInset),
            child: Container(
              key: const Key('md-rule'),
              height: t.borders.hairline,
              color: t.divider,
            ),
          ),
        );
        continue;
      }
      final h = RegExp(r'^(#{1,4})\s+(.*)$').firstMatch(line);
      if (h != null) {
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
        continue;
      }
      // Quotes nest to a depth of 6; deeper marks are plain text.
      if (depth < 6 && line.trimLeft().startsWith('>')) {
        flush();
        final quoted = <String>[];
        var j = i;
        while (j < lines.length && lines[j].trimLeft().startsWith('>')) {
          quoted.add(lines[j].trimLeft().replaceFirst(RegExp(r'^>\s?'), ''));
          j++;
        }
        out.add(
          Padding(
            padding: EdgeInsets.only(bottom: t.space.rowInset),
            child: Container(
              key: const Key('md-quote'),
              padding: EdgeInsets.only(left: t.space.cardGap),
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: t.divider, width: t.borders.focus),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _blocks(
                  quoted,
                  t,
                  base.copyWith(color: t.muted),
                  depth + 1,
                ),
              ),
            ),
          ),
        );
        i = j - 1;
        continue;
      }
      final li = _listItem.firstMatch(line);
      if (li != null) {
        flush();
        out.add(_listRow(li, t, base));
        continue;
      }
      para.add(raw);
    }
    flush();
    // No trailing margin after the last block: the card's own inset is the
    // only gap under the text.
    if (out.isNotEmpty && out.last is Padding) {
      final last = out.removeLast() as Padding;
      out.add(
        Padding(
          padding: (last.padding as EdgeInsets).copyWith(bottom: 0),
          child: last.child,
        ),
      );
    }
    return out;
  }

  /// One list row: a bullet or number (a read-only box for a task item),
  /// indented one marker width per two leading spaces.
  Widget _listRow(RegExpMatch li, Tokens t, TextStyle base) {
    final level = li.group(1)!.replaceAll('\t', '  ').length ~/ 2;
    final ordered = RegExp(r'^\d').hasMatch(li.group(2)!);
    var body = li.group(3)!;
    final task = ordered ? null : _task.firstMatch(body);
    Widget marker;
    if (task != null) {
      body = task.group(2)!;
      final on = task.group(1) != ' ';
      marker = Icon(
        on ? FLucideIcons.squareCheck : FLucideIcons.square,
        key: Key(on ? 'md-task-done' : 'md-task-open'),
        size: t.icons.sm,
        color: on ? t.accent : t.muted,
      );
    } else {
      marker = Text(
        ordered ? li.group(2)! : (level == 0 ? '•' : '◦'),
        style: base,
      );
    }
    return Padding(
      padding: EdgeInsets.only(
        left: t.space.sm + level * t.sizes.listMarker,
        bottom: t.space.xs,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: t.sizes.listMarker,
            child: Align(alignment: Alignment.centerLeft, child: marker),
          ),
          Expanded(
            child: Text.rich(
              _inline(
                body,
                task != null && task.group(1) != ' '
                    ? base.copyWith(
                        decoration: TextDecoration.lineThrough,
                        color: t.muted,
                      )
                    : base,
                t,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// A fenced code block: monospace on the field fill, no inline parsing.
  Widget _codeBlock(String code, Tokens t, TextStyle base) => Padding(
    padding: EdgeInsets.only(bottom: t.space.rowInset),
    child: Container(
      key: const Key('md-code'),
      width: double.infinity,
      padding: EdgeInsets.all(t.space.cardPadding),
      decoration: BoxDecoration(
        color: t.field,
        borderRadius: BorderRadius.circular(t.radii.small),
      ),
      child: Text(code, style: t.type.monoStyle.copyWith(color: t.fg)),
    ),
  );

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
      r'\\([\\`*_{}\[\]()#+\-.!|>~])|'
      r'!\[([^\]]{0,200})\]\([^)]{0,2000}\)|'
      r'\*\*(.+?)\*\*|__(.+?)__|~~(.+?)~~|`([^`]+)`|'
      r'\[([^\]]{1,200})\]\(((?:https?://|mailto:)[^)\s]{1,2000})\)|'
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
        // An escaped mark is the plain character.
        spans.add(TextSpan(text: m.group(1)));
      } else if (m.group(0)!.startsWith('![')) {
        // No images: the alt text stands in.
        spans.add(TextSpan(text: m.group(2)));
      } else if (m.group(3) != null || m.group(4) != null) {
        spans.add(
          TextSpan(text: m.group(3) ?? m.group(4), style: t.type.boldStyle),
        );
      } else if (m.group(5) != null) {
        spans.add(
          TextSpan(
            text: m.group(5),
            style: const TextStyle(decoration: TextDecoration.lineThrough),
          ),
        );
      } else if (m.group(6) != null) {
        spans.add(
          TextSpan(
            text: m.group(6),
            style: t.type.monoStyle.copyWith(
              fontSize: (base.fontSize ?? t.type.body) - 1,
              color: t.accent,
            ),
          ),
        );
      } else if (m.group(7) != null) {
        spans.add(
          TextSpan(
            text: m.group(7),
            style: base.copyWith(
              color: t.accent,
              decoration: TextDecoration.underline,
              decorationColor: t.accent,
            ),
            recognizer: _recognizer(m.group(8)!),
            mouseCursor: SystemMouseCursors.click,
          ),
        );
      } else {
        spans.add(
          TextSpan(text: m.group(9) ?? m.group(10), style: t.type.italicStyle),
        );
      }
      pos = m.end;
    }
    if (pos < s.length) plain(s.substring(pos));
    return TextSpan(style: base, children: spans);
  }
}
