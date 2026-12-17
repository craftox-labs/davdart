import 'dart:async';
import 'dart:convert';

import 'package:davdart/davdart.dart';
import 'package:davdart/mcp_server.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:test/test.dart';

import 'support/fake_caldav.dart';
import 'support/fake_dav_server.dart';

Future<Map<String, dynamic>> overview(McpClient c,
    [Map<String, dynamic> args = const {}]) async {
  final r =
      await c.callTool(CallToolRequest(name: 'overview', arguments: args));
  final text = (r.content.single as TextContent).text;
  if (r.isError) throw StateError(text);
  return jsonDecode(text) as Map<String, dynamic>;
}

void main() {
  late FakeCalDav work, other;
  late ItemService items;
  late CollectionService cs;
  var n = 0;

  Future<void> put(ItemService svc, FakeCalDav f, String uid, String title,
      List<String> cats,
      [String? parent]) async {
    final cl = CalDavClient(
        collection: FakeCalDav.collection,
        username: 'u',
        password: 'p',
        client: f.client);
    final t = DateTime.utc(2026, 12, 1, 9).add(Duration(minutes: n++));
    await cl.putNote(
        Note(
            uid: uid,
            summary: title,
            categories: cats,
            parentUid: parent,
            created: t,
            lastModified: t),
        touch: false);
  }

  setUp(() {
    work = FakeCalDav();
    other = FakeCalDav();
    final h = multiHome(work, other);
    items = ItemService(CalDavClient(
        collection: FakeCalDav.collection,
        username: 'u',
        password: 'p',
        client: h));
    cs = CollectionService(
        home: Uri.parse('https://fake.test/dav/'),
        username: 'u',
        password: 'p',
        httpClient: h);
  });

  Future<McpClient> client({List<String>? Function()? spaces}) async {
    final server = buildMcpServer(
      items: items,
      collections: cs,
      groups: const {ToolGroup.read},
      spaces: spaces,
      identity: spaces == null ? null : AgentIdentity('dana', AgentRole.lead),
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
    return c;
  }

  Future<void> seed() async {
    await put(items, work, 'pc', 'Projects', [folderTag, projectsTag]);
    await put(items, work, 'p1', 'Alpha', [folderTag], 'pc');
    await put(items, work, 'p2', 'Beta', [folderTag], 'pc');
    await put(items, work, 'g', 'Guides', [folderTag]);
    await put(items, work, 'c0', 'House rules', [conventionsTag], 'g');
    await put(items, work, 'c1', 'Alpha rules', [conventionsTag], 'p1');
    await put(items, work, 'c2', 'Beta rules', [conventionsTag], 'p2');
    await put(items, work, 'x', 'Plain', ['other'], 'p1');
  }

  test('space level lists tagged notes outside projects only', () async {
    await seed();
    final o = await overview(await client());
    expect(o['conventions'], [
      {'uid': 'c0', 'title': 'House rules', 'folder': 'Guides'},
    ]);
  });

  test('project level adds that project only', () async {
    await seed();
    final o = await overview(await client(), {'project': 'Alpha'});
    expect(o['conventions'], [
      {'uid': 'c0', 'title': 'House rules', 'folder': 'Guides'},
      {
        'uid': 'c1',
        'title': 'Alpha rules',
        'folder': 'Alpha',
        'project': 'Alpha'
      },
    ]);
  });

  test('none when absent', () async {
    await put(items, work, 'g', 'Guides', [folderTag]);
    final o = await overview(await client());
    expect(o['conventions'], isEmpty);
  });

  test('respects agent Space scope', () async {
    await put(items, work, 'c0', 'Work rules', [conventionsTag]);
    final c = await client(spaces: () => ['/dav/d/']);
    final o = await overview(c, {'collection': 'Other'});
    expect(o['conventions'], isEmpty);
    expect(() => overview(c, {'collection': 'Work'}), throwsStateError);
  });
}
