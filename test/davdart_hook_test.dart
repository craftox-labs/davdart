import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

import '../bin/davdart_hook.dart';

const _secret = 'fake-secret-for-tests';

void main() {
  late Directory tmp;
  late String agentsFile, outFile, script;
  late HookServer server;
  var n = 0;

  void writeAgents(String secret) => File(agentsFile).writeAsStringSync(
        jsonEncode({
          'agents': [
            {
              'name': 'bot1',
              'role': 'reader',
              'token': 'x' * 30,
              'webhook': 'http://127.0.0.1:1/h',
              'webhookSecret': secret,
            },
          ],
        }),
      );

  Future<HookServer> start({
    Duration debounce = const Duration(milliseconds: 100),
    List<String>? execArgs,
  }) async {
    server = await HookServer.start(
      HookConfig(
        agent: 'bot1',
        agentsFile: agentsFile,
        exec: '/bin/sh',
        execArgs: execArgs ?? [script, outFile],
        port: 0,
        debounce: debounce,
      ),
      log: (_) {},
    );
    return server;
  }

  Future<int> post(
    Map<String, Object?> body, {
    String event = 'inbox',
    String? delivery,
    String secret = _secret,
    int? ts,
    String? sigOverride,
    String? rawBody,
    String path = '/hook',
  }) async {
    final raw = rawBody ?? jsonEncode(body);
    final t = '${ts ?? DateTime.now().millisecondsSinceEpoch ~/ 1000}';
    final mac = Hmac(
      sha256,
      utf8.encode(secret),
    ).convert(utf8.encode('$t.$raw'));
    final c = HttpClient();
    try {
      final r = await c.postUrl(
        Uri.parse('http://127.0.0.1:${server.port}$path'),
      );
      r.headers
        ..contentType = ContentType.json
        ..set('X-Davdart-Event', event)
        ..set('X-Davdart-Delivery', delivery ?? 'd${n++}')
        ..set('X-Davdart-Timestamp', t)
        ..set('X-Davdart-Signature', sigOverride ?? 'sha256=$mac');
      r.write(raw);
      final resp = await r.close();
      await resp.drain<void>();
      return resp.statusCode;
    } finally {
      c.close(force: true);
    }
  }

  Map<String, Object?> inbox(String uid, {String title = 'T'}) => {
        'event': 'inbox',
        'delivery': 'x',
        'agent': 'bot1',
        'item': {'uid': uid, 'title': title, 'kind': 'assigned'},
      };

  Future<String> waitOut() async {
    final f = File(outFile);
    for (var i = 0; i < 100; i++) {
      if (f.existsSync() && f.readAsStringSync().contains('---')) {
        return f.readAsStringSync();
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return f.existsSync() ? f.readAsStringSync() : '';
  }

  int runs() => '---'
      .allMatches(
        File(outFile).existsSync() ? File(outFile).readAsStringSync() : '',
      )
      .length;

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 400));

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('hook_test');
    agentsFile = '${tmp.path}/agents.json';
    outFile = '${tmp.path}/out.txt';
    script = '${tmp.path}/run.sh';
    File(script).writeAsStringSync(
      'env | grep -E "^DAVDART_" | sort >> "\$1"\nenv >> "\$1.all"\necho --- >> "\$1"\n',
    );
    writeAgents(_secret);
  });

  tearDown(() async {
    await server.close();
    tmp.deleteSync(recursive: true);
  });

  test('valid signature runs exec once with env vars', () async {
    await start();
    expect(await post(inbox('uid-1'), delivery: 'dlv1'), 200);
    final out = await waitOut();
    await settle();
    expect(runs(), 1);
    expect(out, contains('DAVDART_AGENT=bot1'));
    expect(out, contains('DAVDART_EVENT=inbox'));
    expect(out, contains('DAVDART_DELIVERY=dlv1'));
    expect(out, contains('DAVDART_ITEM_UIDS=uid-1'));
    expect(out, contains('DAVDART_ITEM_COUNT=1'));
  });

  test('bad signature gives 401 and no exec', () async {
    await start();
    expect(await post(inbox('a'), secret: 'wrong'), 401);
    expect(await post(inbox('a'), sigOverride: 'sha256=00'), 401);
    await settle();
    expect(File(outFile).existsSync(), isFalse);
  });

  test('stale timestamp gives 401', () async {
    await start();
    final old = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 1000;
    expect(await post(inbox('a'), ts: old), 401);
    await settle();
    expect(File(outFile).existsSync(), isFalse);
  });

  test('wrong agent gives 401', () async {
    await start();
    final b = inbox('a')..['agent'] = 'other';
    expect(await post(b), 401);
    await settle();
    expect(File(outFile).existsSync(), isFalse);
  });

  test('ping does nothing', () async {
    await start();
    expect(await post({'event': 'ping', 'agent': 'bot1'}, event: 'ping'), 200);
    await settle();
    expect(File(outFile).existsSync(), isFalse);
  });

  test('wrong path 404, other method 405', () async {
    await start();
    expect(await post(inbox('a'), path: '/other'), 404);
    final c = HttpClient();
    final r = await c.getUrl(Uri.parse('http://127.0.0.1:${server.port}/hook'));
    final resp = await r.close();
    expect(resp.statusCode, 405);
    c.close(force: true);
  });

  test('dedupe by delivery id', () async {
    await start();
    expect(await post(inbox('a'), delivery: 'same'), 200);
    expect(await post(inbox('b'), delivery: 'same'), 200);
    final out = await waitOut();
    await settle();
    expect(runs(), 1);
    expect(out, contains('DAVDART_ITEM_UIDS=a\n'));
  });

  test('debounce coalesces three events into one exec', () async {
    await start(debounce: const Duration(milliseconds: 500));
    for (final u in ['u1', 'u2', 'u3']) {
      expect(await post(inbox(u)), 200);
    }
    final out = await waitOut();
    await settle();
    expect(runs(), 1);
    expect(out, contains('DAVDART_ITEM_UIDS=u1,u2,u3'));
    expect(out, contains('DAVDART_ITEM_COUNT=3'));
  });

  test('hostile uid dropped', () async {
    await start();
    await post(inbox('good'));
    await post(inbox(r'$(touch /tmp/pwned);x'));
    await post(inbox('a b'));
    await post(inbox('x' * 129));
    final out = await waitOut();
    expect(out, contains('DAVDART_ITEM_UIDS=good\n'));
    expect(out, contains('DAVDART_ITEM_COUNT=1'));
  });

  test('titles never reach the exec env', () async {
    await start();
    await post(inbox('u1', title: 'SECRET-TITLE-xyz'));
    await waitOut();
    final all = File('$outFile.all').readAsStringSync();
    expect(all, isNot(contains('SECRET-TITLE-xyz')));
    expect(
      File(outFile).readAsStringSync(),
      isNot(contains('SECRET-TITLE-xyz')),
    );
  });

  test('secret is re-read after the file changes', () async {
    await start();
    expect(await post(inbox('a'), secret: 'rotated'), 401);
    writeAgents('rotated');
    expect(await post(inbox('a'), secret: 'rotated'), 200);
    expect(await post(inbox('b')), 401);
    await waitOut();
  });

  test('missing agent or secret gives 503', () async {
    await start();
    File(agentsFile).writeAsStringSync(jsonEncode({'agents': []}));
    expect(await post(inbox('a')), 503);
    File(agentsFile).deleteSync();
    expect(await post(inbox('a')), 503);
  });

  test('public bind refused without the flag', () async {
    server = await HookServer.start(
      HookConfig(
        agent: 'bot1',
        agentsFile: agentsFile,
        exec: '/bin/true',
        port: 0,
      ),
      log: (_) {},
    );
    await expectLater(
      HookServer.start(
        HookConfig(
          agent: 'bot1',
          agentsFile: agentsFile,
          exec: '/bin/true',
          host: '0.0.0.0',
          port: 0,
        ),
        log: (_) {},
      ),
      throwsArgumentError,
    );
    final ok = await HookServer.start(
      HookConfig(
        agent: 'bot1',
        agentsFile: agentsFile,
        exec: '/bin/true',
        host: '0.0.0.0',
        port: 0,
        allowPublicBind: true,
      ),
      log: (_) {},
    );
    await ok.close();
  });

  test('oversized body rejected', () async {
    await start();
    final big = jsonEncode({...inbox('a'), 'pad': 'x' * (maxBodyBytes + 10)});
    expect(await post(inbox('a'), rawBody: big), 413);
    await settle();
    expect(File(outFile).existsSync(), isFalse);
  });

  test('response is sent before the exec finishes', () async {
    File(script).writeAsStringSync('sleep 1\necho --- >> "\$1"\n');
    await start(debounce: Duration.zero);
    final sw = Stopwatch()..start();
    expect(await post(inbox('a')), 200);
    expect(sw.elapsedMilliseconds, lessThan(800));
    expect(File(outFile).existsSync(), isFalse);
    await waitOut();
  });

  test('event during a running exec triggers one more run', () async {
    File(script).writeAsStringSync(
      'sleep 1\nenv | grep ^DAVDART_ITEM_UIDS >> "\$1"\necho --- >> "\$1"\n',
    );
    await start(debounce: Duration.zero);
    await post(inbox('first'));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await post(inbox('second'));
    await server.idle;
    final out = File(outFile).readAsStringSync();
    expect(runs(), 2);
    expect(out, contains('first'));
    expect(out, contains('second'));
  });
}
