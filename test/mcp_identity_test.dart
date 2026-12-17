import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:davdart/davdart.dart';
import 'package:davdart/mcp_server.dart';
import 'package:test/test.dart';

import '../bin/davdart.dart' show runCli;
import 'support/fake_caldav.dart';
import 'support/fake_dav_server.dart';

const _tA = 'throwaway-token-alpha-0000001';
const _tB = 'throwaway-token-bravo-0000002';
const _tC = 'throwaway-token-charlie-000003';

String _file(List<Map<String, Object?>> agents) =>
    jsonEncode({'agents': agents});

Map<String, Object?> _ag(String n, String t, String r) =>
    {'name': n, 'token': t, 'role': r};

Map<String, Object?> _agh(String n, String t, String r) =>
    {'name': n, 'sha256': hashAgentToken(t), 'role': r, 'created': 'x'};

/// Rewrites [f] and makes sure its stat changes (mtime ticks are coarse).
void _rewrite(File f, String text) {
  final before = f.statSync().modified;
  f.writeAsStringSync(text);
  var t = before;
  while (!f.statSync().modified.isAfter(before)) {
    t = t.add(const Duration(milliseconds: 20));
    f.setLastModifiedSync(t.isAfter(DateTime.now()) ? t : DateTime.now());
    if (t.isAfter(before.add(const Duration(seconds: 2)))) break;
  }
}

void main() {
  group('agents file', () {
    test('parses plain and hashed entries', () {
      final a = parseAgentEntries(_file([
        _ag('crx', _tA, 'lead'),
        _agh('cod', _tB, 'reader'),
      ]));
      expect(a.map((e) => e.name), ['crx', 'cod']);
      expect(a.first.role, AgentRole.lead);
      expect(a.first.hash, hashAgentToken(_tA));
      expect(a.first.toString(), isNot(contains(_tA)));
    });

    test('webhook fields survive role change, rotate and rewrite', () {
      final dir = Directory.systemTemp.createTempSync('reg');
      addTearDown(() => dir.deleteSync(recursive: true));
      final f = '${dir.path}/agents.json';
      final t = addAgent(f, 'a', AgentRole.reader);
      final up = updateAgent(f, 'a',
          setWebhook: true, webhookUrl: 'https://h.test/x')!;
      expect(up.newWebhookSecret, isNotNull);
      expect(setAgentRole(f, 'a', AgentRole.lead), isTrue);
      final t2 = rotateAgentToken(f, 'a')!;
      final e = readAgentEntries(f).single;
      expect(e.webhook, 'https://h.test/x');
      expect(e.webhookSecret, up.newWebhookSecret);
      expect(e.role, AgentRole.lead);
      final reg = FileAgentRegistry(f);
      expect(reg.lookup(t), isNull);
      expect(reg.lookup(t2)?.name, 'a');
      expect(rotateAgentToken(f, 'zz'), isNull);
      expect(() => checkWebhookUrl('https://u:p@h/'), throwsFormatException);
    });

    test('new agent names: reserved, leading char, caller login', () {
      for (final n in ['tm', 'all', 'maus', 'root', '-x', '.x', '_x']) {
        expect(() => checkNewAgentName(n), throwsFormatException, reason: n);
      }
      expect(() => checkNewAgentName('dana', forbid: 'Dana'),
          throwsFormatException);
      expect(checkNewAgentName('crx2'), 'crx2');
      // the loader still accepts such names in an existing file
      expect(
          parseAgentEntries(_file([_ag('tm', _tA, 'lead')])).single.name, 'tm');
    });

    void bad(String why, String text, String needle) {
      test('refuses $why', () {
        expect(
          () => parseAgentEntries(text),
          throwsA(
            isA<FormatException>()
                .having((e) => e.message, 'message', contains(needle))
                .having((e) => e.message, 'no token', isNot(contains(_tA))),
          ),
        );
      });
    }

    bad('bad JSON', '{nope', 'not valid JSON');
    bad('no agents key', '{}', 'agents');
    bad('unclean name', _file([_ag('Crx Bot', _tA, 'lead')]), 'not clean');
    bad('reserved name', _file([_ag('all', _tA, 'lead')]), 'reserved');
    bad('short token', _file([_ag('crx', 'short', 'lead')]), 'at least 24');
    bad('unknown role', _file([_ag('crx', _tA, 'admin')]), 'unknown role');
    bad('missing role', _file([_ag('crx', _tA, '')]), 'unknown role');
    bad(
      'both sha256 and token',
      _file([
        {..._agh('crx', _tA, 'lead'), 'token': _tA},
      ]),
      'either sha256 or token',
    );
    bad(
      'bad hash',
      _file([
        {'name': 'crx', 'role': 'lead', 'sha256': 'abc'},
      ]),
      'sha256 must be',
    );
    bad(
      'duplicate names',
      _file([_ag('crx', _tA, 'lead'), _ag('crx', _tB, 'lead')]),
      'duplicate name',
    );
    bad(
      'duplicate tokens (plain and hashed)',
      _file([_ag('crx', _tA, 'lead'), _agh('cod', _tA, 'lead')]),
      'token is used',
    );

    test('a bad or missing file refuses to start the registry', () {
      final d = Directory.systemTemp.createTempSync('mcpid');
      addTearDown(() => d.deleteSync(recursive: true));
      final f = File('${d.path}/t.json')
        ..writeAsStringSync(_file([_ag('crx', _tA, 'bogus')]));
      expect(
        () => FileAgentRegistry(f.path),
        throwsA(isA<FormatException>()
            .having((e) => e.message, 'm', contains('t.json'))),
      );
      expect(() => FileAgentRegistry('${d.path}/missing.json'),
          throwsA(isA<FormatException>()));
    });
  });

  group('file registry', () {
    late Directory d;
    late File f;
    final problems = <String>[];
    setUp(() {
      d = Directory.systemTemp.createTempSync('mcpid');
      addTearDown(() => d.deleteSync(recursive: true));
      f = File('${d.path}/agents.json')
        ..writeAsStringSync(_file([
          _agh('crx', _tA, 'lead'),
          _ag('cod', _tB, 'reader'),
        ]));
      problems.clear();
    });

    test('lookup by hashed and plain token; unknown is null', () {
      final r = FileAgentRegistry(f.path);
      expect(r.lookup(_tA), const AgentIdentity('crx', AgentRole.lead));
      expect(r.lookup(_tB), const AgentIdentity('cod', AgentRole.reader));
      expect(r.lookup('nope'), isNull);
      expect(r.lookup(''), isNull);
      // the stored hash is not itself a token
      expect(r.lookup(hashAgentToken(_tA)), isNull);
    });

    test('hot reload: add, role change and revoke apply without restart', () {
      final r = FileAgentRegistry(f.path);
      expect(r.lookup(_tC), isNull);
      _rewrite(
          f,
          _file([
            _agh('crx', _tA, 'contributor'),
            _agh('rdr', _tC, 'reader'),
          ]));
      expect(r.lookup(_tC)?.name, 'rdr');
      expect(r.lookup(_tA)?.role, AgentRole.contributor);
      expect(r.lookup(_tB), isNull, reason: 'removed agent');
      expect(r.current('cod'), isNull);
    });

    test('an invalid rewrite denies everyone until fixed', () {
      final r = FileAgentRegistry(f.path, onProblem: problems.add);
      _rewrite(f, '{broken');
      expect(r.lookup(_tA), isNull);
      expect(problems.single, contains('denying all'));
      _rewrite(f, _file([_agh('crx', _tA, 'lead')]));
      expect(r.lookup(_tA)?.name, 'crx');
    });

    test('concurrent adds from separate processes all survive', () async {
      final path = '${d.path}/race/agents.json';
      final runs = await Future.wait([
        for (var i = 0; i < 4; i++)
          Process.run(
            Platform.resolvedExecutable,
            ['bin/davdart.dart', 'agents', 'add', 'a$i', '--role', 'reader'],
            environment: {'DAVDART_AGENTS_FILE': path},
          ),
      ]);
      for (final r in runs) {
        expect(r.exitCode, 0, reason: '${r.stderr}');
      }
      expect(readAgentEntries(path).map((e) => e.name).toSet(),
          {'a0', 'a1', 'a2', 'a3'});
    });

    test('a rewrite converts plaintext tokens to hashes', () {
      expect(File(f.path).readAsStringSync(), contains(_tB));
      expect(setAgentRole(f.path, 'crx', AgentRole.contributor), isTrue);
      final raw = File(f.path).readAsStringSync();
      expect(raw, isNot(contains(_tB)));
      expect(raw, contains(hashAgentToken(_tB)));
      expect(FileAgentRegistry(f.path).lookup(_tB)?.name, 'cod');
      expect(d.listSync().whereType<File>().map((e) => e.path),
          everyElement(isNot(contains('.tmp'))));
    });

    test('add, list, role, revoke through the CLI helpers and runCli',
        () async {
      final path = '${d.path}/cli/agents.json';
      final env = {'DAVDART_AGENTS_FILE': path};
      Future<(int, String, String)> cli(List<String> a,
          {Map<String, String>? e}) async {
        final o = StringBuffer(), er = StringBuffer();
        final c = await runCli(a, env: e ?? env, out: o, err: er);
        return (c, '$o', '$er');
      }

      final (c1, o1, _) = await cli(['agents', 'add', 'crx', '--role', 'lead']);
      expect(c1, 0);
      final token =
          RegExp(r'shown once, not stored\): (\S+)').firstMatch(o1)![1]!;
      expect(token.length, greaterThanOrEqualTo(43), reason: '32 bytes b64url');
      expect(token, matches(RegExp(r'^[A-Za-z0-9_-]+$')));
      final raw = File(path).readAsStringSync();
      expect(raw, isNot(contains(token)), reason: 'only the hash is stored');
      expect(raw, contains(hashAgentToken(token)));
      expect(raw, contains('"created"'));
      if (!Platform.isWindows) {
        expect(File(path).statSync().mode & 0x1ff, 0x180, reason: 'mode 600');
      }
      expect(
          Directory('${d.path}/cli')
              .listSync()
              .map((e) => e.path.split('/').last)
              .toSet(),
          {'agents.json', 'agents.json.lock'},
          reason: 'no temp file left');
      expect(FileAgentRegistry(path).lookup(token)?.role, AgentRole.lead);

      final (c2, _, e2) = await cli(['agents', 'add', 'crx', '--role', 'lead']);
      expect(c2, 1);
      expect(e2, contains('already exists'));
      expect((await cli(['agents', 'add', 'x', '--role', 'admin'])).$1, 2);
      expect(
          (await cli(['agents', 'add', 'Bad Name', '--role', 'reader'])).$1, 1);

      final (_, l, _) = await cli(['agents', 'list']);
      expect(l, allOf(contains('crx'), contains('lead')));
      expect(l, isNot(contains(token)));
      expect(l, isNot(contains(hashAgentToken(token))));

      expect((await cli(['agents', 'role', 'crx', 'reader'])).$1, 0);
      expect(FileAgentRegistry(path).lookup(token)?.role, AgentRole.reader);
      expect((await cli(['agents', 'role', 'zzz', 'reader'])).$1, 1);

      // --file overrides the env default
      final other = '${d.path}/other.json';
      expect(
          (await cli([
            'agents',
            'add',
            'cod',
            '--role',
            'reader',
            '--file',
            other
          ]))
              .$1,
          0);
      expect(File(other).existsSync(), isTrue);

      expect((await cli(['agents', 'revoke', 'crx'])).$1, 0);
      expect((await cli(['agents', 'revoke', 'crx'])).$1, 1);
      expect(readAgentEntries(path), isEmpty);
      // tokens are random per add
      final (_, o3, _) = await cli(['agents', 'add', 'crx', '--role', 'lead']);
      expect(o3, isNot(contains(token)));
    });
  });

  group('identity over HTTP', () {
    late FakeCalDav fake;
    late ItemService items;
    late File log;
    late File agents;
    late StreamableMcpServerHandle http;
    late HttpClient client;
    late Uri url;

    setUp(() async {
      fake = FakeCalDav();
      items = ItemService(
        CalDavClient(
          collection: FakeCalDav.collection,
          username: 'u',
          password: 'p',
          client: withHome(fake),
        ),
      );
      final d = Directory.systemTemp.createTempSync('mcpid');
      addTearDown(() => d.deleteSync(recursive: true));
      log = File('${d.path}/history.jsonl');
      agents = File('${d.path}/agents.json')
        ..writeAsStringSync(_file([
          _agh('crx', _tA, 'lead'),
          _agh('cod', _tB, 'contributor'),
          _ag('rdr', _tC, 'reader'),
        ]));
      final history = HistoryLog(log.path);
      http = StreamableMcpServerHandle(
        buildAgentHttpServer(
          (who) => buildMcpServer(
            items: items,
            groups: {ToolGroup.read, ToolGroup.write, ToolGroup.delete},
            history: history,
            identity: who,
          ),
          registry: FileAgentRegistry(agents.path),
          gateTimeout: const Duration(milliseconds: 600),
        ),
      );
      await http.server.start();
      url = Uri.parse('http://127.0.0.1:${http.server.boundPort}/mcp');
      client = HttpClient();
      addTearDown(() async {
        client.close(force: true);
        await http.server.stop();
      });
    });

    Future<(int, Map<String, dynamic>?, HttpHeaders)> post(
      Map<String, Object?> body, {
      String? bearer,
      String? session,
      Map<String, String> headers = const {},
    }) async {
      final req = await client.postUrl(url);
      headers.forEach(req.headers.set);
      req.headers
        ..set('content-type', 'application/json')
        ..set('accept', 'application/json, text/event-stream');
      if (bearer != null) req.headers.set('authorization', 'Bearer $bearer');
      if (session != null) req.headers.set('mcp-session-id', session);
      req.write(jsonEncode(body));
      final res = await req.close();
      final text = await utf8.decodeStream(res);
      Map<String, dynamic>? json;
      try {
        json = jsonDecode(text) as Map<String, dynamic>;
      } catch (_) {}
      return (res.statusCode, json, res.headers);
    }

    var nextId = 10;
    Map<String, Object?> init() => {
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'initialize',
          'params': {
            'protocolVersion': '2025-03-26',
            'capabilities': {},
            'clientInfo': {'name': 't', 'version': '1'},
          },
        };

    Future<(String, Map<String, dynamic>)> open(String token) async {
      final (code, res, h) = await post(init(), bearer: token);
      expect(code, 200);
      final sid = h.value('mcp-session-id')!;
      await post({'jsonrpc': '2.0', 'method': 'notifications/initialized'},
          bearer: token, session: sid);
      return (sid, res!);
    }

    Future<List<String>> tools(String token, String sid) async {
      final (_, r, _) = await post(
          {'jsonrpc': '2.0', 'id': nextId++, 'method': 'tools/list'},
          bearer: token, session: sid);
      return [for (final t in r!['result']['tools']) t['name'] as String]
        ..sort();
    }

    Future<(bool, String)> callTool(String token, String sid, String name,
        Map<String, Object?> args) async {
      final (code, r, _) = await post({
        'jsonrpc': '2.0',
        'id': nextId++,
        'method': 'tools/call',
        'params': {'name': name, 'arguments': args},
      }, bearer: token, session: sid);
      expect(code, 200);
      final res = r!['result'] as Map<String, dynamic>;
      return (
        res['isError'] == true,
        (res['content'] as List).first['text'] as String
      );
    }

    test('missing or wrong token is refused', () async {
      for (final bad in [null, 'wrong', '', _tA.substring(1)]) {
        final (code, _, _) = await post(init(), bearer: bad);
        expect(code, anyOf(401, 403), reason: 'bearer=$bad');
      }
    });

    test('instructions tell the session its identity', () async {
      final (_, res) = await open(_tB);
      final text = res['result']['instructions'] as String;
      expect(text, contains('identity here is "cod" (role contributor)'));
      expect(text, contains('do not pass writer'));
    });

    test('role decides the visible tools', () async {
      final (sa, _) = await open(_tA);
      final (sb, _) = await open(_tB);
      final (sc, _) = await open(_tC);
      final lead = await tools(_tA, sa);
      final contrib = await tools(_tB, sb);
      final reader = await tools(_tC, sc);
      expect(lead, contains('delete'));
      expect(contrib, isNot(contains('delete')));
      expect(contrib, containsAll(['create', 'update', 'move']));
      expect(reader, isNot(anyOf(contains('create'), contains('delete'))));
      expect(reader, contains('overview'));
    });

    test('writes are stamped with the identity; mismatching writer refused',
        () async {
      final (sb, _) = await open(_tB);
      final (e1, m1) = await callTool(
          _tB, sb, 'create', {'kind': 'note', 'title': 'one', 'writer': 'crx'});
      expect(e1, isTrue);
      expect(m1, allOf(contains('"cod"'), contains('writer')));
      final (e2, m2) = await callTool(
          _tB, sb, 'create', {'kind': 'note', 'title': 'one', 'actor': 'tm'});
      expect(e2, isTrue, reason: m2);
      expect(m2, contains('actor'));

      final (e3, m3) = await callTool(
          _tB, sb, 'create', {'kind': 'note', 'title': 'two', 'writer': 'COD'});
      expect(e3, isFalse, reason: m3);
      final (e4, m4) =
          await callTool(_tB, sb, 'create', {'kind': 'note', 'title': 'three'});
      expect(e4, isFalse, reason: m4);

      final entries = log
          .readAsLinesSync()
          .map((l) => jsonDecode(l) as Map<String, dynamic>)
          .toList();
      expect(entries, hasLength(2), reason: 'refused calls write no log');
      expect(entries.map((e) => e['writer']), everyElement('cod'));
      final (_, h) = await callTool(
          _tB, sb, 'history', {'activity_only': true, 'actor': 'crx'});
      expect(h, isNot(contains('cod')),
          reason: 'history may filter by any actor');
      final all = (await items.list(kind: ItemKind.note)).items;
      expect(all.map((i) => i.title), containsAll(['two', 'three']));
      expect(all.map((i) => i.title), isNot(contains('one')));
    });

    test('activity trail shows the identity', () async {
      final (sb, _) = await open(_tB);
      final (e, m) =
          await callTool(_tB, sb, 'create', {'kind': 'note', 'title': 'act'});
      expect(e, isFalse, reason: m);
      final (_, h) =
          await callTool(_tB, sb, 'history', {'activity_only': true});
      expect(h, contains('cod'));
    });

    test('reader cannot call a write tool even by name', () async {
      final (sc, _) = await open(_tC);
      final (code, r, _) = await post({
        'jsonrpc': '2.0',
        'id': 99,
        'method': 'tools/call',
        'params': {
          'name': 'create',
          'arguments': {'kind': 'note', 'title': 'x'},
        },
      }, bearer: _tC, session: sc);
      expect(code == 200 ? r!['error'] ?? r['result']['isError'] : true,
          isNotNull);
      expect((await items.list(kind: ItemKind.note)).items, isEmpty);
    });

    test('a session cannot be used with another identity\'s token', () async {
      final (sa, _) = await open(_tA);
      final (sb, _) = await open(_tB);
      // B's token on A's session, and the other way round.
      final (c1, _, _) = await post(
          {'jsonrpc': '2.0', 'id': 5, 'method': 'tools/list'},
          bearer: _tB, session: sa);
      final (c2, _, _) = await post(
          {'jsonrpc': '2.0', 'id': 6, 'method': 'tools/list'},
          bearer: _tA, session: sb);
      expect(c1, anyOf(401, 403));
      expect(c2, anyOf(401, 403));
      // each still works with its own token
      expect(await tools(_tA, sa), contains('delete'));
      expect(await tools(_tB, sb), isNot(contains('delete')));
    });

    test('revoking an agent stops its open session on the next request',
        () async {
      final (sa, _) = await open(_tA);
      final (sb, _) = await open(_tB);
      expect(await tools(_tB, sb), contains('create'));
      _rewrite(
          agents,
          _file([
            _agh('crx', _tA, 'lead'),
            _ag('rdr', _tC, 'reader'),
          ]));
      final (code, _, _) = await post(
          {'jsonrpc': '2.0', 'id': 7, 'method': 'tools/list'},
          bearer: _tB, session: sb);
      expect(code, anyOf(401, 403));
      final (c2, _, _) = await post(init(), bearer: _tB);
      expect(c2, anyOf(401, 403), reason: 'no new session either');
      // the other open session is untouched, and the revoked session is gone
      expect(await tools(_tA, sa), contains('delete'));
      final (c3, _, _) = await post(
          {'jsonrpc': '2.0', 'id': 8, 'method': 'tools/list'},
          bearer: _tA, session: sb);
      expect(c3, anyOf(401, 403, 404));
    });

    test('a role change ends the old session; a new one has the new role',
        () async {
      final (sb, _) = await open(_tB);
      expect(await tools(_tB, sb), isNot(contains('delete')));
      _rewrite(
          agents,
          _file([
            _agh('crx', _tA, 'lead'),
            _agh('cod', _tB, 'lead'),
            _ag('rdr', _tC, 'reader'),
          ]));
      final (code, _, _) = await post(
          {'jsonrpc': '2.0', 'id': 9, 'method': 'tools/list'},
          bearer: _tB, session: sb);
      expect(code, anyOf(401, 403, 404));
      final (sb2, _) = await open(_tB);
      expect(await tools(_tB, sb2), contains('delete'));
    });

    test('a demoted lead cannot delete through its old session', () async {
      final (sa, _) = await open(_tA);
      final (e0, m0) =
          await callTool(_tA, sa, 'create', {'kind': 'note', 'title': 'keep'});
      expect(e0, isFalse, reason: m0);
      _rewrite(
          agents,
          _file([
            _agh('crx', _tA, 'reader'),
            _agh('cod', _tB, 'contributor'),
            _ag('rdr', _tC, 'reader'),
          ]));
      final (code, _, _) = await post({
        'jsonrpc': '2.0',
        'id': 50,
        'method': 'tools/call',
        'params': {
          'name': 'delete',
          'arguments': {'id': 'keep'},
        },
      }, bearer: _tA, session: sa);
      expect(code, anyOf(401, 403));
      final left = (await items.list(kind: ItemKind.note)).items;
      expect(left.map((i) => i.title), contains('keep'));
    });

    test('a token added to the file works without a restart', () async {
      const tD = 'throwaway-token-delta-0000004';
      expect((await post(init(), bearer: tD)).$1, anyOf(401, 403));
      _rewrite(
          agents,
          _file([
            _agh('crx', _tA, 'lead'),
            _agh('dlt', tD, 'reader'),
          ]));
      final (_, res) = await open(tD);
      expect(res['result']['instructions'], contains('"dlt"'));
    });

    test('own sid plus a bogus protocol header cannot steal the gate',
        () async {
      final (sr, _) = await open(_tC); // reader, live session
      for (var round = 0; round < 6; round++) {
        final results = await Future.wait([
          open(_tA), // lead initialises
          post({'jsonrpc': '2.0', 'id': 40, 'method': 'tools/list'},
              bearer: _tC,
              session: sr,
              headers: {'mcp-protocol-version': 'bogus-1'}),
          open(_tB), // contributor initialises
          post({'jsonrpc': '2.0', 'id': 41, 'method': 'tools/list'},
              bearer: _tC,
              session: sr,
              headers: {'mcp-protocol-version': '2026-07-28'}),
          post({'jsonrpc': '2.0', 'id': 42, 'method': 'tools/list'},
              bearer: _tC,
              session: sr,
              headers: {'mcp-protocol-version': 'bogus-2'}),
          open(_tA),
        ]);
        for (final i in [1, 3, 4]) {
          expect((results[i] as (int, Map<String, dynamic>?, HttpHeaders)).$1,
              anyOf(401, 403),
              reason: 'round $round #$i');
        }
        final names = {
          0: 'crx',
          2: 'cod',
          5: 'crx',
        };
        names.forEach((i, n) {
          final r = results[i] as (String, Map<String, dynamic>);
          expect(
              r.$2['result']['instructions'], contains('identity here is "$n"'),
              reason: 'round $round #$i');
        });
        // the new sessions have the right role, the reader's stays a reader
        final lead = results[0] as (String, Map<String, dynamic>);
        final contrib = results[2] as (String, Map<String, dynamic>);
        expect(await tools(_tA, lead.$1), contains('delete'));
        expect(await tools(_tB, contrib.$1), isNot(contains('delete')));
        expect(await tools(_tC, sr), isNot(contains('create')));
      }
    });

    test('a stalled request releases the gate after the timeout', () async {
      final sock = await Socket.connect('127.0.0.1', http.server.boundPort);
      sock.write('POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\n'
          'Authorization: Bearer $_tA\r\n'
          'Content-Type: application/json\r\n'
          'Accept: application/json, text/event-stream\r\n'
          'Content-Length: 5000\r\n\r\n{"jsonrpc"');
      await sock.flush();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final t = Stopwatch()..start();
      final (_, res) = await open(_tB); // waits for the gate, then succeeds
      expect(res['result']['instructions'], contains('"cod"'));
      expect(t.elapsedMilliseconds, greaterThan(300),
          reason: 'was held until the timeout');
      // the stalled socket was destroyed by the server
      await sock.drain<void>().timeout(const Duration(seconds: 3),
          onTimeout: () => fail('stalled socket still open'));
      sock.destroy();
    });

    test('comments: delete needs the delete group; author is always agent',
        () async {
      final (sa, _) = await open(_tA);
      final (sb, _) = await open(_tB);
      final (e0, m0) = await callTool(
          _tA, sa, 'create', {'kind': 'note', 'title': 'thread'});
      expect(e0, isFalse, reason: m0);
      final (e1, m1) = await callTool(_tB, sb, 'comment', {
        'action': 'add',
        'target': 'thread',
        'text': 'hello',
        'author_kind': 'human',
      });
      expect(e1, isFalse, reason: m1);
      expect(m1, isNot(contains('"human"')));
      expect(m1, contains('"agent"'));
      final cid = (jsonDecode(m1) as Map)['thread'][0]['id'] ??
          (jsonDecode(m1) as Map)['comment']['uid'];
      final (e2, m2) = await callTool(
          _tB, sb, 'comment', {'action': 'delete', 'id': cid as String});
      expect(e2, isTrue);
      expect(m2, anyOf(contains('not available'), contains('enum')));
    });

    test('interleaved concurrent sessions keep their own identities', () async {
      final sessions = await Future.wait([
        for (var i = 0; i < 12; i++) open(i.isEven ? _tA : _tB),
      ]);
      for (var i = 0; i < sessions.length; i++) {
        final who = i.isEven ? 'crx' : 'cod';
        expect(sessions[i].$2['result']['instructions'] as String,
            contains('identity here is "$who"'),
            reason: 'session $i');
      }
      await Future.wait([
        for (var i = 0; i < sessions.length; i++)
          callTool(i.isEven ? _tA : _tB, sessions[i].$1, 'create',
              {'kind': 'note', 'title': 'n$i'}),
      ]);
      final byTitle = {
        for (final l in log.readAsLinesSync())
          (jsonDecode(l) as Map)['args']['title']:
              (jsonDecode(l) as Map)['writer']
      };
      expect(byTitle, hasLength(12));
      byTitle.forEach((t, w) {
        final i = int.parse((t as String).substring(1));
        expect(w, i.isEven ? 'crx' : 'cod', reason: t);
      });
    });
  });

  group('single token mode is unchanged', () {
    test('buildHttpServer needs no identity', () {
      final s = buildHttpServer(() => throw UnimplementedError(), token: 'x');
      expect(s, isNotNull);
    });
  });
}

/// Keeps the server type out of the test signatures.
class StreamableMcpServerHandle {
  StreamableMcpServerHandle(this.server);
  final dynamic server;
}
