import 'dart:async';
import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:davdart/mcp_server.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:test/test.dart';

import '../bin/davdart.dart';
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

Future<(bool, dynamic)> call(
  McpClient c,
  String name, [
  Map<String, dynamic> args = const {},
]) async {
  final r = await c.callTool(CallToolRequest(name: name, arguments: args));
  final text = (r.content.single as TextContent).text;
  return (r.isError, r.isError ? text : jsonDecode(text));
}

void main() {
  late FakeCalDav fake;
  late ItemService items;

  McpServer server() => buildMcpServer(
    items: items,
    groups: {ToolGroup.read, ToolGroup.write},
    identity: const AgentIdentity('crx', AgentRole.contributor),
    inboxPollInterval: const Duration(milliseconds: 50),
  );

  setUp(() {
    fake = FakeCalDav();
    items = ItemService(
      CalDavClient(
        collection: FakeCalDav.collection,
        username: 'u',
        password: 'p',
        client: withHome(fake),
      ),
    );
  });

  test(
    'mcp inbox wait: empty at timeout, then wakes on a new item once',
    () async {
      final c = await connect(server());
      var (e, m) = await call(c, 'inbox', {'action': 'wait', 'timeout': 1});
      expect(e, isFalse, reason: '$m');
      expect(m['count'], 0);

      // An item for someone else does not wake crx.
      await items.addInboxItem('for tm', recipient: 'tm', from: 'x');
      (e, m) = await call(c, 'inbox', {'action': 'wait', 'timeout': 1});
      expect(m['count'], 0);

      final pending = call(c, 'inbox', {'action': 'wait', 'timeout': 10});
      await Future<void>.delayed(const Duration(milliseconds: 200));
      await items.addInboxItem('for crx', recipient: 'crx', from: 'tm');
      (e, m) = await pending;
      expect(m['count'], 1);
      expect(m['items'].single['title'], 'for crx');

      // Already shown: not returned again, even though it is still open.
      (e, m) = await call(c, 'inbox', {'action': 'wait', 'timeout': 1});
      expect(m['count'], 0);
    },
  );

  test('mcp inbox wait: items shown by list do not wake it', () async {
    await items.addInboxItem('old', recipient: 'crx', from: 'tm');
    final c = await connect(server());
    var (e, m) = await call(c, 'inbox', {'action': 'list'});
    expect(m['count'], 1);
    (e, m) = await call(c, 'inbox', {'action': 'wait', 'timeout': 1});
    expect(m['count'], 0);
  });

  test(
    'mcp inbox wait: returns an item that was open before the first wait',
    () async {
      await items.addInboxItem('waiting', recipient: 'crx', from: 'tm');
      final c = await connect(server());
      final (e, m) = await call(c, 'inbox', {'action': 'wait', 'timeout': 5});
      expect(m['count'], 1);
    },
  );

  test('mcp inbox wait does not block other calls', () async {
    final c = await connect(server());
    final pending = call(c, 'inbox', {'action': 'wait', 'timeout': 2});
    final (e, m) = await call(c, 'overview');
    expect(e, isFalse, reason: '$m');
    await pending;
  });

  test(
    'cli inbox wait: only items that arrive after the call started',
    () async {
      await items.addInboxItem('old', recipient: 'tm', from: 'x');
      final out = StringBuffer();
      Future<int> cli(List<String> a) => runCli(
        a,
        config: {
          'url': FakeCalDav.collection.toString(),
          'user': 'u',
          'password': 'p',
        },
        env: const {},
        out: out,
        err: StringBuffer(),
        readStdin: () async => '',
        httpClient: fake.client,
      );
      expect(await cli(['inbox', 'wait', '--timeout', '1', '--json']), 0);
      expect(jsonDecode(out.toString())['count'], 0);
      out.clear();
      final run = cli(['inbox', 'wait', '--timeout', '10', '--json']);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await items.addInboxItem('new', recipient: 'tm', from: 'x');
      expect(await run, 0);
      expect(jsonDecode(out.toString())['items'].single['title'], 'new');
    },
  );
}
