import 'dart:async';
import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:davdart/mcp_server.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:test/test.dart';

import 'support/fake_caldav.dart';
import 'support/fake_dav_server.dart';

Future<McpClient> connect(McpServer server) async {
  final c2s = StreamController<List<int>>();
  final s2c = StreamController<List<int>>();
  await server.connect(IOStreamTransport(stream: c2s.stream, sink: s2c.sink));
  final client = McpClient(const Implementation(name: 't', version: '1'));
  await client.connect(IOStreamTransport(stream: s2c.stream, sink: c2s.sink));
  addTearDown(() async {
    await client.close();
    await server.close();
  });
  return client;
}

Future<(bool, dynamic)> call(McpClient c, String name,
    [Map<String, dynamic> args = const {}]) async {
  final r = await c.callTool(CallToolRequest(name: name, arguments: args));
  final text = (r.content.single as TextContent).text;
  return (r.isError, r.isError ? text : jsonDecode(text));
}

void main() {
  late FakeCalDav fake;
  late ItemService items;

  setUp(() {
    fake = FakeCalDav();
    items = ItemService(CalDavClient(
      collection: FakeCalDav.collection,
      username: 'u',
      password: 'p',
      client: withHome(fake),
    ));
  });

  McpServer server() => buildMcpServer(
        items: items,
        groups: {ToolGroup.read, ToolGroup.write},
        roster: () =>
            [(name: 'crx', role: 'lead'), (name: 'uii', role: 'reader')],
      );

  test('overview states the standard header keys', () async {
    final c = await connect(server());
    final (e, m) = await call(c, 'overview');
    expect(e, isFalse, reason: '$m');
    expect(m['noteHeaderKeys'], standardHeaderKeys.toList());
    expect(m['noteHeaderRule'], contains('tags'));
    expect(m['tree'], isNotNull);
  });

  test('create and update descriptions name the rule; instructions list keys',
      () async {
    final c = await connect(server());
    final tools = (await c.listTools()).tools;
    for (final n in ['create', 'update']) {
      final d = tools.firstWhere((t) => t.name == n).description!;
      expect(d, contains('header lines only for the standard keys'));
      expect(d, contains('members tool'));
    }
    expect(tools.any((t) => t.name == 'members'), isTrue);
    for (final k in standardHeaderKeys) {
      expect(mcpInstructions, contains(k));
    }
    expect(mcpInstructions, contains('members'));
  });

  test('members: agents plus names seen on items, no duplicates', () async {
    final c = await connect(server());
    await call(c, 'create', {
      'kind': 'task',
      'title': 'one',
      'assignee': 'dana',
      'writer': 'crx',
    });
    await call(c, 'create', {'kind': 'note', 'title': 'two', 'writer': 'zed'});
    final (e, m) = await call(c, 'members');
    expect(e, isFalse, reason: '$m');
    expect(m['agents'], [
      {'name': 'crx', 'role': 'lead'},
      {'name': 'uii', 'role': 'reader'},
    ]);
    final seen = {for (final s in m['seen']) s['name']: s['seenAs']};
    expect(seen['dana'], ['assignee']);
    expect(seen['zed'], containsAll(['writer']));
    expect(seen.containsKey('crx'), isFalse, reason: 'already an agent');
  });

  test('members without a roster still lists seen names', () async {
    final c = await connect(buildMcpServer(
        items: items, groups: {ToolGroup.read, ToolGroup.write}));
    await call(c, 'create', {'kind': 'note', 'title': 'x', 'writer': 'bob'});
    final (e, m) = await call(c, 'members');
    expect(e, isFalse, reason: '$m');
    expect(m['agents'], isEmpty);
    expect((m['seen'] as List).map((s) => s['name']), contains('bob'));
  });

  test('refusals name the fix', () async {
    final c = await connect(server());
    var (e, m) = await call(c, 'create', {
      'kind': 'note',
      'title': 'bad',
      'body': 'designer: x\n\ntext',
      'writer': 'crx',
    });
    expect(e, isTrue);
    expect(m, allOf(contains('allowed:'), contains('tags')));

    (e, m) = await call(c, 'create', {
      'kind': 'task',
      'title': 'bad',
      'assignee': 'two words',
      'writer': 'crx',
    });
    expect(e, isTrue);
    expect(m, contains('members tool'));

    (e, m) = await call(c, 'create', {
      'kind': 'event',
      'title': 'bad',
      'writer': 'crx',
    });
    expect(e, isTrue);
    expect(m, contains('pass start'));

    (e, m) = await call(c, 'create', {
      'kind': 'note',
      'title': 'ok',
      'status': 'nonsense',
      'writer': 'crx',
    });
    expect(e, isTrue);
    expect(m, contains('allowed:'));
  });
}
