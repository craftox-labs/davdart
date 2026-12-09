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

  test('lookup records lastSeen, at most once a minute', () {
    final token = addAgent(path, 'crx', AgentRole.reader);
    expect(readAgentEntries(path).single.lastSeen, isNull);
    var now = DateTime.utc(2026, 12, 9, 10);
    final reg = FileAgentRegistry(path, clock: () => now);

    expect(reg.lookup(token)?.name, 'crx');
    expect(readAgentEntries(path).single.lastSeen, '2026-12-09T10:00:00.000Z');

    // Within the minute: no write, the file does not change.
    final stat = File(path).statSync().modified;
    now = now.add(const Duration(seconds: 30));
    expect(reg.lookup(token)?.name, 'crx');
    expect(File(path).statSync().modified, stat);
    expect(readAgentEntries(path).single.lastSeen, '2026-12-09T10:00:00.000Z');

    now = now.add(const Duration(seconds: 31));
    expect(reg.lookup(token)?.name, 'crx');
    expect(readAgentEntries(path).single.lastSeen, '2026-12-09T10:01:01.000Z');
  });

  test('a wrong token records nothing; edits keep lastSeen and others', () {
    final t1 = addAgent(path, 'a', AgentRole.reader);
    addAgent(path, 'b', AgentRole.reader);
    final reg = FileAgentRegistry(path);
    expect(reg.lookup('nope-nope-nope-nope-nope-nope'), isNull);
    expect(readAgentEntries(path).every((e) => e.lastSeen == null), isTrue);
    expect(reg.lookup(t1), isNotNull);
    expect(setAgentRole(path, 'a', AgentRole.lead), isTrue);
    final a = readAgentEntries(path).firstWhere((e) => e.name == 'a');
    expect(a.lastSeen, isNotNull);
    expect(a.role, AgentRole.lead);
    // hot reload: the registry sees the role change and still resolves a
    expect(reg.lookup(t1)?.role, AgentRole.lead);
    expect(readAgentEntries(path).firstWhere((e) => e.name == 'b').lastSeen,
        isNull);
  });

  test('old files without lastSeen load; a revoked agent is not resurrected',
      () {
    File(path).writeAsStringSync(jsonEncode({
      'agents': [
        {'name': 'a', 'role': 'reader', 'sha256': hashAgentToken('x' * 30)},
      ],
    }));
    expect(readAgentEntries(path).single.lastSeen, isNull);
    expect(markAgentSeen(path, 'a', DateTime.now()), isTrue);
    expect(revokeAgent(path, 'a'), isTrue);
    expect(markAgentSeen(path, 'a', DateTime.now()), isFalse);
    expect(readAgentEntries(path), isEmpty);
  });
}
