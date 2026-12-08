import 'dart:io';

import 'package:davdart/agent_registry.dart';
import 'package:test/test.dart';

import '../bin/davdart.dart';

void main() {
  test('agents webhook sets, shows the secret once, and removes', () async {
    final d = Directory.systemTemp.createTempSync('hookcli');
    addTearDown(() => d.deleteSync(recursive: true));
    final path = '${d.path}/agents.json';
    final env = {'DAVDART_AGENTS_FILE': path};
    Future<(int, String, String)> cli(List<String> a) async {
      final o = StringBuffer(), er = StringBuffer();
      final c = await runCli(a, env: env, out: o, err: er);
      return (c, '$o', '$er');
    }

    expect((await cli(['agents', 'add', 'helper', '--role', 'reader'])).$1, 0);
    final (c, o, _) =
        await cli(['agents', 'webhook', 'helper', 'http://127.0.0.1:8830/hook']);
    expect(c, 0);
    final secret = RegExp(r'once\): (\S+)').firstMatch(o)![1]!;
    final e = readAgentEntries(path).single;
    expect(e.webhook, 'http://127.0.0.1:8830/hook');
    expect(e.webhookSecret, secret);
    expect(e.webhookSince, isNotNull);
    expect((await cli(['agents', 'list'])).$2, isNot(contains(secret)));

    expect(
        (await cli(['agents', 'webhook', 'helper', 'ftp://x/y'])).$1, 1);
    expect((await cli(['agents', 'webhook', 'nobody', 'off'])).$1, 1);
    expect((await cli(['agents', 'webhook', 'helper'])).$1, 2);

    expect((await cli(['agents', 'webhook', 'helper', 'off'])).$1, 0);
    expect(readAgentEntries(path).single.webhook, isNull);
    expect(readAgentEntries(path).single.webhookSecret, isNull);
  });
}
