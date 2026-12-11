import 'dart:convert';

import 'package:davdart_app/data/agents_api.dart';
import 'package:davdart_app/data/note_source.dart';
import 'package:davdart_app/state/agent_snippets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final _base = Uri.parse('https://board.test/agents-api/');

HttpAgentsApi _api(
  Future<http.Response> Function(http.Request) handler, {
  Account? account = const Account('tm', 'pw'),
  Uri? base,
  List<http.Request>? seen,
}) => HttpAgentsApi(
  base: base ?? _base,
  credentials: () => account,
  client: MockClient((r) {
    seen?.add(r);
    return handler(r);
  }),
);

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  snippetTests();
  test('lastSeen parses an ISO string, and is null when absent or odd', () {
    final a = Agent.fromJson({
      'name': 'uii',
      'role': 'reader',
      'lastSeen': '2026-12-09T10:00:00.000Z',
    });
    expect(a.lastSeen, DateTime.utc(2026, 12, 9, 10));
    expect(Agent.fromJson({'name': 'a', 'lastSeen': null}).lastSeen, isNull);
    expect(Agent.fromJson({'name': 'a'}).lastSeen, isNull);
    expect(Agent.fromJson({'name': 'a', 'lastSeen': 5}).lastSeen, isNull);
    expect(Agent.fromJson({'name': 'a', 'lastSeen': 'x'}).lastSeen, isNull);
  });

  test('wake: list reads wakeExec and each agent wake kind', () async {
    final api = _api(
      (r) async => _json({
        'wakeExec': true,
        'agents': [
          {'name': 'a', 'role': 'reader', 'wake': 'exec'},
          {'name': 'b', 'role': 'reader', 'wake': 'webhook'},
          {'name': 'c', 'role': 'reader', 'wake': null},
        ],
      }),
    );
    expect(api.wakeExec, isFalse);
    final l = await api.list();
    expect(api.wakeExec, isTrue);
    expect([for (final a in l) a.wake], ['exec', 'webhook', null]);
    expect(l.first.wakesAutomatically, isTrue);
    expect(l[1].wakesAutomatically, isFalse);
    final old = _api((r) async => _json({'agents': []}));
    await old.list();
    expect(old.wakeExec, isFalse);
  });

  test(
    'spaces: parsed (null = all), scope label, sent on create and PATCH',
    () async {
      final l = [
        Agent.fromJson({'name': 'a'}),
        Agent.fromJson({'name': 'b', 'spaces': null}),
        Agent.fromJson({'name': 'c', 'spaces': []}),
        Agent.fromJson({
          'name': 'd',
          'spaces': ['/u/x/'],
        }),
        Agent.fromJson({
          'name': 'e',
          'spaces': ['/u/x/', '/u/y/'],
        }),
      ];
      expect(
        [for (final a in l) a.spaces],
        [
          null,
          null,
          [],
          ['/u/x/'],
          ['/u/x/', '/u/y/'],
        ],
      );
      expect(
        [for (final a in l) a.scopeLabel],
        ['All Spaces', 'All Spaces', 'No Spaces', '1 Space', '2 Spaces'],
      );
      final seen = <http.Request>[];
      final api = _api(
        (r) async => _json({'name': 'a', 'role': 'reader', 'token': 't'}),
        seen: seen,
      );
      await api.create('a', AgentRole.reader);
      expect(jsonDecode(seen.last.body), {'name': 'a', 'role': 'reader'});
      await api.create('a', AgentRole.reader, spaces: ['/u/x/']);
      expect(jsonDecode(seen.last.body)['spaces'], ['/u/x/']);
      await api.create('a', AgentRole.reader, spaces: []);
      expect(jsonDecode(seen.last.body)['spaces'], isEmpty);
      await api.setSpaces('a', ['/u/y/']);
      expect(seen.last.method, 'PATCH');
      expect(jsonDecode(seen.last.body), {
        'spaces': ['/u/y/'],
      });
      await api.setSpaces('a', null);
      expect(jsonDecode(seen.last.body), {'spaces': null});
    },
  );

  test('wake: setWake and testWake call the right endpoints', () async {
    final seen = <http.Request>[];
    final api = _api((r) async {
      if (r.url.path.endsWith('/wake/test')) {
        return _json({'ok': false, 'status': null, 'error': 'timeout'});
      }
      return _json({'name': 'uii', 'role': 'reader', 'wake': 'exec'});
    }, seen: seen);
    final u = await api.setWake('uii', true);
    expect(u.agent.wake, 'exec');
    expect(seen.last.method, 'PATCH');
    expect(jsonDecode(seen.last.body), {'wake': 'exec'});
    await api.setWake('uii', false);
    expect(jsonDecode(seen.last.body), {'wake': null});
    final r = await api.testWake('uii');
    expect(seen.last.method, 'POST');
    expect(seen.last.url.path, '/agents-api/agents/uii/wake/test');
    expect(r.ok, isFalse);
    expect(r.error, 'timeout');
    expect(r.message, contains('too long'));
  });

  test('every request carries Basic credentials and X-Davdart', () async {
    final seen = <http.Request>[];
    final api = _api((r) async => _json({'agents': []}), seen: seen);
    await api.list();
    final r = seen.single;
    expect(r.method, 'GET');
    expect(r.url.toString(), 'https://board.test/agents-api/agents');
    expect(
      r.headers['authorization'],
      'Basic ${base64.encode(utf8.encode('tm:pw'))}',
    );
    expect(r.headers['x-davdart'], '1');
  });

  test('list parses agents, with and without a webhook', () async {
    final api = _api(
      (r) async => _json({
        'agents': [
          {
            'name': 'claude',
            'role': 'lead',
            'created': '2026-12-01T10:00:00Z',
            'webhook': {'url': 'https://h.test/x', 'hasSecret': true},
          },
          {'name': 'bot', 'role': 'reader', 'created': 'junk', 'webhook': null},
        ],
      }),
    );
    final l = await api.list();
    expect(l.map((a) => a.name), ['claude', 'bot']);
    expect(l[0].role, AgentRole.lead);
    expect(l[0].webhookUrl, 'https://h.test/x');
    expect(l[0].webhookHasSecret, isTrue);
    expect(l[0].created, DateTime.utc(2026, 12, 1, 10));
    expect(l[1].hasWebhook, isFalse);
    expect(l[1].created, isNull);
  });

  test(
    'create posts JSON and returns the one-time token and MCP URL',
    () async {
      final seen = <http.Request>[];
      final api = _api(
        (r) async => _json({
          'name': 'a',
          'role': 'reader',
          'token': 'T',
          'mcpUrl': 'U',
        }, 201),
        seen: seen,
      );
      final g = await api.create('a', AgentRole.reader);
      expect(g.token, 'T');
      expect(g.mcpUrl, 'U');
      expect(seen.single.method, 'POST');
      expect(seen.single.headers['content-type'], contains('application/json'));
      expect(jsonDecode(seen.single.body), {'name': 'a', 'role': 'reader'});
    },
  );

  test('patch sends the role, or the webhook (null removes it)', () async {
    final seen = <http.Request>[];
    final api = _api(
      (r) async => _json({
        'name': 'a b',
        'role': 'lead',
        'webhook': {'url': 'https://h.test', 'hasSecret': true},
        'webhookSecret': 'S',
      }),
      seen: seen,
    );
    final u = await api.setRole('a b', AgentRole.lead);
    expect(seen.last.method, 'PATCH');
    expect(seen.last.url.path, '/agents-api/agents/a%20b');
    expect(jsonDecode(seen.last.body), {'role': 'lead'});
    expect(u.webhookSecret, 'S');
    await api.setWebhook('a b', 'https://h.test');
    expect(jsonDecode(seen.last.body), {
      'webhook': {'url': 'https://h.test'},
    });
    await api.setWebhook('a b', null);
    expect(jsonDecode(seen.last.body), {'webhook': null});
  });

  test('rotate and revoke', () async {
    final seen = <http.Request>[];
    final api = _api(
      (r) async =>
          r.method == 'DELETE' ? http.Response('', 204) : _json({'token': 'N'}),
      seen: seen,
    );
    expect((await api.rotate('a')).token, 'N');
    expect(seen.last.method, 'POST');
    expect(seen.last.url.path, endsWith('/agents/a/rotate'));
    await api.revoke('a');
    expect(seen.last.method, 'DELETE');
  });

  test('server errors keep their message and status', () async {
    final api = _api((r) async => _json({'error': 'name taken'}, 409));
    await expectLater(
      api.create('a', AgentRole.reader),
      throwsA(
        isA<AgentsApiException>()
            .having((e) => e.message, 'message', 'name taken')
            .having((e) => e.status, 'status', 409),
      ),
    );
    final api2 = _api((r) async => http.Response('nope', 403));
    await expectLater(
      api2.revoke('a'),
      throwsA(isA<AgentsApiException>().having((e) => e.status, 'status', 403)),
    );
  });

  test(
    'no endpoint: 404, a non-JSON page, a dead network, a file base',
    () async {
      await expectLater(
        _api((r) async => http.Response('', 404)).list(),
        throwsA(isA<AgentsUnavailable>()),
      );
      await expectLater(
        _api((r) async => http.Response('<html></html>', 200)).list(),
        throwsA(isA<AgentsUnavailable>()),
      );
      await expectLater(
        _api((r) async => throw http.ClientException('down')).list(),
        throwsA(isA<AgentsUnavailable>()),
      );
      var hit = false;
      await expectLater(
        _api((r) async {
          hit = true;
          return _json({});
        }, base: Uri.parse('file:///x/agents-api/')).list(),
        throwsA(isA<AgentsUnavailable>()),
      );
      expect(hit, isFalse);
    },
  );

  test('a known agent that 404s on an action is an ordinary error', () async {
    final api = _api((r) async => _json({'error': 'no such agent'}, 404));
    await expectLater(
      api.rotate('x'),
      throwsA(
        isA<AgentsApiException>().having(
          (e) => e is AgentsUnavailable,
          'unavailable',
          isFalse,
        ),
      ),
    );
  });

  test('without a login nothing is sent', () async {
    var hit = false;
    final api = _api((r) async {
      hit = true;
      return _json({});
    }, account: null);
    await expectLater(api.list(), throwsA(isA<AgentsApiException>()));
    expect(hit, isFalse);
  });

  test('snippets carry the URL and the token', () {
    expect(
      claudeCodeCommand('https://b/mcp', 'T'),
      'claude mcp add --transport http davdart https://b/mcp '
      '--header "Authorization: Bearer T"',
    );
    final j = jsonDecode(mcpClientJson('https://b/mcp', 'T')) as Map;
    expect(j['mcpServers']['davdart']['url'], 'https://b/mcp');
    expect(j['mcpServers']['davdart']['headers']['Authorization'], 'Bearer T');
    final c = curlCheck('https://b/mcp', 'T');
    expect(c, contains('https://b/mcp'));
    expect(c, contains('Authorization: Bearer T'));
  });

  group('testWebhook', () {
    test('posts to webhook/test and parses the result', () async {
      final seen = <http.Request>[];
      final api = _api(
        (r) async => _json({'ok': true, 'status': 204, 'error': null}),
        seen: seen,
      );
      final r = await api.testWebhook('my bot');
      expect(seen.single.method, 'POST');
      expect(
        seen.single.url.toString(),
        'https://board.test/agents-api/agents/my%20bot/webhook/test',
      );
      expect(seen.single.headers['x-davdart'], '1');
      expect(r.ok, isTrue);
      expect(r.message, contains('204'));
    });

    test('failure classes read as sentences', () async {
      for (final (body, text) in [
        ({'ok': false, 'status': 500, 'error': 'http'}, 'HTTP 500'),
        ({'ok': false, 'status': null, 'error': 'timeout'}, 'timed out'),
        ({'ok': false, 'status': null, 'error': 'blocked'}, 'not allowed'),
        (
          {'ok': false, 'status': null, 'error': 'unreachable'},
          'Could not connect',
        ),
      ]) {
        final r = await _api((_) async => _json(body)).testWebhook('bot');
        expect(r.ok, isFalse);
        expect(r.message, contains(text));
      }
    });

    test('400 (no webhook) and 429 (rate limited) throw', () async {
      await expectLater(
        _api((_) async => _json({'error': 'agent has no webhook'}, 400))
            .testWebhook('bot'),
        throwsA(
          isA<AgentsApiException>().having((e) => e.status, 'status', 400),
        ),
      );
      await expectLater(
        _api(
          (_) async =>
              _json({'error': 'too many webhook tests, try later'}, 429),
        ).testWebhook('bot'),
        throwsA(
          isA<AgentsApiException>().having(
            (e) => e.message,
            'message',
            'Rate limited, try again in a minute.',
          ),
        ),
      );
    });
  });
}

void snippetTests() {
  const url = 'https://board.test/mcp';
  const tok = 'tok-1';
  test('harness snippets are exact, built from the URL and token', () {
    List<String> texts(Harness h) => [
      for (final s in harnessSnippets(h, url, tok)) '${s.id}=${s.text}',
    ];
    expect(texts(Harness.claudeCode), [
      'claude=claude mcp add --transport http davdart https://board.test/mcp '
          '--header "Authorization: Bearer tok-1"',
    ]);
    expect(texts(Harness.maus), [
      'url=https://board.test/mcp',
      'header-name=Authorization',
      'header-value=Bearer tok-1',
    ]);
    expect(texts(Harness.other).take(3), [
      'url=https://board.test/mcp',
      'header-name=Authorization',
      'header-value=Bearer tok-1',
    ]);
    expect(harnessSnippets(Harness.other, url, tok).map((s) => s.id), [
      'url',
      'header-name',
      'header-value',
      'json',
      'curl',
    ]);
  });

  test('harness steps name the agent for Maus and avoid unverified menus', () {
    expect(harnessSteps(Harness.maus, 'uii'), contains('"uii"'));
    expect(harnessSteps(Harness.maus, 'uii'), contains("bot's MCP settings"));
    expect(harnessSteps(Harness.other, 'x'), contains('describe themselves'));
  });
}
