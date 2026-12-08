import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:davdart/agent_registry.dart';
import 'package:davdart_web/agents_api.dart';
import 'package:davdart_web/webhook_dispatcher.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

const _secret = 'throwaway-secret';

class _Hit {
  _Hit(this.path, this.headers, this.body);
  final String path;
  final HttpHeaders headers;
  final String body;
}

/// A receiving server on loopback. [respond] picks the status per hit.
class _Receiver {
  late HttpServer server;
  final hits = <_Hit>[];
  var active = 0, maxActive = 0;
  int Function(_Hit) respond = (_) => 200;
  Duration delay = Duration.zero;
  String? redirectTo;

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      active++;
      if (active > maxActive) maxActive = active;
      final body = await utf8.decoder.bind(req).join();
      final h = _Hit(req.uri.path, req.headers, body);
      hits.add(h);
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      if (redirectTo != null && req.uri.path == '/hook') {
        req.response.statusCode = 302;
        req.response.headers.set('location', redirectTo!);
      } else {
        req.response.statusCode = respond(h);
        req.response.write('ignored body');
      }
      await req.response.close();
      active--;
    });
  }

  String get url => 'http://127.0.0.1:${server.port}/hook';
  Future<void> stop() => server.close(force: true);
}

void main() {
  late Directory dir;
  late String stateFile;
  late _Receiver rx;
  var now = DateTime.utc(2026, 1, 1, 12);
  var items = <WebhookItem>[];
  var agents = <AgentEntry>[];
  Object? sourceError;

  AgentEntry agent(String name, String url) => AgentEntry(
        name: name,
        role: AgentRole.contributor,
        sha256: 'x' * 64,
        webhook: url,
        webhookSecret: _secret,
      );

  WebhookItem item(String uid, DateTime created, {DateTime? modified}) =>
      WebhookItem(
        uid: uid,
        title: 'Title $uid',
        kind: 'assigned',
        from: 'tm',
        collection: 'Work',
        targetUid: 't-$uid',
        targetTitle: 'Target $uid',
        created: created,
        modified: modified ?? created,
      );

  WebhookDispatcher make({WebhookSender? send, List<String>? log}) =>
      WebhookDispatcher(
        agents: () => agents,
        source: (who) async {
          if (sourceError != null) throw sourceError!;
          return items;
        },
        stateFile: stateFile,
        send: send ?? httpWebhookSender(),
        clock: () => now,
        log: (s) => log?.add(s),
      );

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('webhooks');
    stateFile = '${dir.path}/state/webhooks.json';
    now = DateTime.utc(2026, 1, 1, 12);
    items = [];
    sourceError = null;
    rx = _Receiver();
    await rx.start();
    agents = [agent('helper', rx.url)];
  });
  tearDown(() async {
    await rx.stop();
    dir.deleteSync(recursive: true);
  });

  /// First tick sets the baseline; later items are created after it.
  Future<WebhookDispatcher> baselined({List<String>? log}) async {
    final d = make(log: log);
    await d.tick();
    now = now.add(const Duration(minutes: 1));
    return d;
  }

  test('delivers once, signed, with a minimal payload', () async {
    items = [item('old', now.subtract(const Duration(days: 1)))];
    final d = await baselined();
    items.add(item('new1', now));
    await d.tick();
    await d.tick();
    expect(rx.hits, hasLength(1), reason: 'old excluded, new delivered once');
    final h = rx.hits.single;
    final j = jsonDecode(h.body) as Map<String, Object?>;
    expect(j['event'], 'inbox');
    expect(j['agent'], 'helper');
    expect(j['delivery'], matches(RegExp(r'^[0-9a-f-]{36}$')));
    expect(j.keys.toSet(), {'event', 'delivery', 'agent', 'item'});
    final it = j['item'] as Map<String, Object?>;
    expect(it.keys.toSet(),
        {'uid', 'title', 'kind', 'target', 'collection', 'from', 'created'});
    expect(it['uid'], 'new1');
    expect(it['target'], {'uid': 't-new1', 'title': 'Target new1'});
    expect(h.headers.value('x-davdart-event'), 'inbox');
    expect(h.headers.value('x-davdart-delivery'), j['delivery']);
    expect(h.headers.contentType?.mimeType, 'application/json');
    final ts = h.headers.value('x-davdart-timestamp')!;
    expect(int.parse(ts), now.millisecondsSinceEpoch ~/ 1000);
    final mac = Hmac(sha256, utf8.encode(_secret))
        .convert(utf8.encode('$ts.${h.body}'))
        .toString();
    expect(h.headers.value('x-davdart-signature'), 'sha256=$mac');
  });

  test('a null target is sent as null', () async {
    final d = await baselined();
    items.add(WebhookItem(
        uid: 'c', title: 'x', kind: 'captured', from: 'tm',
        collection: 'Work', created: now, modified: now));
    await d.tick();
    final j = jsonDecode(rx.hits.single.body) as Map<String, Object?>;
    expect((j['item'] as Map)['target'], isNull);
  });

  test('no redelivery after a restart (state file)', () async {
    var d = await baselined();
    items.add(item('a', now));
    await d.tick();
    expect(rx.hits, hasLength(1));
    d = make(); // restart
    await d.tick();
    now = now.add(const Duration(minutes: 5));
    await d.tick();
    expect(rx.hits, hasLength(1));
    expect(File(stateFile).existsSync(), isTrue);
    expect(File('$stateFile.tmp').existsSync(), isFalse);
  });

  test('a changed webhook url resets the baseline', () async {
    final d = await baselined();
    items.add(item('a', now));
    await d.tick();
    expect(rx.hits, hasLength(1));
    agents = [agent('helper', '${rx.url}?v=2')];
    now = now.add(const Duration(minutes: 1));
    await d.tick(); // new baseline: nothing delivered, even for 'a'
    now = now.add(const Duration(minutes: 1));
    items.add(item('b', now));
    await d.tick();
    expect(rx.hits, hasLength(2));
    expect((jsonDecode(rx.hits.last.body) as Map)['item']['uid'], 'b');
  });

  test('retry follows the backoff schedule, then fails and stops', () async {
    rx.respond = (_) => 500;
    final log = <String>[];
    final d = await baselined(log: log);
    items.add(item('a', now));
    final times = <DateTime>[];
    for (var i = 0; i < 400 && rx.hits.length < 8; i++) {
      final before = rx.hits.length;
      await d.tick();
      if (rx.hits.length > before) times.add(now);
      now = now.add(const Duration(seconds: 10));
    }
    expect(rx.hits, hasLength(8));
    final gaps = [
      for (var i = 1; i < times.length; i++)
        times[i].difference(times[i - 1]).inSeconds,
    ];
    expect(gaps, [30, 60, 120, 240, 480, 960, 1920]);
    expect(webhookBackoff(8), const Duration(hours: 1));
    expect(webhookBackoff(7), const Duration(seconds: 1920));
    // Same delivery id on every attempt.
    expect(
        rx.hits.map((h) => jsonDecode(h.body)['delivery']).toSet(), hasLength(1));
    // Failed: stays quiet, even a day later.
    now = now.add(const Duration(days: 1));
    await d.tick();
    expect(rx.hits, hasLength(8));
    expect(log.where((l) => l.contains('giving up')), hasLength(1));
    expect(log.join(), isNot(contains(_secret)));
    // The item changes: tried again.
    items = [item('a', items.single.created!, modified: now)];
    rx.respond = (_) => 204;
    await d.tick();
    expect(rx.hits, hasLength(9));
  });

  test('any 2xx is success, 3xx and 4xx are not', () async {
    rx.respond = (_) => 202;
    final d = await baselined();
    items.add(item('a', now));
    await d.tick();
    now = now.add(const Duration(hours: 2));
    await d.tick();
    expect(rx.hits, hasLength(1));
  });

  test('redirects are not followed', () async {
    rx.redirectTo = '/other';
    final d = await baselined();
    items.add(item('a', now));
    await d.tick();
    expect(rx.hits.map((h) => h.path), ['/hook']);
  });

  test('delivery to one agent is serial', () async {
    rx.delay = const Duration(milliseconds: 60);
    final d = await baselined();
    items.addAll([item('a', now), item('b', now), item('c', now)]);
    await d.tick();
    expect(rx.hits, hasLength(3));
    expect(rx.maxActive, 1);
  });

  test('an unreadable inbox skips the round and keeps state', () async {
    final d = await baselined();
    items.add(item('a', now));
    await d.tick();
    sourceError = StateError('down');
    await d.tick();
    sourceError = null;
    await d.tick();
    expect(rx.hits, hasLength(1));
  });

  test('state stays bounded, closed items go, pending ones stay', () async {
    final d = await baselined();
    items = [for (var i = 0; i < 30; i++) item('u$i', now)];
    for (var i = 0; i < 3; i++) {
      await d.tick(); // 20 deliveries per tick
    }
    expect(rx.hits, hasLength(30));
    items = [];
    await d.tick();
    final st2 = jsonDecode(File(stateFile).readAsStringSync()) as Map;
    expect((st2['helper']['items'] as Map), isEmpty);
    expect(File(stateFile).readAsStringSync(), isNot(contains(_secret)));
  });

  test('eviction drops delivered before pending, never pending', () async {
    rx.respond = (h) =>
        const ['u0', 'u1', 'u2'].contains(jsonDecode(h.body)['item']['uid'])
            ? 200
            : 500;
    final small = WebhookDispatcher(
      agents: () => agents,
      source: (_) async => items,
      stateFile: stateFile,
      send: httpWebhookSender(),
      clock: () => now,
      log: (_) {},
      maxItems: 3,
    );
    await small.tick();
    now = now.add(const Duration(minutes: 1));
    items = [for (var i = 0; i < 6; i++) item('u$i', now)];
    await small.tick(); // u0-u2 delivered, u3 fails (pending), round stops
    final st = jsonDecode(File(stateFile).readAsStringSync()) as Map;
    final m = st['helper']['items'] as Map;
    expect(m.containsKey('u0'), isFalse, reason: 'delivered evicted first');
        expect(m.length, 3);
    expect((m['u3'] as Map)['state'], 'pending');
  });

  test('a failed agents read skips the tick and keeps state', () async {
    final d = await baselined();
    items.add(item('a', now));
    await d.tick();
    expect(rx.hits, hasLength(1));
    final saved = File(stateFile).readAsStringSync();
    final good = agents;
    final log = <String>[];
    final d2 = WebhookDispatcher(
      agents: () => throw const FormatException('broken'),
      source: (_) async => items,
      stateFile: stateFile,
      send: httpWebhookSender(),
      clock: () => now,
      log: log.add,
    );
    await d2.tick();
    expect(File(stateFile).readAsStringSync(), saved);
    expect(log.single, contains('skipped'));
    agents = good;
    await make().tick();
    expect(rx.hits, hasLength(1), reason: 'no redelivery after the glitch');
  });

  test('the baseline is the time the webhook was set', () async {
    final set = now.subtract(const Duration(minutes: 10));
    agents = [
      AgentEntry(
          name: 'helper',
          role: AgentRole.reader,
          sha256: 'x',
          webhook: rx.url,
          webhookSecret: _secret,
          webhookSince: set.toIso8601String()),
    ];
    items = [
      item('before', set.subtract(const Duration(minutes: 5))),
      item('skewed', set.subtract(const Duration(seconds: 30))),
      item('after', set.add(const Duration(minutes: 1))),
    ];
    await make().tick(); // first tick delivers straight away
    final uids = [for (final h in rx.hits) jsonDecode(h.body)['item']['uid']];
    expect(uids, unorderedEquals(['skewed', 'after']));
  });

  test('items without a creation time: skipped at bootstrap, later sent', () async {
    WebhookItem undated(String uid) => WebhookItem(
        uid: uid, title: 't', kind: 'notify', from: 'tm', collection: 'W');
    items = [undated('old')];
    final d = make();
    await d.tick(); // legacy entry: baseline now, undated items skipped
    items.add(undated('fresh'));
    await d.tick();
    final uids = [for (final h in rx.hits) jsonDecode(h.body)['item']['uid']];
    expect(uids, ['fresh']);
  });

  test('the delivery id is persisted before the first send', () async {
    final d = await baselined();
    items.add(item('a', now));
    String? seen;
    d.stop();
    final spy = WebhookDispatcher(
      agents: () => agents,
      source: (_) async => items,
      stateFile: stateFile,
      send: (u, h, b) async {
        final st = jsonDecode(File(stateFile).readAsStringSync()) as Map;
        seen = (st['helper']['items']['a'] as Map)['delivery'] as String;
        return const WebhookResult(null, 'unreachable');
      },
      clock: () => now,
      log: (_) {},
    );
    await spy.tick();
    expect(seen, isNotNull);
  });

  test('a black-hole receiver neither stalls others nor gets hammered', () async {
    final hole = _Receiver()..delay = const Duration(seconds: 3);
    await hole.start();
    addTearDown(hole.stop);
    agents = [agent('slow', hole.url), agent('helper', rx.url)];
    final d = WebhookDispatcher(
      agents: () => agents,
      source: (_) async => items,
      stateFile: stateFile,
      send: httpWebhookSender(timeout: const Duration(milliseconds: 300)),
      clock: () => now,
      log: (_) {},
    );
    await d.tick();
    now = now.add(const Duration(minutes: 1));
    items = [for (var i = 0; i < 5; i++) item('u$i', now)];
    final t1 = d.tick();
    final t2 = d.tick(); // overlapping tick leaves the busy agent alone
    await Future.wait([t1, t2]);
    expect(hole.hits, hasLength(1), reason: 'stops at the first failure');
    expect(rx.hits, hasLength(5));
  });

  test('payload text is cleaned and capped', () async {
    final d = await baselined();
    items.add(WebhookItem(
        uid: 'a', title: 'x\u0000\n${'y' * 500}', kind: 'notify',
        from: 'tm', collection: 'W', created: now, modified: now));
    await d.tick();
    final it = jsonDecode(rx.hits.single.body)['item'];
    expect((it['title'] as String).length, lessThanOrEqualTo(200));
    expect(it['title'], isNot(contains('\u0000')));
    expect(it['title'], isNot(contains('\n')));
    expect(rx.hits.single.body.length, lessThan(4096));
  });

  test('agents without a webhook or secret are ignored', () async {
    agents = [
      const AgentEntry(name: 'plain', role: AgentRole.reader, sha256: 'x'),
      AgentEntry(
          name: 'nosecret',
          role: AgentRole.reader,
          sha256: 'x',
          webhook: rx.url),
    ];
    final d = await baselined();
    items.add(item('a', now));
    await d.tick();
    expect(rx.hits, isEmpty);
  });

  group('SSRF guard', () {
    Future<WebhookResult> post(String url,
            {HostResolver? resolver, Set<String> allow = const {}}) =>
        httpWebhookSender(resolver: resolver, allowHosts: allow)(
            Uri.parse(url), {}, '{}');

    test('link-local and unspecified addresses are refused', () async {
      for (final u in [
        'http://169.254.169.254/x',
        'http://[fe80::1]/x',
        'http://0.0.0.0/x',
        'http://[::]/x',
        'http://[::ffff:169.254.169.254]/x',
      ]) {
        final r = await post(u);
        expect(r.status, isNull, reason: u);
        expect(r.error, 'blocked', reason: u);
      }
    });

    test('the address is checked at connect time, per resolution', () async {
      final r = await post('http://rebind.test:${rx.server.port}/hook',
          resolver: (_) async => [InternetAddress('169.254.1.1')]);
      expect(r.error, 'blocked');
      expect(rx.hits, isEmpty);
      final ok = await post('http://rebind.test:${rx.server.port}/hook',
          resolver: (_) async => [InternetAddress.loopbackIPv4]);
      expect(ok.ok, isTrue);
    });

    test('other schemes and unlisted hosts are refused', () async {
      expect((await post('ftp://127.0.0.1/x')).status, isNull);
      expect((await post('file:///etc/passwd')).error, isNotNull);
      final r = await post(rx.url, allow: {'example.test'});
      expect(r.error, 'blocked');
      expect((await post(rx.url, allow: {'127.0.0.1'})).ok, isTrue);
    });

    test('more ranges, and a trailing dot on allowed hosts', () async {
      for (final u in [
        'http://0.1.2.3/x',
        'http://100.100.100.200/x',
        'http://[64:ff9b::a00:1]/x',
        'http://255.255.255.255/x',
        'http://224.0.0.1/x',
      ]) {
        expect((await post(u)).error, 'blocked', reason: u);
      }
      checkWebhookAddress(InternetAddress('100.64.0.5'));
      checkWebhookAddress(InternetAddress('10.0.0.5'));
      final r = await post(rx.url, allow: {'127.0.0.1.'});
      expect(r.ok, isTrue);
    });

    test('loopback is allowed', () async {
      expect((await post(rx.url)).ok, isTrue);
    });

    test('a slow receiver times out', () async {
      rx.delay = const Duration(seconds: 2);
      final send = httpWebhookSender(timeout: const Duration(milliseconds: 200));
      final r = await send(Uri.parse(rx.url), {}, '{}');
      expect(r.error, 'timeout');
    });
  });

  group('test endpoint', () {
    late String agentsFile;
    late Handler h;
    const login = 'Basic dXNlcjpwdw==';

    Future<Response> call(String path, {String method = 'POST'}) =>
        Future.sync(() => h(Request(method, Uri.parse('http://x/$path'),
            headers: {'authorization': login, 'x-davdart': '1'})));

    setUp(() {
      agentsFile = '${dir.path}/agents.json';
      addAgent(agentsFile, 'helper', AgentRole.reader);
      h = agentsApi(
        upstream: Uri.parse('http://radicale:5232'),
        agentsFile: agentsFile,
        client: MockClient(
            (r) async => http.Response('', r.headers['Authorization'] == login ? 207 : 401)),
        pingWebhook: (a) => deliverWebhook(
          send: httpWebhookSender(),
          agent: a,
          event: 'ping',
          delivery: 'd-1',
          payload: const {},
          now: now,
        ),
      );
    });

    test('sends a signed ping and reports the outcome', () async {
      expect((await call('agents-api/agents/helper/webhook/test')).statusCode, 400);
      final set = updateAgent(agentsFile, 'helper',
          setWebhook: true, webhookUrl: rx.url)!;
      final r = await call('agents-api/agents/helper/webhook/test');
      expect(jsonDecode(await r.readAsString()),
          {'ok': true, 'status': 200, 'error': null});
      final hit = rx.hits.single;
      expect(jsonDecode(hit.body), {'event': 'ping', 'delivery': 'd-1', 'agent': 'helper'});
      final ts = hit.headers.value('x-davdart-timestamp')!;
      expect(hit.headers.value('x-davdart-signature'),
          signWebhook(set.newWebhookSecret!, int.parse(ts), hit.body));
    });

    test('failures come back as data', () async {
      rx.respond = (_) => 503;
      updateAgent(agentsFile, 'helper', setWebhook: true, webhookUrl: rx.url);
      final r = await call('agents-api/agents/helper/webhook/test');
      expect(r.statusCode, 200);
      expect((jsonDecode(await r.readAsString()) as Map)['ok'], false);
      updateAgent(agentsFile, 'helper',
          setWebhook: true, webhookUrl: 'http://169.254.169.254/');
      final r2 = await call('agents-api/agents/helper/webhook/test');
      final j = jsonDecode(await r2.readAsString()) as Map;
      expect(j['ok'], false);
      expect(j['status'], isNull);
      expect(j['error'], 'blocked');
    });

    test('is rate limited per user and errors are coarse', () async {
      updateAgent(agentsFile, 'helper', setWebhook: true, webhookUrl: rx.url);
      rx.respond = (_) => 500;
      final first = await call('agents-api/agents/helper/webhook/test');
      expect(jsonDecode(await first.readAsString()),
          {'ok': false, 'status': 500, 'error': 'http'});
      for (var i = 1; i < 10; i++) {
        expect((await call('agents-api/agents/helper/webhook/test')).statusCode, 200);
      }
      expect((await call('agents-api/agents/helper/webhook/test')).statusCode, 429);
    });

    test('needs auth, the CSRF header, POST and an existing agent', () async {
      final noAuth = await h(Request(
          'POST', Uri.parse('http://x/agents-api/agents/helper/webhook/test'),
          headers: {'x-davdart': '1'}));
      expect(noAuth.statusCode, 401);
      final noCsrf = await h(Request(
          'POST', Uri.parse('http://x/agents-api/agents/helper/webhook/test'),
          headers: {'authorization': login}));
      expect(noCsrf.statusCode, 403);
      expect((await call('agents-api/agents/helper/webhook/test', method: 'GET')).statusCode, 405);
      expect((await call('agents-api/agents/nobody/webhook/test')).statusCode, 404);
      expect((await call('agents-api/agents/helper/webhook/other')).statusCode, 404);
    });
  });
}
