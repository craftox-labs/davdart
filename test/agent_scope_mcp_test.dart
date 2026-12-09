import 'dart:async';
import 'dart:convert';
import 'dart:io';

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

const _all = {ToolGroup.read, ToolGroup.write, ToolGroup.delete};

void main() {
  late FakeCalDav work, other;
  late ItemService items;
  late CollectionService cs;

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

  /// An agent "dana" whose Space list is whatever [scope] holds when called.
  Future<McpClient> agent(
    List<String>? Function() scope, {
    AgentRole role = AgentRole.lead,
  }) =>
      connect(buildMcpServer(
        items: items,
        collections: cs,
        groups: _all,
        identity: AgentIdentity('dana', role),
        spaces: scope,
      ));

  test('allowed: a listed Space works by name and by href', () async {
    final c = await agent(() => ['/dav/d/']);
    var (e, r) = await call(
        c, 'create', {'collection': 'Other', 'kind': 'note', 'title': 'B'});
    expect(e, isFalse, reason: '$r');
    expect(other.ics, hasLength(1));
    (e, r) = await call(c, 'list', {'collection': '/dav/d/'});
    expect(e, isFalse, reason: '$r');
    expect(r['items'].single['title'], 'B');
    (e, r) = await call(c, 'overview', {'collection': 'Other'});
    expect(e, isFalse, reason: '$r');
    expect(r['yourSpaces'], [
      {'name': 'Other', 'href': '/dav/d/'}
    ]);
  });

  test('refused: outside the list, for every tool that takes a collection',
      () async {
    final c = await agent(() => ['/dav/d/']);
    final id = (await items.create(ItemKind.note, 'W')).item.uid;
    for (final (tool, args) in <(String, Map<String, dynamic>)>[
      ('list', {}),
      ('overview', {}),
      ('members', {}),
      ('get', {'id': id}),
      ('create', {'kind': 'note', 'title': 'X'}),
      (
        'update',
        {
          'id': id,
          'tags_add': ['x']
        }
      ),
      ('move', {'id': id}),
      ('delete', {'id': id}),
      ('comment', {'action': 'list', 'target': id}),
      ('inbox', {'action': 'add', 'title': 'hi', 'to': 'tm'}),
      ('history', {'activity_only': true}),
    ]) {
      // by name and by href of the configured Space "Work"
      for (final coll in ['Work', '/dav/c/', 'https://fake.test/dav/c']) {
        final (e, r) = await call(c, tool, {...args, 'collection': coll});
        expect(e, isTrue, reason: '$tool $coll: $r');
        expect('$r', contains('not available'));
        expect('$r', contains('"Other"'), reason: 'names the allowed Spaces');
        expect('$r', contains('inbox'), reason: 'says how to ask');
      }
    }
    expect(work.ics, hasLength(1), reason: 'Work untouched');
    // an unknown Space is refused the same way
    final (e, r) = await call(c, 'list', {'collection': 'Nope'});
    expect(e, isTrue);
    expect('$r', contains('not available'));
  });

  test('default collection falls back to the first allowed Space', () async {
    await ItemService(CalDavClient(
            collection: Uri.parse('https://fake.test/dav/d'),
            username: 'u',
            password: 'p',
            client: multiHome(work, other)))
        .create(ItemKind.note, 'InOther');
    final c = await agent(() => ['/dav/d/', '/dav/t/']);
    var (e, r) = await call(c, 'list');
    expect(e, isFalse, reason: '$r');
    expect(r['items'].single['title'], 'InOther');
    (e, r) = await call(c, 'create', {'kind': 'note', 'title': 'N'});
    expect(e, isFalse, reason: '$r');
    expect(work.ics, isEmpty, reason: 'never the configured Work Space');
    expect(other.ics, hasLength(2));
    // when the configured Space is allowed it stays the default
    final c2 = await agent(() => ['/dav/d/', '/dav/c/']);
    (e, r) = await call(c2, 'create', {'kind': 'note', 'title': 'W'});
    expect(e, isFalse, reason: '$r');
    expect(work.ics, hasLength(1));
  });

  Future<void> leave(McpClient c, String coll, String title) async {
    final (e, r) = await call(c, 'inbox',
        {'action': 'add', 'title': title, 'to': 'dana', 'collection': coll});
    expect(e, isFalse, reason: '$r');
  }

  test('inbox list covers every allowed Space when none is given', () async {
    final c = await agent(() => ['/dav/d/', '/dav/c/']);
    await leave(c, 'Work', 'in work');
    await leave(c, 'Other', 'in other');
    var (e, r) = await call(c, 'inbox', {'action': 'list'});
    expect(e, isFalse, reason: '$r');
    expect({for (final i in r['items']) i['title']}, {'in work', 'in other'});
    expect(r['count'], 2);
    // one Space named: only that one
    (e, r) = await call(c, 'inbox', {'action': 'list', 'collection': 'Other'});
    expect({for (final i in r['items']) i['title']}, {'in other'});
    // a Space outside the list is not read
    final narrow = await agent(() => ['/dav/d/']);
    (e, r) = await call(narrow, 'inbox', {'action': 'list'});
    expect({for (final i in r['items']) i['title']}, {'in other'});
  });

  test('inbox wait polls all allowed Spaces and drops revoked ones', () async {
    var scope = <String>['/dav/d/', '/dav/c/'];
    final c = await agent(() => scope);
    await leave(c, 'Work', 'in work');
    await leave(c, 'Other', 'in other');
    var (e, r) = await call(c, 'inbox', {'action': 'wait', 'timeout': 1});
    expect(e, isFalse, reason: '$r');
    expect({for (final i in r['items']) i['title']}, {'in work', 'in other'});
    scope = ['/dav/d/'];
    (e, r) = await call(c, 'inbox', {'action': 'wait', 'timeout': 1});
    expect(e, isFalse, reason: '$r');
    expect({for (final i in r['items']) i['title']}, {'in other'});
  });

  test('inbox list for an unlimited agent still reads the default Space only',
      () async {
    final c = await agent(() => null);
    await leave(c, 'Work', 'in work');
    await leave(c, 'Other', 'in other');
    final (e, r) = await call(c, 'inbox', {'action': 'list'});
    expect(e, isFalse, reason: '$r');
    expect({for (final i in r['items']) i['title']}, {'in work'});
  });

  test('collections list and members show only allowed Spaces', () async {
    final c = await agent(() => ['/dav/d/']);
    var (e, r) = await call(c, 'collections', {'action': 'list'});
    expect(e, isFalse, reason: '$r');
    expect([for (final x in r['collections']) x['name']], ['Other']);
    (e, r) = await call(c, 'members', {});
    expect(e, isFalse, reason: '$r');
    // an inbox or comment may not point at an item of another Space
    (e, r) = await call(c, 'inbox', {
      'action': 'add',
      'title': 't',
      'to': 'tm',
      'target': 'some-uid',
      'external': true,
    });
    expect(e, isTrue);
    expect('$r', contains('external'));
    (e, r) = await call(c, 'history', {'limit': 5});
    expect(e, isFalse, reason: 'history is limited to the Space: $r');
  });

  test('legacy (no list): all Spaces, behaviour unchanged', () async {
    final c = await agent(() => null);
    var (e, r) = await call(c, 'create', {'kind': 'note', 'title': 'A'});
    expect(e, isFalse, reason: '$r');
    expect(work.ics, hasLength(1));
    (e, r) = await call(c, 'list', {'collection': 'Other'});
    expect(e, isFalse, reason: '$r');
    (e, r) = await call(c, 'collections', {'action': 'list'});
    expect(r['collections'], hasLength(3));
    (e, r) = await call(c, 'overview');
    expect(r.containsKey('yourSpaces'), isFalse);
  });

  test('empty list: no Space at all', () async {
    final c = await agent(() => []);
    for (final args in <Map<String, dynamic>>[
      {},
      {'collection': 'Work'},
      {'collection': 'Other'},
    ]) {
      final (e, r) = await call(c, 'list', args);
      expect(e, isTrue, reason: '$args');
      expect('$r', contains('no Spaces'));
    }
    final (e, r) = await call(c, 'collections', {'action': 'list'});
    expect(r['collections'], isEmpty);
    expect(e, isFalse);
  });

  test('roles still apply inside an allowed Space', () async {
    final c = await agent(() => ['/dav/d/'], role: AgentRole.reader);
    final (e, r) = await call(c, 'list', {'collection': 'Other'});
    expect(e, isFalse, reason: '$r');
    expect(
      (await c.listTools()).tools.map((t) => t.name),
      isNot(contains('create')),
    );
  });

  test('a change to the list applies on the next call (hot reload)', () async {
    var scope = <String>['/dav/d/'];
    final c = await agent(() => scope);
    expect((await call(c, 'list', {'collection': 'Work'})).$1, isTrue);
    scope = ['/dav/d/', '/dav/c/'];
    expect((await call(c, 'list', {'collection': 'Work'})).$1, isFalse);
    scope = ['/dav/c/'];
    expect((await call(c, 'list', {'collection': 'Other'})).$1, isTrue);
    scope = [];
    expect((await call(c, 'list', {'collection': 'Work'})).$1, isTrue);
  });

  test('a limited agent needs collection access: fails closed', () async {
    final c = await connect(buildMcpServer(
      items: items,
      groups: _all,
      identity: const AgentIdentity('dana', AgentRole.lead),
      spaces: () => ['/dav/c/'],
    ));
    final (e, r) = await call(c, 'list');
    expect(e, isTrue);
    expect('$r', contains('limited'));
  });

  test('revoked: the token stops working, the list does not matter', () async {
    final d = Directory.systemTemp.createTempSync('scoperev');
    addTearDown(() => d.deleteSync(recursive: true));
    final f = '${d.path}/agents.json';
    final token = addAgent(f, 'dana', AgentRole.lead, spaces: ['/dav/d/']);
    final reg = FileAgentRegistry(f);
    final srv = buildAgentHttpServer(
      (who) => buildMcpServer(
        items: items,
        collections: cs,
        groups: _all,
        identity: who,
        spaces: () => reg.spacesOf(who.name),
      ),
      registry: reg,
    );
    await srv.start();
    final http = HttpClient();
    addTearDown(() async {
      http.close(force: true);
      await srv.stop();
    });
    final url = Uri.parse('http://127.0.0.1:${srv.boundPort}/mcp');
    Future<(int, String?)> post(Map<String, Object?> body,
        {String? session}) async {
      final req = await http.postUrl(url);
      req.headers
        ..set('content-type', 'application/json')
        ..set('accept', 'application/json, text/event-stream')
        ..set('authorization', 'Bearer $token');
      if (session != null) req.headers.set('mcp-session-id', session);
      req.write(jsonEncode(body));
      final res = await req.close();
      await utf8.decodeStream(res);
      return (res.statusCode, res.headers.value('mcp-session-id'));
    }

    final (code, sid) = await post({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'initialize',
      'params': {
        'protocolVersion': '2025-03-26',
        'capabilities': {},
        'clientInfo': {'name': 't', 'version': '1'},
      },
    });
    expect(code, 200);
    expect(reg.spacesOf('dana'), ['/dav/d/']);
    revokeAgent(f, 'dana');
    final t = File(f).statSync().modified.add(const Duration(seconds: 5));
    File(f).setLastModifiedSync(t);
    final (code2, _) = await post({
      'jsonrpc': '2.0',
      'id': 2,
      'method': 'tools/call',
      'params': {
        'name': 'list',
        'arguments': {'collection': 'Other'}
      },
    }, session: sid);
    expect(code2, anyOf(401, 403));
    expect(reg.current('dana'), isNull);
    expect(reg.spacesOf('dana'), isNull);
  });
}
