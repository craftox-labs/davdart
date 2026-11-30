import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:davdart/davdart.dart';
import 'package:davdart/mcp_server.dart';
import 'package:mcp_dart/mcp_dart.dart' hide Task;
import 'package:test/test.dart';

import '../bin/davdart.dart';
import 'support/fake_caldav.dart';
import 'support/fake_dav_server.dart';

void main() {
  late FakeCalDav fake;
  late Directory dir;
  late String hist;

  setUp(() {
    fake = FakeCalDav();
    dir = Directory.systemTemp.createTempSync('actcli');
    hist = '${dir.path}/h.jsonl';
    addTearDown(() => dir.deleteSync(recursive: true));
  });

  group('cli', () {
    late StringBuffer out, err;
    Future<int> cli(List<String> args) {
      out = StringBuffer();
      err = StringBuffer();
      return runCli(
        args,
        config: {
          'url': FakeCalDav.collection.toString(),
          'user': 'u',
          'password': 'p',
        },
        env: {'DAVDART_HISTORY': hist},
        out: out,
        err: err,
        readStdin: () async => '',
        httpClient: fake.client,
      );
    }

    Future<dynamic> jcli(List<String> args) async {
      expect(await cli([...args, '--json']), 0, reason: '$err');
      return jsonDecode(out.toString());
    }

    test('history lists sentences with actor; filters; revert', () async {
      final c = await jcli(['create', 'Job', '--kind', 'task', '--as', 'cod']);
      final uid = c['item']['uid'] as String;
      await cli(['status', uid, 'doing', '--as', 'claude', '--agent']);
      await cli(['due', uid, '2026-12-03', '--as', 'tm']);

      var h = await jcli(['history', uid]);
      expect(
        [for (final e in h['entries']) e['sentence']],
        [
          'tm set due to 2026-12-03',
          'claude changed status from todo to doing',
          'cod created this task',
        ],
      );
      expect(h['entries'][1]['actorKind'], 'agent');
      h = await jcli(['history', '--actor', 'claude']);
      expect(h['count'], 1);
      h = await jcli(['history', '--limit', '1']);
      expect(h['count'], 1);

      expect(await cli(['history', uid]), 0);
      expect(out.toString(), contains('tm set due to 2026-12-03'));

      final id = h['entries'].single['id'] as String;
      expect(await cli(['revert', id, '--as', 'tm']), 0, reason: '$err');
      expect((await jcli(['get', uid]))['due'], isNull);
      // the status entry is untouched by the due revert; change status
      // again, then the old entry conflicts
      await cli(['status', uid, 'blocked', '--as', 'tm']);
      final old = ((await jcli(['history', uid, '--limit', '10']))['entries']
              as List)
          .firstWhere(
              (e) => (e['sentence'] as String).contains('from todo to doing'));
      expect(await cli(['revert', old['id']]), 1);
      expect(err.toString(), contains('changed since: status is now blocked'));
      expect(await cli(['revert', old['id'], '--force']), 0);
      expect((await jcli(['get', uid]))['status'], 'todo');
    });

    test('revert is refused in read-only mode', () async {
      expect(await cli(['revert', 'x', '--read-only']), 3);
    });
  });

  group('mcp', () {
    late McpClient c;
    setUp(() async {
      final http = withHome(fake);
      final items = ItemService(CalDavClient(
        collection: FakeCalDav.collection,
        username: 'u',
        password: 'p',
        client: http,
      ));
      final server = buildMcpServer(
        items: items,
        groups: {ToolGroup.read, ToolGroup.write},
        history: HistoryLog(hist),
      );
      final c2s = StreamController<List<int>>();
      final s2c = StreamController<List<int>>();
      await server
          .connect(IOStreamTransport(stream: c2s.stream, sink: s2c.sink));
      c = McpClient(const Implementation(name: 't', version: '1'));
      await c.connect(IOStreamTransport(stream: s2c.stream, sink: c2s.sink));
      addTearDown(() async {
        await c.close();
        await server.close();
      });
    });

    Future<(bool, dynamic)> call(String n, Map<String, dynamic> a) async {
      final r = await c.callTool(CallToolRequest(name: n, arguments: a));
      final text = (r.content.single as TextContent).text;
      return (r.isError, r.isError ? text : jsonDecode(text));
    }

    test('history activity_only returns sentences; revert and conflict',
        () async {
      await call('create', {'kind': 'task', 'title': 'T', 'writer': 'bot'});
      await call('update', {'id': 'T', 'status': 'doing', 'writer': 'claude'});
      var (e, r) = await call('history', {'activity_only': true});
      expect(e, isFalse, reason: '$r');
      expect(r['entries'][0]['sentence'],
          'claude changed status from todo to doing');
      expect(r['entries'][0]['actor'], 'claude');
      expect(r['entries'][1]['sentence'], 'bot created this task');
      (e, r) = await call('history', {'actor': 'bot', 'id': 'T'});
      expect(r['count'], 1);
      // raw view still has the write log only
      (e, r) = await call('history', {});
      expect(r['entries'].every((x) => x['tool'] != 'activity'), isTrue);

      (e, r) = await call('history', {'activity_only': true, 'limit': 1});
      final id = r['entries'].single['id'];
      (e, r) = await call('update', {'id': 'T', 'status': 'blocked'});
      (e, r) = await call('revert', {'id': id, 'writer': 'tm'});
      expect(e, isFalse, reason: '$r');
      expect(r['reverted'], isFalse);
      expect(r['conflict'], 'changed since');
      (e, r) = await call('revert', {'id': id, 'force': true, 'writer': 'tm'});
      expect(r['reverted'], isTrue);
      expect((await call('get', {'id': 'T'})).$2['status'], 'todo');
    });
  });
}
