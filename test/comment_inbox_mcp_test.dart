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

  McpServer server(Set<ToolGroup> g, {String? defaultWriter}) => buildMcpServer(
        items: items,
        groups: g,
        defaultWriter: defaultWriter,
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

  Future<String> mkNote(McpClient c, String title) async {
    final (e, m) = await call(c, 'create', {'kind': 'note', 'title': title});
    expect(e, isFalse, reason: '$m');
    return m['item']['uid'] as String;
  }

  test('read group can only list; write group adds the writes', () async {
    final r = await connect(server({ToolGroup.read}));
    final (e, m) = await call(r, 'comment', {'action': 'add'});
    expect(e, isTrue);
    expect(m, contains('not available'));
    final (e2, _) = await call(r, 'inbox', {'action': 'close', 'id': 'x'});
    expect(e2, isTrue);
    final (e3, l) = await call(r, 'inbox', {'action': 'list'});
    expect(e3, isFalse);
    expect(l['count'], 0);
    final tools = (await r.listTools()).tools;
    final comment = tools.firstWhere((t) => t.name == 'comment');
    expect(comment.annotations?.readOnlyHint, isTrue);
    final w = await connect(server({ToolGroup.write}));
    final wt = (await w.listTools()).tools.firstWhere(
          (t) => t.name == 'comment',
        );
    expect(wt.annotations?.readOnlyHint, isFalse);
    expect(wt.description, contains('add, edit, delete'));
  });

  test('comment add returns the comment, target and thread', () async {
    final c = await connect(server({ToolGroup.read, ToolGroup.write}));
    final n = await mkNote(c, 'Spec');
    var (e, m) = await call(c, 'comment', {
      'action': 'add',
      'target': 'Spec',
      'text': 'Please review @tm',
      'actor': 'claude',
    });
    expect(e, isFalse, reason: '$m');
    expect(m['comment']['author'], 'claude');
    expect(m['comment']['authorKind'], 'agent');
    expect(m['target']['uid'], n);
    expect(m['target']['title'], 'Spec');
    expect(m['thread'], hasLength(1));
    expect(m['notified'].single['recipient'], 'tm');

    (e, m) = await call(c, 'comment', {
      'action': 'add',
      'target': n,
      'text': 'second',
      'author_kind': 'human',
      'mentions': ['cod'],
    });
    expect(m['comment']['author'], 'tm', reason: 'no actor, no default');
    expect(m['comment']['authorKind'], 'human');
    expect(m['thread'], hasLength(2));
    expect(m['notified'].single['recipient'], 'cod');

    (e, m) = await call(c, 'comment', {'action': 'list', 'target': 'Spec'});
    expect(e, isFalse);
    expect(m['target']['uid'], n);
    expect((m['comments'] as List).map((x) => x['body']), [
      'Please review @tm',
      'second',
    ]);
  });

  test('actor falls back to the default writer', () async {
    final c = await connect(
      server({ToolGroup.write}, defaultWriter: 'Bot-One'),
    );
    final n = await mkNote(c, 'T');
    final (_, m) = await call(c, 'comment', {
      'action': 'add',
      'target': n,
      'text': 'x',
    });
    expect(m['comment']['author'], 'bot-one');
  });

  test('edit and delete are limited to the actor\'s own comments', () async {
    final c = await connect(server({ToolGroup.write}));
    final n = await mkNote(c, 'T');
    final (_, a) = await call(c, 'comment', {
      'action': 'add',
      'target': n,
      'text': 'mine',
      'actor': 'claude',
    });
    final uid = a['comment']['uid'];
    var (e, m) = await call(c, 'comment', {
      'action': 'edit',
      'id': uid,
      'text': 'x',
      'actor': 'cod',
    });
    expect(e, isTrue);
    expect(m, contains('only the author'));
    (e, m) = await call(c, 'comment', {
      'action': 'edit',
      'id': uid,
      'text': 'edited @cod',
      'actor': 'claude',
    });
    expect(e, isFalse, reason: '$m');
    expect(m['comment']['body'], 'edited @cod');
    expect(m['thread'].single['body'], 'edited @cod');
    expect(m['notified'].single['recipient'], 'cod');
    (e, m) = await call(c, 'comment', {
      'action': 'delete',
      'id': uid,
      'actor': 'cod',
    });
    expect(e, isTrue);
    (e, m) = await call(c, 'comment', {
      'action': 'delete',
      'id': uid,
      'actor': 'claude',
    });
    expect(e, isFalse, reason: '$m');
    expect(m['thread'], isEmpty);
  });

  test('dry run writes nothing; bad arguments are errors', () async {
    final c = await connect(server({ToolGroup.write}));
    final n = await mkNote(c, 'T');
    final before = fake.ics.length;
    var (e, m) = await call(c, 'comment', {
      'action': 'add',
      'target': n,
      'text': 'x @cod',
      'dry_run': true,
    });
    expect(e, isFalse, reason: '$m');
    expect(m['dryRun'], isTrue);
    expect(fake.ics, hasLength(before));
    (e, m) = await call(c, 'comment', {'action': 'add', 'target': n});
    expect(e, isTrue);
    expect(m, contains('"text" is required'));
    (e, m) = await call(
        c, 'comment', {'action': 'add', 'target': 'ghost', 'text': 'x'});
    expect(e, isTrue);
    (e, m) = await call(c, 'comment',
        {'action': 'add', 'target': n, 'text': 'x', 'author_kind': 'robot'});
    expect(e, isTrue);
  });

  test('inbox project: add with project, assign, clear', () async {
    final cl = CalDavClient(
      collection: FakeCalDav.collection,
      username: 'u',
      password: 'p',
      client: fake.client,
    );
    final t = DateTime.utc(2026, 11, 1);
    await cl.putNote(
      Note(
          uid: 'pc',
          summary: 'Projects',
          categories: [folderTag, projectsTag],
          created: t,
          lastModified: t),
      touch: false,
    );
    await cl.putNote(
      Note(
          uid: 'p1',
          summary: 'Alpha',
          categories: [folderTag],
          parentUid: 'pc',
          created: t,
          lastModified: t),
      touch: false,
    );
    final c = await connect(server({ToolGroup.read, ToolGroup.write}));
    var (e, m) = await call(c, 'inbox', {
      'action': 'add',
      'title': 'x',
      'project': 'Alpha',
    });
    expect(e, isFalse, reason: '$m');
    expect(m['item']['project'], 'p1');
    final uid = m['item']['uid'];
    (e, m) = await call(c, 'inbox', {'action': 'assign', 'id': uid});
    expect(e, isFalse, reason: '$m');
    expect(m['item'].containsKey('project'), isFalse);
    (e, m) = await call(c, 'inbox', {
      'action': 'assign',
      'id': uid,
      'project': 'p1',
    });
    expect(m['item']['project'], 'p1');
    (e, m) = await call(c, 'inbox', {
      'action': 'assign',
      'id': uid,
      'project': 'nope',
    });
    expect(e, isTrue);
    final ro = await connect(server({ToolGroup.read}));
    (e, _) = await call(ro, 'inbox', {'action': 'assign', 'id': uid});
    expect(e, isTrue);
  });

  test('inbox add, list with target and thread, close, open', () async {
    final c = await connect(server({ToolGroup.read, ToolGroup.write}));
    final n = await mkNote(c, 'Project X');
    await call(c, 'comment', {
      'action': 'add',
      'target': n,
      'text': 'context here',
      'actor': 'tm',
    });
    var (e, m) = await call(c, 'inbox', {
      'action': 'add',
      'title': 'Needs attention',
      'body': 'see project',
      'to': 'tm',
      'target': 'Project X',
      'actor': 'claude',
    });
    expect(e, isFalse, reason: '$m');
    expect(m['item']['reason'], 'notify');
    expect(m['item']['target']['title'], 'Project X');
    final uid = m['item']['uid'];

    (e, m) = await call(c, 'inbox', {'action': 'list'});
    expect(m['count'], 1, reason: 'default recipient is the actor (tm)');
    expect(m['items'].single['target']['uid'], n);
    expect(m['items'].single.containsKey('thread'), isFalse);
    (e, m) = await call(c, 'inbox', {'action': 'list', 'context': true});
    expect(m['items'].single['thread'].single['body'], 'context here');

    (e, m) = await call(c, 'inbox', {'action': 'close', 'id': uid});
    expect(m['item']['status'], 'closed');
    (e, m) = await call(c, 'inbox', {'action': 'list', 'recipient': 'tm'});
    expect(m['count'], 0);
    (e, m) = await call(c, 'inbox', {
      'action': 'list',
      'recipient': 'tm',
      'include_closed': true,
    });
    expect(m['count'], 1);
    (e, m) = await call(c, 'inbox', {'action': 'open', 'id': uid});
    expect(m['item']['status'], 'open');
    (e, m) = await call(c, 'inbox', {'action': 'list', 'recipient': 'all'});
    expect(m['count'], 1);

    // own capture
    (e, m) = await call(c, 'inbox', {'action': 'add', 'title': 'note to self'});
    expect(m['item']['reason'], 'captured');
    (e, m) = await call(c, 'inbox', {'action': 'close', 'id': 'nope'});
    expect(e, isTrue);
  });

  test('comments and inbox items are hidden from the other tools', () async {
    final c = await connect(
      server({ToolGroup.read, ToolGroup.write, ToolGroup.delete}),
    );
    final n = await mkNote(c, 'T');
    await call(c, 'comment', {'action': 'add', 'target': n, 'text': 'x @cod'});
    await call(c, 'inbox', {'action': 'add', 'title': 'cap'});
    var (_, l) = await call(c, 'list', {'folders': true});
    expect(l['total'], 1);
    (_, l) = await call(c, 'overview');
    expect(l['total'], 1);
    // deleting the target cascades
    final (e, d) = await call(c, 'delete', {'id': n});
    expect(e, isFalse, reason: '$d');
    expect(d['changes'], contains('delete 1 comment(s)'));
    final (_, i) =
        await call(c, 'inbox', {'action': 'list', 'recipient': 'cod'});
    expect(i['count'], 0);
  });

  test('history logs comment and inbox writes', () async {
    final dir = await Directory.systemTemp.createTemp('hist');
    addTearDown(() => dir.delete(recursive: true));
    final log = HistoryLog('${dir.path}/h.jsonl');
    final c = await connect(
      buildMcpServer(
        items: items,
        groups: {ToolGroup.read, ToolGroup.write},
        history: log,
      ),
    );
    final n = await mkNote(c, 'T');
    await call(c, 'comment', {'action': 'add', 'target': n, 'text': 'x'});
    await call(c, 'inbox', {'action': 'add', 'title': 'cap'});
    final tools = log.read(limit: 10).map((e) => e['tool']).toSet();
    expect(tools, containsAll(['create', 'comment.add', 'inbox.add']));
  });
}
