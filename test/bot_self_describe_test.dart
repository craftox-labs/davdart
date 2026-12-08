import 'dart:async';
import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:davdart/mcp_server.dart';
import 'package:mcp_dart/mcp_dart.dart' hide Task;
import 'package:test/test.dart';

import 'support/fake_caldav.dart';
import 'support/fake_dav_server.dart';

void main() {
  late FakeCalDav fake;
  late CalDavClient client;
  late ItemService svc;
  var clock = DateTime.utc(2026, 11, 1, 9);
  DateTime tick() => clock = clock.add(const Duration(minutes: 1));

  Future<void> folder(
    String uid,
    String title,
    List<String> cats, [
    String? parent,
  ]) async {
    await client.putNote(
      Note(
        uid: uid,
        summary: title,
        categories: [folderTag, ...cats],
        parentUid: parent,
        created: tick(),
        lastModified: tick(),
      ),
      touch: false,
    );
  }

  setUp(() async {
    fake = FakeCalDav();
    clock = DateTime.utc(2026, 11, 1, 9);
    client = CalDavClient(
      collection: FakeCalDav.collection,
      username: 'u',
      password: 'p',
      client: withHome(fake),
    );
    svc = ItemService(client, now: tick);
    await folder('pc', 'Projects', [projectsTag]);
    await folder('p1', 'Alpha', [], 'pc');
    await folder('p2', 'Beta', [], 'pc');
    await folder('plain', 'Plain', []);
    await svc.create(ItemKind.task, 'a1', parent: 'p1', status: 'doing');
    await svc.create(
      ItemKind.task,
      'a2',
      parent: 'p1',
      status: 'review',
    );
    await svc.create(ItemKind.task, 'b1', parent: 'p2', status: 'todo');
  });

  test('overview project returns the subtree and counts by status', () async {
    final ov = await svc.overview(project: 'alpha');
    expect(ov.project!['title'], 'Alpha');
    expect(ov.project!['items'], 2);
    expect(ov.project!['byStatus'], {'doing': 1, 'review': 1});
    expect(ov.roots.map((r) => r.title).toSet(), {'a1', 'a2'});
    expect((await svc.overview(project: 'p2')).project!['byStatus'], {
      'todo': 1,
    });
    expect((await svc.overview()).project, isNull);
    for (final bad in ['Plain', 'nope', 'Projects']) {
      await expectLater(
        svc.overview(project: bad),
        throwsA(isA<ItemServiceException>()),
        reason: bad,
      );
    }
  });

  test('instructions are sent and name every status', () async {
    final server = buildMcpServer(
      items: svc,
      groups: {ToolGroup.read, ToolGroup.write},
    );
    final c2s = StreamController<List<int>>();
    final s2c = StreamController<List<int>>();
    await server.connect(IOStreamTransport(stream: c2s.stream, sink: s2c.sink));
    final c = McpClient(const Implementation(name: 't', version: '1'));
    await c.connect(IOStreamTransport(stream: s2c.stream, sink: c2s.sink));
    addTearDown(() async {
      await c.close();
      await server.close();
    });
    final text = c.getInstructions() ?? '';
    expect(text, mcpInstructions);
    for (final s in allowedStatuses) {
      expect(text, contains(s), reason: s);
    }
    final r = await c.callTool(
      CallToolRequest(name: 'overview', arguments: {'project': 'Alpha'}),
    );
    final j = jsonDecode((r.content.single as TextContent).text);
    expect(j['project']['byStatus'], {'doing': 1, 'review': 1});
  });

  test('comment by writer shows that name as the actor', () async {
    final server = buildMcpServer(
      items: svc,
      groups: {ToolGroup.read, ToolGroup.write},
    );
    final c2s = StreamController<List<int>>();
    final s2c = StreamController<List<int>>();
    await server.connect(IOStreamTransport(stream: c2s.stream, sink: s2c.sink));
    final c = McpClient(const Implementation(name: 't', version: '1'));
    await c.connect(IOStreamTransport(stream: s2c.stream, sink: c2s.sink));
    addTearDown(() async {
      await c.close();
      await server.close();
    });
    final r = await c.callTool(
      CallToolRequest(
        name: 'comment',
        arguments: {
          'action': 'add',
          'target': 'a1',
          'text': 'hi',
          'writer': 'crx',
        },
      ),
    );
    expect(r.isError, isFalse);
    final m = jsonDecode((r.content.single as TextContent).text);
    expect(m['comment']['author'], 'crx');
    expect(m['comment']['authorKind'], 'agent');
    final r2 = await c.callTool(
      CallToolRequest(
        name: 'update',
        arguments: {'id': 'a1', 'status': 'done', 'writer': 'crx'},
      ),
    );
    expect(r2.isError, isFalse);
    final feed = await svc.history(actor: 'crx');
    expect(feed, isNotEmpty);
    expect(feed.first.actorKind, 'agent');
  });
}
