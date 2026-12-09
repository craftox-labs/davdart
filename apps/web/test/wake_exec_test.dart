import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:davdart/agent_registry.dart';
import 'package:davdart_web/agents_api.dart';
import 'package:davdart_web/webhook_dispatcher.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

const _login = 'Basic dXNlcjpwdw=='; // throwaway user:pw

WebhookItem _item(String uid, DateTime created) => WebhookItem(
      uid: uid,
      title: 'Secret title $uid',
      kind: 'assigned',
      from: 'tm',
      collection: 'Work',
      created: created,
      modified: created,
    );

void main() {
  late Directory dir;
  late String file;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('wake_exec');
    file = '${dir.path}/agents.json';
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('registry', () {
    test('wake and webhook exclude each other; old files still parse', () {
      addAgent(file, 'helper', AgentRole.contributor);
      var r = updateAgent(file, 'helper',
          setWebhook: true, webhookUrl: 'http://127.0.0.1:9/h')!;
      expect(r.entry.webhook, isNotNull);
      r = updateAgent(file, 'helper', setWake: true, wake: 'exec')!;
      expect(r.entry.wake, 'exec');
      expect(r.entry.webhook, isNull);
      expect(r.entry.webhookSecret, isNull);
      expect(r.entry.wakeSince, isNotNull);
      r = updateAgent(file, 'helper',
          setWebhook: true, webhookUrl: 'http://127.0.0.1:9/h')!;
      expect(r.entry.wake, isNull);
      expect(r.entry.webhook, isNotNull);
      r = updateAgent(file, 'helper', setWake: true, wake: null)!;
      expect(r.entry.wake, isNull);
      expect(() => updateAgent(file, 'helper', setWake: true, wake: 'sh'),
          throwsFormatException);
      expect(
          () => updateAgent(file, 'helper',
              setWake: true,
              wake: 'exec',
              setWebhook: true,
              webhookUrl: 'http://127.0.0.1:9/h'),
          throwsFormatException);
    });

    test('a file naming both wake and webhook is refused', () {
      expect(
          () => parseAgentEntries(jsonEncode({
                'agents': [
                  {
                    'name': 'helper',
                    'role': 'reader',
                    'sha256': 'a' * 64,
                    'wake': 'exec',
                    'webhook': 'http://x/h',
                  }
                ]
              })),
          throwsFormatException);
    });
  });

  group('wakeEnv', () {
    test('only validated names and uids, nothing free-text', () {
      final e = wakeEnv('maus-1', 'inbox', ['a1', 'b-2.x'])!;
      expect(e, {
        'DAVDART_AGENT': 'maus-1',
        'DAVDART_EVENT': 'inbox',
        'DAVDART_ITEM_UIDS': 'a1,b-2.x',
        'DAVDART_ITEM_COUNT': '2',
      });
      for (final bad in ['../x', 'a b', 'a;rm', r'$(id)', '', 'A/B', 'x\n']) {
        expect(wakeEnv(bad, 'inbox', const []), isNull, reason: bad);
      }
      for (final bad in ['a,b', 'a b', '../x', r'$(x)', '', 'a\nb', ';ls']) {
        expect(wakeEnv('helper', 'inbox', [bad]), isNull, reason: bad);
      }
      expect(wakeEnv('helper', 'other', const []), isNull);
    });
  });

  group('execWakeRunner', () {
    test('runs without a shell, env only, PATH and HOME inherited', () async {
      final out = '${dir.path}/out.txt';
      final script = '${dir.path}/w.sh';
      File(script).writeAsStringSync(
          '#!/bin/sh\nenv | sort > "\$1"\nexit 0\n');
      Process.runSync('chmod', ['700', script]);
      final run = execWakeRunner(script,
          args: [out],
          inherited: {'PATH': '/usr/bin:/bin', 'HOME': '/h', 'SECRET': 'no'});
      final r = await run(wakeEnv('helper', 'ping', const [])!);
      expect(r.ok, isTrue);
      final got = File(out).readAsLinesSync();
      expect(got.any((l) => l.startsWith('DAVDART_AGENT=helper')), isTrue);
      expect(got.any((l) => l == 'DAVDART_EVENT=ping'), isTrue);
      expect(got.any((l) => l.startsWith('SECRET')), isFalse);
      expect(got.any((l) => l == 'HOME=/h'), isTrue);
    });

    test('a failing program is "failed", a slow one is killed ("timeout")',
        () async {
      final fail = execWakeRunner('/bin/false');
      expect((await fail(const {})).error, 'failed');
      final slow = execWakeRunner('/bin/sleep',
          args: ['30'], timeout: const Duration(milliseconds: 200));
      expect((await slow(const {})).error, 'timeout');
      final missing = execWakeRunner('${dir.path}/nope');
      expect((await missing(const {})).error, 'failed');
    });

    test('a timeout kills the whole tree, a grandchild included', () async {
      final pidFile = '${dir.path}/child.pid';
      final script = '${dir.path}/tree.sh';
      // Ignores TERM (so the SIGKILL step is exercised) and parks a child.
      File(script).writeAsStringSync(
          "#!/bin/sh\ntrap '' TERM\nsleep 60 &\necho \$! > \"\$1\"\nwait\n");
      Process.runSync('chmod', ['700', script]);
      final run = execWakeRunner(script,
          args: [pidFile],
          timeout: const Duration(milliseconds: 500),
          killGrace: const Duration(milliseconds: 200));
      final r = await run(const {});
      expect(r.error, 'timeout');
      final pid = int.parse(File(pidFile).readAsStringSync().trim());
      bool alive() {
        try {
          final st = File('/proc/$pid/stat').readAsStringSync();
          return !st.substring(st.lastIndexOf(')') + 2).startsWith('Z');
        } on FileSystemException {
          return false;
        }
      }

      for (var i = 0; i < 40 && alive(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(alive(), isFalse, reason: 'grandchild must be gone');
    }, skip: Platform.isLinux ? null : 'needs /proc');

    test('feature is off without DAVDART_WAKE_EXEC', () {
      expect(wakeRunnerFromEnv(const {}), isNull);
      expect(wakeRunnerFromEnv(const {'DAVDART_WAKE_EXEC': ' '}), isNull);
      expect(wakeRunnerFromEnv(const {'DAVDART_WAKE_EXEC': '/bin/true'}),
          isNotNull);
    });
  });

  group('dispatcher', () {
    var now = DateTime.utc(2026, 1, 1, 12);
    var items = <WebhookItem>[];
    late List<Map<String, String>> runs;
    late List<AgentEntry> agents;

    WebhookDispatcher make(
            {WakeRunner? wake,
            bool off = false,
            Duration cooldown = Duration.zero}) =>
        WebhookDispatcher(
          agents: () => agents,
          source: (_) async => items,
          stateFile: '${dir.path}/state.json',
          send: (_, __, ___) async => const WebhookResult(200),
          wake: off
              ? null
              : wake ??
                  (env) async {
                    runs.add(env);
                    return const WebhookResult(200);
                  },
          debounce: Duration.zero,
          cooldown: cooldown,
          clock: () => now,
          log: (_) {},
        );

    setUp(() {
      now = DateTime.utc(2026, 1, 1, 12);
      items = [];
      runs = [];
      agents = [
        const AgentEntry(
            name: 'maus',
            role: AgentRole.contributor,
            sha256: 'x',
            wake: 'exec',
            wakeSince: '2026-01-01T11:00:00Z'),
      ];
    });

    test('one run for a batch of new items, ids only, none for old ones',
        () async {
      items = [_item('old', now.subtract(const Duration(days: 1)))];
      final d = make();
      await d.tick();
      await d.idle();
      expect(runs, isEmpty);
      items = [
        ...items,
        _item('n1', now.add(const Duration(minutes: 1))),
        _item('n2', now.add(const Duration(minutes: 1))),
      ];
      now = now.add(const Duration(minutes: 2));
      await d.tick();
      await d.idle();
      await d.tick();
      await d.idle();
      expect(runs, hasLength(1), reason: 'once, not per item or per tick');
      expect(runs.single, {
        'DAVDART_AGENT': 'maus',
        'DAVDART_EVENT': 'inbox',
        'DAVDART_ITEM_UIDS': 'n1,n2',
        'DAVDART_ITEM_COUNT': '2',
      });
      expect(runs.single.values.join(' '), isNot(contains('Secret')));
    });

    test('a failing run is retried with backoff, then marked failed', () async {
      var calls = 0;
      final d = make(wake: (_) async {
        calls++;
        return const WebhookResult(null, 'failed');
      });
      await d.tick();
      await d.idle();
      items = [_item('n1', now.add(const Duration(minutes: 1)))];
      now = now.add(const Duration(minutes: 2));
      await d.tick();
      await d.idle();
      expect(calls, 1);
      await d.tick();
      await d.idle();
      expect(calls, 1, reason: 'backoff not elapsed');
      for (var i = 0; i < maxWebhookAttempts + 2; i++) {
        now = now.add(const Duration(hours: 2));
        await d.tick();
      await d.idle();
      }
      expect(calls, maxWebhookAttempts, reason: 'gives up (failed state)');
    });

    test('a bad uid is dropped; the good ones still wake the agent', () async {
      final d = make();
      await d.tick();
      await d.idle();
      final t = now.add(const Duration(minutes: 1));
      items = [_item(r'x;$(id)', t), _item('good1', t), _item('good2', t)];
      now = now.add(const Duration(minutes: 2));
      await d.tick();
      await d.idle();
      expect(runs, hasLength(1));
      expect(runs.single['DAVDART_ITEM_UIDS'], 'good1,good2');
      expect(runs.single['DAVDART_ITEM_COUNT'], '2');
      await d.tick();
      await d.idle();
      expect(runs, hasLength(1), reason: 'the bad item is failed, not retried');
    });

    test('only bad uids: nothing runs', () async {
      final d = make();
      await d.tick();
      await d.idle();
      items = [_item(r'x;$(id)', now.add(const Duration(minutes: 1)))];
      now = now.add(const Duration(minutes: 2));
      await d.tick();
      await d.idle();
      expect(runs, isEmpty);
    });

    test('a long wake run does not hold up the tick or other agents',
        () async {
      final gate = Completer<void>();
      final d = make(wake: (env) async {
        await gate.future;
        runs.add(env);
        return const WebhookResult(200);
      });
      await d.tick();
      await d.idle();
      items = [_item('n1', now.add(const Duration(minutes: 1)))];
      now = now.add(const Duration(minutes: 2));
      await d.tick(); // returns while the run is still pending
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(runs, isEmpty);
      expect(d.gate.busy, contains('maus'));
      expect(d.gate.running, 1);
      gate.complete();
      await d.idle();
      expect(runs, hasLength(1));
      expect(d.gate.busy, isEmpty);
      expect(d.gate.running, 0);
    });

    Future<void> round(WebhookDispatcher d) async {
      await d.tick();
      await d.idle();
    }

    WebhookItem fresh(String uid) =>
        _item(uid, now.add(const Duration(seconds: 1)));

    test('cooldown: a burst coalesces into two runs, nothing lost', () async {
      final d = make(cooldown: const Duration(seconds: 60));
      now = now.add(const Duration(minutes: 1));
      items = [fresh('a')];
      await round(d);
      expect(runs, hasLength(1));
      for (final u in ['b', 'c', 'd']) {
        now = now.add(const Duration(seconds: 10));
        items = [...items, fresh(u)];
        await round(d);
      }
      expect(runs, hasLength(1), reason: 'inside the window');
      now = now.add(const Duration(seconds: 31));
      await round(d);
      await round(d);
      expect(runs, hasLength(2));
      expect(runs.last['DAVDART_ITEM_UIDS'], 'b,c,d');
      expect(runs.last['DAVDART_ITEM_COUNT'], '3');
    });

    test('cooldown: agents are independent', () async {
      agents = [
        ...agents,
        const AgentEntry(
            name: 'other',
            role: AgentRole.contributor,
            sha256: 'y',
            wake: 'exec',
            wakeSince: '2026-01-01T11:00:00Z'),
      ];
      final d = make(cooldown: const Duration(seconds: 60));
      now = now.add(const Duration(minutes: 1));
      items = [fresh('a')];
      await round(d);
      expect(runs.map((r) => r['DAVDART_AGENT']).toSet(), {'maus', 'other'});
      expect(runs, hasLength(2));
    });

    test('cooldown 0: every new item wakes at once', () async {
      final d = make();
      now = now.add(const Duration(minutes: 1));
      items = [fresh('a')];
      await round(d);
      items = [...items, fresh('b')];
      await round(d);
      expect(runs, hasLength(2));
      expect(runs.last['DAVDART_ITEM_UIDS'], 'b');
    });

    test('wake cooldown env: default 60, 0 disables, junk falls back', () {
      expect(wakeCooldownFromEnv(const {}), const Duration(seconds: 60));
      expect(wakeCooldownFromEnv(const {'DAVDART_WAKE_COOLDOWN_SECONDS': '0'}),
          Duration.zero);
      expect(wakeCooldownFromEnv(const {'DAVDART_WAKE_COOLDOWN_SECONDS': '5'}),
          const Duration(seconds: 5));
      expect(wakeCooldownFromEnv(const {'DAVDART_WAKE_COOLDOWN_SECONDS': 'x'}),
          const Duration(seconds: 60));
    });

    test('feature off: wake=exec agents are ignored', () async {
      final d = make(off: true);
      await d.tick();
      await d.idle();
      items = [_item('n1', now.add(const Duration(minutes: 1)))];
      now = now.add(const Duration(minutes: 2));
      await d.tick();
      await d.idle();
      expect(runs, isEmpty);
    });
  });

  group('api', () {
    Handler build({bool configured = true, List<Map<String, String>>? runs}) =>
        agentsApi(
          upstream: Uri.parse('http://radicale:5232'),
          agentsFile: file,
          client: MockClient((r) async =>
              http.Response('', r.headers['Authorization'] == _login ? 207 : 401)),
          pingWake: configured
              ? (a) async {
                  runs?.add(wakeEnv(a.name, 'ping', const [])!);
                  return a.name == 'slow'
                      ? const WebhookResult(null, 'timeout')
                      : const WebhookResult(200);
                }
              : null,
        );

    Future<Response> call(Handler h, String m, String path, [Object? body]) =>
        Future.value(h(Request(m, Uri.parse('http://app/agents-api/$path'),
            headers: {
              'X-Davdart': '1',
              'Authorization': _login,
              if (body != null) 'Content-Type': 'application/json',
            },
            body: body == null ? null : jsonEncode(body))));
    Future<Map<String, dynamic>> j(Response r) async =>
        jsonDecode(await r.readAsString()) as Map<String, dynamic>;

    test('list says whether the server can wake; wake kind per agent',
        () async {
      addAgent(file, 'helper', AgentRole.contributor);
      addAgent(file, 'hooked', AgentRole.contributor);
      updateAgent(file, 'hooked',
          setWebhook: true, webhookUrl: 'http://127.0.0.1:9/h');
      final h = build();
      var l = await j(await call(h, 'GET', 'agents'));
      expect(l['wakeExec'], isTrue);
      expect([for (final a in l['agents']) a['wake']], [null, 'webhook']);
      expect((await call(h, 'PATCH', 'agents/helper', {'wake': 'exec'})).statusCode,
          200);
      l = await j(await call(h, 'GET', 'agents'));
      expect(l['agents'][0]['wake'], 'exec');
      expect((await j(await call(h, 'PATCH', 'agents/helper', {'wake': null})))['wake'],
          isNull);
      final off = build(configured: false);
      expect((await j(await call(off, 'GET', 'agents')))['wakeExec'], isFalse);
      expect(
          (await call(off, 'PATCH', 'agents/helper', {'wake': 'exec'})).statusCode,
          400);
    });

    test('setting one kind clears the other; bad values are refused', () async {
      addAgent(file, 'hooked', AgentRole.contributor);
      updateAgent(file, 'hooked',
          setWebhook: true, webhookUrl: 'http://127.0.0.1:9/h');
      final h = build();
      var r = await j(await call(h, 'PATCH', 'agents/hooked', {'wake': 'exec'}));
      expect(r['wake'], 'exec');
      expect(r['webhook'], isNull);
      r = await j(await call(h, 'PATCH', 'agents/hooked',
          {'webhook': {'url': 'http://127.0.0.1:9/h'}}));
      expect(r['wake'], 'webhook');
      expect((await call(h, 'PATCH', 'agents/hooked', {'wake': '/bin/sh'})).statusCode,
          400);
      expect((await call(h, 'PATCH', 'agents/hooked', {'wake': 5})).statusCode,
          400);
    });

    test('hostile agent names are refused', () async {
      final h = build();
      for (final bad in ['..', 'a%20b', 'x;id', 'A..B']) {
        final r = await call(h, 'POST', 'agents/$bad/wake/test');
        expect(r.statusCode, anyOf(400, 404), reason: bad);
      }
      expect(
          (await call(h, 'POST', 'agents', {'name': r'$(id)', 'role': 'reader'}))
              .statusCode,
          400);
    });

    test('wake/test: refused while that agent is busy or the cap is reached',
        () async {
      final gate = WakeGate();
      final hold = Completer<void>();
      final h = agentsApi(
        upstream: Uri.parse('http://radicale:5232'),
        agentsFile: file,
        client: MockClient((r) async => http.Response('', 207)),
        wakeGate: gate,
        pingWake: (a) async {
          await hold.future;
          return const WebhookResult(200);
        },
      );
      addAgent(file, 'helper', AgentRole.contributor);
      addAgent(file, 'other', AgentRole.contributor);
      await call(h, 'PATCH', 'agents/helper', {'wake': 'exec'});
      await call(h, 'PATCH', 'agents/other', {'wake': 'exec'});
      final first = call(h, 'POST', 'agents/helper/wake/test');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect((await call(h, 'POST', 'agents/helper/wake/test')).statusCode, 429,
          reason: 'second test for the same agent');
      gate.busy.add('other'); // a dispatcher run for it
      expect((await call(h, 'POST', 'agents/other/wake/test')).statusCode, 429);
      gate.busy.remove('other');
      gate.running = WakeGate.maxRunning;
      expect((await call(h, 'POST', 'agents/other/wake/test')).statusCode, 429,
          reason: 'global cap');
      gate.running = 1;
      hold.complete();
      expect((await first).statusCode, 200);
      expect(gate.busy, isEmpty);
      expect(gate.running, 0);
      expect((await call(h, 'POST', 'agents/helper/wake/test')).statusCode, 200);
      expect((await call(h, 'POST', 'agents/helper/wake/test')).statusCode, 200,
          reason: 'no cooldown on the test endpoint');
    });

    test('wake/test: ok, timeout, not configured, wrong kind, rate limit',
        () async {
      final runs = <Map<String, String>>[];
      final h = build(runs: runs);
      addAgent(file, 'helper', AgentRole.contributor);
      addAgent(file, 'slow', AgentRole.contributor);
      expect((await call(h, 'POST', 'agents/helper/wake/test')).statusCode, 400);
      await call(h, 'PATCH', 'agents/helper', {'wake': 'exec'});
      await call(h, 'PATCH', 'agents/slow', {'wake': 'exec'});
      var r = await j(await call(h, 'POST', 'agents/helper/wake/test'));
      expect(r, {'ok': true, 'status': 200, 'error': null});
      expect(runs.single['DAVDART_EVENT'], 'ping');
      expect(runs.single['DAVDART_ITEM_COUNT'], '0');
      r = await j(await call(h, 'POST', 'agents/slow/wake/test'));
      expect(r['ok'], isFalse);
      expect(r['error'], 'timeout');
      expect((await call(h, 'POST', 'agents/nobody/wake/test')).statusCode, 404);
      // Server lost the setting: the entry says exec, nothing to run.
      final off = build(configured: false);
      r = await j(await call(off, 'POST', 'agents/helper/wake/test'));
      expect(r, {'ok': false, 'status': null, 'error': 'not_configured'});
      expect((await call(h, 'GET', 'agents/helper/wake/test')).statusCode, 405);
      for (var i = 0; i < 20; i++) {
        await call(h, 'POST', 'agents/helper/wake/test');
      }
      expect((await call(h, 'POST', 'agents/helper/wake/test')).statusCode, 429);
    });
  });
}
