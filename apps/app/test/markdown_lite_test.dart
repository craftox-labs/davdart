import 'package:davdart/davdart.dart';
import 'package:davdart_app/theme/tokens.dart';
import 'package:davdart_app/ui/markdown_lite.dart';
import 'package:davdart_app/ui/parts.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' show MaterialApp, Scaffold;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'tasks_helper.dart';

Finder _k(String key) => find.byKey(Key(key));

/// Every tappable link span in the tree, in order.
List<TextSpan> _links(WidgetTester t) {
  final found = <TextSpan>[];
  for (final w in t.widgetList<RichText>(find.byType(RichText))) {
    w.text.visitChildren((span) {
      if (span is TextSpan && span.recognizer != null) found.add(span);
      return true;
    });
  }
  return found;
}

/// Pumps [child] on its own, with the app's theme and tokens and the overlay
/// a selection region needs.
Future<void> _pump(WidgetTester t, Widget child) async {
  final tk = Tokens.light;
  await t.pumpWidget(
    FTheme(
      data: buildTheme(Brightness.light, touch: false, tokens: tk),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: TokensScope(
          tokens: tk,
          child: Overlay(
            initialEntries: [
              OverlayEntry(builder: (_) => SingleChildScrollView(child: child)),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  markdownExtras();
  group('urlsIn', () {
    test('finds http and https links, in order', () {
      expect(urlsIn('see http://a.test/x and HTTPS://b.test/y?q=1 for more'), [
        'http://a.test/x',
        'HTTPS://b.test/y?q=1',
      ]);
    });

    test('drops trailing punctuation and an unopened bracket', () {
      expect(urlsIn('go to http://a.test/x.'), ['http://a.test/x']);
      expect(urlsIn('(see http://a.test/x)'), ['http://a.test/x']);
      expect(urlsIn('"http://a.test/x",'), ['http://a.test/x']);
      expect(urlsIn('http://a.test/x?a=1&b=2;'), ['http://a.test/x?a=1&b=2']);
    });

    test('keeps a bracket the link opens itself', () {
      expect(urlsIn('http://a.test/x_(y)'), ['http://a.test/x_(y)']);
      expect(urlsIn('http://a.test/x_(y)).'), ['http://a.test/x_(y)']);
    });

    test('ignores other schemes, a bare host and a scheme alone', () {
      expect(urlsIn('mailto:tm@a.test ftp://a.test/x a.test www.a.test'), []);
      expect(urlsIn('nothing to see'), []);
      expect(urlsIn('http://.'), []);
    });

    test('keeps a port and a fragment', () {
      expect(urlsIn('http://a.test:8080/x#frag'), [
        'http://a.test:8080/x#frag',
      ]);
    });
  });

  group('MarkdownLite', () {
    testWidgets('a link is underlined and opens outside the app', (t) async {
      final opened = <String>[];
      await _pump(
        t,
        MarkdownLite('read http://a.test/x.', onOpenUrl: opened.add),
      );
      final span = _links(t).single;
      expect(span.text, 'http://a.test/x');
      expect(span.style?.decoration, TextDecoration.underline);
      (span.recognizer! as TapGestureRecognizer).onTap!();
      expect(opened, ['http://a.test/x']);
    });

    testWidgets('plain text and a link stay one paragraph', (t) async {
      await _pump(t, MarkdownLite('before http://a.test/x after'));
      expect(
        find.text('before http://a.test/x after', findRichText: true),
        findsOneWidget,
      );
      expect(_links(t), hasLength(1));
    });

    testWidgets('no link span without a link', (t) async {
      await _pump(t, MarkdownLite('**bold** and `code` only'));
      expect(_links(t), isEmpty);
    });

    testWidgets('a link in **bold** or `code` stays plain text', (t) async {
      await _pump(t, MarkdownLite('**http://a.test/x** `http://b.test/y`'));
      expect(_links(t), isEmpty);
      expect(
        find.text('http://a.test/x http://b.test/y', findRichText: true),
        findsOneWidget,
      );
    });

    testWidgets('a heading and a list row keep their links', (t) async {
      await _pump(
        t,
        MarkdownLite('# Head http://a.test/h\n- row http://b.test/r'),
      );
      expect(_links(t).map((s) => s.text), [
        'http://a.test/h',
        'http://b.test/r',
      ]);
    });
  });

  group('SelectableBody', () {
    testWidgets('wraps text in a selection region when enabled', (t) async {
      await _pump(t, const SelectableBody(child: Text('words')));
      expect(find.byType(SelectableRegion), findsOneWidget);
    });

    testWidgets('leaves an editor alone when off', (t) async {
      await _pump(
        t,
        const SelectableBody(enabled: false, child: Text('words')),
      );
      expect(find.byType(SelectableRegion), findsNothing);
    });
  });

  group('read view', () {
    testWidgets('a note body is selectable and its link is a link', (t) async {
      final s = await pumpTasksApp(
        t,
        notes: [
          Note(
            uid: 'n',
            summary: 'A note',
            description: 'read http://a.test/x',
          ),
        ],
      );
      await s.openNote('n');
      await t.pumpAndSettle();
      expect(
        find.ancestor(
          of: find.text('read http://a.test/x', findRichText: true),
          matching: find.byType(SelectableRegion),
        ),
        findsWidgets,
      );
      final link = _links(t).firstWhere((s) => s.text == 'http://a.test/x');
      expect(link.recognizer, isA<TapGestureRecognizer>());
      await t.tap(_k('edit-note'));
      await t.pumpAndSettle();
      // While editing, the body is a field: no selection region of ours.
      expect(
        find.ancestor(
          of: find.text('read http://a.test/x', findRichText: true),
          matching: find.byType(SelectableRegion),
        ),
        findsNothing,
      );
    });
  });
}

void markdownExtras() {
  Future<void> pump(WidgetTester t, String md) => t.pumpWidget(
    MaterialApp(
      builder: (c, child) => FTheme(
        data: buildTheme(Brightness.light, touch: false),
        child: child!,
      ),
      home: Scaffold(body: SingleChildScrollView(child: MarkdownLite(md))),
    ),
  );

  group('markdown extras', () {
    testWidgets('a pipe table renders a header and body cells', (t) async {
      await pump(
        t,
        'Intro\n\n| Name | Qty |\n|---|--:|\n| Apple | 3 |\n| Pear | 12 |\n\nAfter',
      );
      expect(find.byKey(const Key('md-table')), findsOneWidget);
      for (final x in [
        'Name',
        'Qty',
        'Apple',
        '3',
        'Pear',
        '12',
        'Intro',
        'After',
      ]) {
        expect(find.text(x), findsOneWidget, reason: x);
      }
      final table = t.widget<Table>(find.byKey(const Key('md-table')));
      expect(table.children.length, 3);
      expect(table.children.first.children.length, 2);
    });

    testWidgets('pipes without a separator row stay text', (t) async {
      await pump(t, '| not | a table |');
      expect(find.byKey(const Key('md-table')), findsNothing);
    });

    testWidgets('italic, links and inline code in a paragraph', (t) async {
      await pump(
        t,
        'Some *slanted* and _also_ and [site](https://x.test/a) `code`',
      );
      final rich = t.widget<RichText>(find.byType(RichText).first);
      final spans = <TextSpan>[];
      rich.text.visitChildren((s) {
        if (s is TextSpan && s.text != null) spans.add(s);
        return true;
      });
      TextSpan span(String x) => spans.firstWhere((s) => s.text == x);
      expect(span('slanted').style?.fontStyle, FontStyle.italic);
      expect(span('also').style?.fontStyle, FontStyle.italic);
      expect(span('site').recognizer, isNotNull);
      expect(span('code').style?.fontFamily, isNotNull);
    });

    testWidgets('rules: three marks, never a lone --', (t) async {
      await pump(t, 'a\n\n---\n\n***\n\n___\n\n--\n\nb');
      expect(find.byKey(const Key('md-rule')), findsNWidgets(3));
      expect(find.text('--'), findsOneWidget);
    });

    testWidgets('ordered, nested and task lists', (t) async {
      await pump(
        t,
        '1. one\n2. two\n- top\n  - nested\n    - deeper\n- [ ] todo\n- [x] done',
      );
      expect(find.text('1.'), findsOneWidget);
      expect(find.text('2.'), findsOneWidget);
      double left(String x) => t.getTopLeft(find.text(x)).dx;
      expect(left('nested'), greaterThan(left('top')));
      expect(left('deeper'), greaterThan(left('nested')));
      expect(find.byKey(const Key('md-task-open')), findsOneWidget);
      expect(find.byKey(const Key('md-task-done')), findsOneWidget);
      expect(find.text('todo'), findsOneWidget);
    });

    testWidgets('blockquote with inner markdown', (t) async {
      await pump(t, '> quoted **bold**\n> more\n\nafter');
      expect(find.byKey(const Key('md-quote')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('md-quote')),
          matching: find.text('quoted bold more', findRichText: true),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a fenced code block keeps its text unparsed', (t) async {
      await pump(
        t,
        'before\n\n```dart\nfinal a = **x**;\n  indented\n```\n\nafter',
      );
      final code = find.descendant(
        of: find.byKey(const Key('md-code')),
        matching: find.byType(Text),
      );
      expect(t.widget<Text>(code).data, 'final a = **x**;\n  indented');
      expect(find.text('after'), findsOneWidget);
    });

    testWidgets('strikethrough, escapes, images and hard breaks', (t) async {
      await pump(
        t,
        '~~gone~~ \\*not italic\\* ![alt words](http://x.test/i.png)\n'
        'line one  \nline two',
      );
      final spans = <TextSpan>[];
      for (final w in t.widgetList<RichText>(find.byType(RichText))) {
        w.text.visitChildren((s) {
          if (s is TextSpan && s.text != null) spans.add(s);
          return true;
        });
      }
      expect(
        spans.firstWhere((s) => s.text == 'gone').style?.decoration,
        TextDecoration.lineThrough,
      );
      final all = spans.map((s) => s.text).join();
      expect(all, contains('*not italic*'));
      expect(all, contains('alt words'));
      expect(all, isNot(contains('i.png')));
      expect(all, contains('line one\nline two'));
    });

    testWidgets('soft line breaks join with a space; h1 to h4', (t) async {
      await pump(t, '# H1\n## H2\n### H3\n#### H4\n\nsoft\nbreak');
      for (final h in ['H1', 'H2', 'H3', 'H4']) {
        expect(find.text(h), findsOneWidget);
      }
      expect(find.text('soft break'), findsOneWidget);
    });

    testWidgets('raw HTML stays plain text', (t) async {
      await pump(t, '<b>not bold</b> <script>x</script>');
      expect(find.textContaining('<b>not bold</b>'), findsOneWidget);
    });

    testWidgets('thousands of > do not build a deep tree', (t) async {
      await pump(t, '${'>' * 5000} deep');
      expect(t.takeException(), isNull);
      expect(find.byKey(const Key('md-quote')).evaluate().length, lessThan(8));
    });

    testWidgets('a long run of ![ renders quickly', (t) async {
      final sw = Stopwatch()..start();
      await pump(t, '![' * 50000);
      expect(t.takeException(), isNull);
      expect(sw.elapsedMilliseconds, lessThan(5000));
    });

    testWidgets('a one-column | x then --- is not a table', (t) async {
      await pump(t, '| x\n---\n');
      expect(find.byKey(const Key('md-table')), findsNothing);
      await pump(t, '| a | b |\n|---|---|\n| 1 | 2 |');
      expect(find.byKey(const Key('md-table')), findsOneWidget);
    });

    testWidgets('a trailing backslash stays unless it breaks a line', (
      t,
    ) async {
      await pump(t, 'ends with \\');
      expect(find.text('ends with \\'), findsOneWidget);
      await pump(t, 'one\\\ntwo');
      expect(find.text('one\ntwo'), findsOneWidget);
    });

    testWidgets('mailto links are tappable', (t) async {
      final opened = <String>[];
      await t.pumpWidget(
        MaterialApp(
          builder: (c, child) => FTheme(
            data: buildTheme(Brightness.light, touch: false),
            child: child!,
          ),
          home: Scaffold(
            body: MarkdownLite(
              '[mail me](mailto:a@b.test)',
              onOpenUrl: opened.add,
            ),
          ),
        ),
      );
      final span = _links(t).single;
      expect(span.text, 'mail me');
      (span.recognizer! as TapGestureRecognizer).onTap!();
      expect(opened, ['mailto:a@b.test']);
    });
  });
}
