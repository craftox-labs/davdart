import 'dart:async';

import 'package:davdart_app/data/agents_api.dart';

/// An in-memory [AgentsApi]: what the server would keep, plus a switch to make
/// the next call fail.
class FakeAgentsApi implements AgentsApi {
  FakeAgentsApi([List<Agent> agents = const []]) : agents = [...agents];

  final List<Agent> agents;
  final calls = <String>[];

  /// When set, the next call throws it (and clears it).
  Object? failNext;

  /// Every call throws [AgentsUnavailable] while true.
  bool unavailable = false;

  /// Whether the server can wake agents itself.
  @override
  bool wakeExec = false;

  /// What [testWake] answers.
  WakeTest wakeTestResult = const WakeTest(ok: true);

  /// What [testWebhook] answers.
  WebhookTest testResult = const WebhookTest(ok: true, status: 200);

  /// When set, [testWebhook] waits for it.
  Completer<void>? testGate;

  int _n = 0;

  void _enter(String call) {
    calls.add(call);
    if (unavailable) throw AgentsUnavailable();
    final f = failNext;
    if (f != null) {
      failNext = null;
      throw f;
    }
  }

  int _find(String name) {
    final i = agents.indexWhere((a) => a.name == name);
    if (i < 0) throw AgentsApiException('No such agent.', status: 404);
    return i;
  }

  @override
  Future<List<Agent>> list() async {
    _enter('list');
    return [...agents];
  }

  @override
  Future<AgentGrant> create(
    String name,
    AgentRole role, {
    List<String>? spaces,
  }) async {
    _enter(
      'create $name ${role.wire}'
      '${spaces == null ? '' : ' spaces=${spaces.join(',')}'}',
    );
    if (agents.any((a) => a.name == name)) {
      throw AgentsApiException('That name is already taken.', status: 409);
    }
    agents.add(
      Agent(name: name, role: role, created: DateTime.now(), spaces: spaces),
    );
    return AgentGrant(
      name: name,
      token: 'tok-${++_n}',
      mcpUrl: 'https://board.test/mcp',
    );
  }

  @override
  Future<AgentUpdate> setRole(String name, AgentRole role) async {
    _enter('role $name ${role.wire}');
    final i = _find(name);
    final a = agents[i];
    agents[i] = Agent(
      name: a.name,
      role: role,
      created: a.created,
      webhookUrl: a.webhookUrl,
      webhookHasSecret: a.webhookHasSecret,
      wake: a.wake,
      lastSeen: a.lastSeen,
      spaces: a.spaces,
    );
    return AgentUpdate(agents[i]);
  }

  @override
  Future<AgentUpdate> setSpaces(String name, List<String>? spaces) async {
    _enter('spaces $name ${spaces == null ? 'all' : spaces.join(',')}');
    final i = _find(name);
    final a = agents[i];
    agents[i] = Agent(
      name: a.name,
      role: a.role,
      created: a.created,
      webhookUrl: a.webhookUrl,
      webhookHasSecret: a.webhookHasSecret,
      wake: a.wake,
      lastSeen: a.lastSeen,
      spaces: spaces,
    );
    return AgentUpdate(agents[i]);
  }

  @override
  Future<AgentUpdate> setWebhook(String name, String? url) async {
    _enter('webhook $name $url');
    final i = _find(name);
    final a = agents[i];
    agents[i] = Agent(
      name: a.name,
      role: a.role,
      created: a.created,
      webhookUrl: url,
      webhookHasSecret: url != null,
      wake: url != null ? 'webhook' : (a.wake == 'webhook' ? null : a.wake),
      lastSeen: a.lastSeen,
      spaces: a.spaces,
    );
    return AgentUpdate(
      agents[i],
      webhookSecret: url == null ? null : 'whsec-1',
    );
  }

  @override
  Future<AgentUpdate> setWake(String name, bool automatic) async {
    _enter('wake $name $automatic');
    final i = _find(name);
    final a = agents[i];
    agents[i] = Agent(
      name: a.name,
      role: a.role,
      created: a.created,
      webhookUrl: automatic ? null : a.webhookUrl,
      webhookHasSecret: automatic ? false : a.webhookHasSecret,
      wake: automatic ? 'exec' : (a.wake == 'exec' ? null : a.wake),
      lastSeen: a.lastSeen,
      spaces: a.spaces,
    );
    return AgentUpdate(agents[i]);
  }

  @override
  Future<WakeTest> testWake(String name) async {
    _enter('testwake $name');
    if (agents[_find(name)].wake != 'exec') {
      throw AgentsApiException(
        'agent does not wake automatically',
        status: 400,
      );
    }
    await testGate?.future;
    return wakeTestResult;
  }

  @override
  Future<AgentGrant> rotate(String name) async {
    _enter('rotate $name');
    _find(name);
    return AgentGrant(name: name, token: 'tok-${++_n}');
  }

  @override
  Future<void> revoke(String name) async {
    _enter('revoke $name');
    agents.removeAt(_find(name));
  }

  @override
  Future<WebhookTest> testWebhook(String name) async {
    _enter('test $name');
    if (agents[_find(name)].webhookUrl == null) {
      throw AgentsApiException('agent has no webhook', status: 400);
    }
    await testGate?.future;
    return testResult;
  }
}
