import 'dart:convert';
import 'dart:io';

import 'package:davdart/agent_registry.dart';
import 'package:test/test.dart';

import '../bin/davdart.dart' show runCli;

void main() {
  late Directory d;
  late String path;
  setUp(() {
    d = Directory.systemTemp.createTempSync('scopereg');
    addTearDown(() => d.deleteSync(recursive: true));
    path = '${d.path}/agents.json';
  });

  Future<(int, String, String)> cli(List<String> a) async {
    final o = StringBuffer(), er = StringBuffer();
    final c =
        await runCli(a, env: {'DAVDART_AGENTS_FILE': path}, out: o, err: er);
    return (c, '$o', '$er');
  }

  test('an entry without spaces is legacy: all Spaces, no field written', () {
    final t = addAgent(path, 'crx', AgentRole.lead);
    expect(readAgentEntries(path).single.spaces, isNull);
    expect(File(path).readAsStringSync(), isNot(contains('spaces')));
    expect(FileAgentRegistry(path).spacesOf('crx'), isNull);
    expect(FileAgentRegistry(path).lookup(t)?.name, 'crx');
  });

  test('spaces survive add, role change, rotate, webhook and wake', () {
    addAgent(path, 'a', AgentRole.reader, spaces: ['/dav/c/', ' /dav/d/ ']);
    expect(readAgentEntries(path).single.spaces, ['/dav/c/', '/dav/d/']);
    setAgentRole(path, 'a', AgentRole.lead);
    rotateAgentToken(path, 'a');
    updateAgent(path, 'a', setWebhook: true, webhookUrl: 'https://h.test/x');
    updateAgent(path, 'a', setWake: true, wake: 'exec');
    expect(readAgentEntries(path).single.spaces, ['/dav/c/', '/dav/d/']);
  });

  test('present but empty means no Spaces; null resets to all', () {
    addAgent(path, 'a', AgentRole.reader, spaces: []);
    expect(readAgentEntries(path).single.spaces, isEmpty);
    expect(File(path).readAsStringSync(), contains('"spaces": []'));
    updateAgent(path, 'a', setSpaces: true, spaces: ['/dav/c/']);
    expect(FileAgentRegistry(path).spacesOf('a'), ['/dav/c/']);
    updateAgent(path, 'a', setSpaces: true, spaces: null);
    expect(FileAgentRegistry(path).spacesOf('a'), isNull);
    expect(updateAgent(path, 'zz', setSpaces: true, spaces: []), isNull);
  });

  test('the registry picks up a change without a restart', () {
    addAgent(path, 'a', AgentRole.reader, spaces: ['/dav/c/']);
    final reg = FileAgentRegistry(path);
    expect(reg.spacesOf('a'), ['/dav/c/']);
    final before = File(path).statSync().modified;
    updateAgent(path, 'a', setSpaces: true, spaces: ['/dav/d/']);
    File(path).setLastModifiedSync(before.add(const Duration(seconds: 5)));
    expect(reg.spacesOf('a'), ['/dav/d/']);
    revokeAgent(path, 'a');
    File(path).setLastModifiedSync(before.add(const Duration(seconds: 9)));
    expect(reg.current('a'), isNull);
  });

  test('a bad spaces field is refused naming the agent, never a token', () {
    for (final bad in [
      'x',
      [1],
      ['a b']
    ]) {
      expect(
        () => parseAgentEntries(jsonEncode({
          'agents': [
            {
              'name': 'a',
              'token': 'throwaway-token-alpha-0000001',
              'role': 'reader',
              'spaces': bad,
            }
          ]
        })),
        throwsA(isA<FormatException>().having((e) => e.message, 'message',
            allOf(contains('(a)'), isNot(contains('throwaway'))))),
      );
    }
  });

  test('CLI: add --spaces, spaces NAME, list shows scope, no token printed',
      () async {
    final (c1, o1, _) = await cli([
      'agents',
      'add',
      'dana',
      '--role',
      'reader',
      '--spaces',
      '/dav/c/,/dav/d/'
    ]);
    expect(c1, 0);
    final token =
        RegExp(r'shown once, not stored\): (\S+)').firstMatch(o1)![1]!;
    expect(readAgentEntries(path).single.spaces, ['/dav/c/', '/dav/d/']);

    var (_, l, _) = await cli(['agents', 'list']);
    expect(l, contains('/dav/c/,/dav/d/'));
    expect(l, isNot(contains(token)));
    (_, l, _) = await cli(['agents', 'list', '--json']);
    expect(jsonDecode(l.trim())[0]['spaces'], ['/dav/c/', '/dav/d/']);

    expect((await cli(['agents', 'spaces', 'dana', '/dav/t/'])).$1, 0);
    expect(readAgentEntries(path).single.spaces, ['/dav/t/']);
    expect((await cli(['agents', 'spaces', 'dana', 'none'])).$1, 0);
    expect(readAgentEntries(path).single.spaces, isEmpty);
    (_, l, _) = await cli(['agents', 'list']);
    expect(l, contains('no Spaces'));
    expect((await cli(['agents', 'spaces', 'dana', 'all'])).$1, 0);
    expect(readAgentEntries(path).single.spaces, isNull);
    (_, l, _) = await cli(['agents', 'list']);
    expect(l, contains('all Spaces'));
    expect((await cli(['agents', 'spaces', 'nobody', 'all'])).$1, 1);
    expect((await cli(['agents', 'spaces', 'dana'])).$1, 2);
  });
}
