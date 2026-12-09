import 'dart:convert';
import 'dart:io';

import 'package:davdart/agent_registry.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late String path;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('lastseen');
    path = '${dir.path}/agents.json';
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('lookup records lastSeen in a separate file, at most once a minute', () {
    final token = addAgent(path, 'crx', AgentRole.reader);
    var now = DateTime.utc(2026, 12, 9, 10);
    final reg = FileAgentRegistry(path, clock: () => now);
    expect(readAgentSeen(path), isEmpty);

    expect(reg.lookup(token)?.name, 'crx');
    expect(readAgentSeen(path), {'crx': '2026-12-09T10:00:00.000Z'});
    expect(File(agentSeenPath(path)).path, endsWith('agents.seen.json'));
    final mode = Process.runSync('stat', ['-c', '%a', agentSeenPath(path)]);
    expect((mode.stdout as String).trim(), '600');

    final stat = File(agentSeenPath(path)).statSync().modified;
    now = now.add(const Duration(seconds: 30));
    expect(reg.lookup(token)?.name, 'crx');
    expect(File(agentSeenPath(path)).statSync().modified, stat);

    now = now.add(const Duration(seconds: 31));
    expect(reg.lookup(token)?.name, 'crx');
    expect(readAgentSeen(path), {'crx': '2026-12-09T10:01:01.000Z'});
  });

  test('authentication never rewrites agents.json (plain token stays)', () {
    const plain = 'throwaway-token-delta-0000004';
    File(path).writeAsStringSync(
        '{"agents":[{"name":"dana","role":"reader","token":"$plain"}]}\n');
    final before = File(path).readAsBytesSync();
    final stat = File(path).statSync();
    final reg = FileAgentRegistry(path);
    expect(reg.lookup(plain)?.name, 'dana');
    expect(File(path).readAsBytesSync(), before);
    expect(File(path).statSync().modified, stat.modified);
    expect(File('$path.lock').existsSync(), isFalse);
    expect(readAgentSeen(path).keys, ['dana']);
  });

  test('a failing seen write is ignored; wrong token records nothing', () {
    final t = addAgent(path, 'a', AgentRole.reader);
    // The state path is a directory: the write fails, lookup still works.
    Directory(agentSeenPath(path)).createSync();
    final reg = FileAgentRegistry(path);
    expect(reg.lookup(t)?.name, 'a');
    Directory(agentSeenPath(path)).deleteSync();
    expect(reg.lookup('nope-nope-nope-nope-nope-nope'), isNull);
    expect(readAgentSeen(path), isEmpty);
  });

  test('revoking an agent drops its last-seen time', () {
    final t = addAgent(path, 'a', AgentRole.reader);
    FileAgentRegistry(path).lookup(t);
    expect(readAgentSeen(path).keys, ['a']);
    expect(revokeAgent(path, 'a'), isTrue);
    expect(readAgentSeen(path), isEmpty);
  });
}
