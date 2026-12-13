import 'dart:convert';

import 'package:http/http.dart' as http;

import 'note_source.dart' show Account;

/// What an agent may do on the board. The server enforces it.
enum AgentRole {
  reader('reader', 'Reader', 'Read only.'),
  contributor(
    'contributor',
    'Contributor',
    'Also creates, updates, comments and moves.',
  ),
  lead(
    'lead',
    'Lead',
    'Same as contributor, plus whatever the server enables.',
  );

  const AgentRole(this.wire, this.label, this.meaning);

  /// The name the API uses.
  final String wire;
  final String label;

  /// One line for the role picker.
  final String meaning;

  static AgentRole parse(Object? v) => AgentRole.values.firstWhere(
    (r) => r.wire == v,
    orElse: () => AgentRole.reader,
  );
}

/// One agent of the roster.
class Agent {
  const Agent({
    required this.name,
    required this.role,
    this.created,
    this.webhookUrl,
    this.webhookHasSecret = false,
    this.wake,
    this.lastSeen,
    this.spaces,
  });

  final String name;
  final AgentRole role;
  final DateTime? created;

  /// The delivery webhook, or null when none is set.
  final String? webhookUrl;
  final bool webhookHasSecret;

  /// How the server wakes the agent: `exec` (it starts the agent itself),
  /// `webhook`, or null for neither.
  final String? wake;

  /// When the agent last called the MCP server, or null when it never has (or
  /// the server does not report it yet).
  final DateTime? lastSeen;

  /// The Spaces (collection hrefs, `/user/space/`) the agent may use. Null =
  /// every Space (a legacy agent, or one made with All Spaces); empty = none.
  final List<String>? spaces;

  bool get hasAllSpaces => spaces == null;

  /// One short phrase for the roster: "All Spaces", "No Spaces", "1 Space".
  String get scopeLabel {
    final n = spaces?.length;
    if (n == null) return 'All Spaces';
    if (n == 0) return 'No Spaces';
    return n == 1 ? '1 Space' : '$n Spaces';
  }

  bool get hasWebhook => webhookUrl != null;

  /// The server starts this agent itself when work arrives.
  bool get wakesAutomatically => wake == 'exec';

  factory Agent.fromJson(Map<String, dynamic> j) {
    final w = j['webhook'];
    return Agent(
      name: '${j['name']}',
      role: AgentRole.parse(j['role']),
      created: j['created'] is String
          ? DateTime.tryParse(j['created'] as String)
          : null,
      webhookUrl: w is Map && w['url'] is String ? w['url'] as String : null,
      webhookHasSecret: w is Map && w['hasSecret'] == true,
      wake: j['wake'] is String ? j['wake'] as String : null,
      lastSeen: j['lastSeen'] is String
          ? DateTime.tryParse(j['lastSeen'] as String)
          : null,
      spaces: j['spaces'] is List
          ? [for (final x in j['spaces'] as List) '$x']
          : null,
    );
  }
}

/// What a create or a rotate hands back once: the bearer [token] (never shown
/// again) and the [mcpUrl] the agent connects to.
class AgentGrant {
  const AgentGrant({
    required this.name,
    required this.token,
    this.mcpUrl,
    this.mcpLocalUrl,
  });
  final String name;
  final String token;
  final String? mcpUrl;

  /// The address for an agent on the server's own machine (loopback).
  final String? mcpLocalUrl;
}

/// The result of an edit: the agent, and the signing secret when a webhook was
/// just set (shown once).
class AgentUpdate {
  const AgentUpdate(this.agent, {this.webhookSecret});
  final Agent agent;
  final String? webhookSecret;
}

/// What a webhook test came back with. [error] is one of `unreachable`,
/// `timeout`, `blocked` or `http` when [ok] is false.
class WebhookTest {
  const WebhookTest({required this.ok, this.status, this.error});
  final bool ok;
  final int? status;
  final String? error;

  /// One sentence for the result, fit to show.
  String get message {
    if (ok)
      return 'Delivered: the receiver answered with HTTP ${status ?? 200}.';
    return switch (error) {
      'http' => 'The receiver answered with HTTP ${status ?? 'an error'}.',
      'timeout' => 'The test timed out.',
      'blocked' => 'Blocked: that address is not allowed.',
      _ => 'Could not connect.',
    };
  }
}

/// What a wake test came back with. [error] is one of `not_configured`,
/// `failed` or `timeout` when [ok] is false.
class WakeTest {
  const WakeTest({required this.ok, this.error});
  final bool ok;
  final String? error;

  /// One sentence for the result, fit to show.
  String get message {
    if (ok) return 'The server ran the wake program: the agent should start.';
    return switch (error) {
      'not_configured' => 'Automatic wake is not set up on this server.',
      'timeout' => 'The wake program took too long and was stopped.',
      _ => 'The wake program failed.',
    };
  }
}

/// The server refused or failed a call. [message] is fit to show.
class AgentsApiException implements Exception {
  AgentsApiException(this.message, {this.status});
  final String message;
  final int? status;
  @override
  String toString() => message;
}

/// The server has no agents endpoint (a native client without the web host, a
/// 404, or an answer that is not the API). The feature hides itself.
class AgentsUnavailable extends AgentsApiException {
  AgentsUnavailable([super.message = 'This server has no agents API.']);
}

/// The agents API. The app talks to this; tests use a fake.
abstract interface class AgentsApi {
  Future<List<Agent>> list();

  /// Whether the server can wake agents itself (answer of the last [list]).
  bool get wakeExec;

  /// Creates an agent. [spaces] limits it to those Spaces (collection hrefs);
  /// null leaves it with every Space.
  Future<AgentGrant> create(
    String name,
    AgentRole role, {
    List<String>? spaces,
  });
  Future<AgentUpdate> setRole(String name, AgentRole role);

  /// Limits the agent to [spaces], or gives it every Space when null.
  Future<AgentUpdate> setSpaces(String name, List<String>? spaces);

  /// Sets the webhook to [url], or removes it when null.
  Future<AgentUpdate> setWebhook(String name, String? url);

  /// Turns automatic wake on or off (on removes any webhook).
  Future<AgentUpdate> setWake(String name, bool automatic);
  Future<AgentGrant> rotate(String name);
  Future<void> revoke(String name);

  /// Asks the server to send a signed test request to the saved webhook.
  Future<WebhookTest> testWebhook(String name);

  /// Asks the server to run its wake program once as a test.
  Future<WakeTest> testWake(String name);
}

/// [AgentsApi] over HTTP: `/agents-api/` on the origin of the web app, with the
/// connected server login as Basic credentials. No `dart:io`.
class HttpAgentsApi implements AgentsApi {
  HttpAgentsApi({Uri? base, http.Client? client, required this._credentials})
    : _base = base ?? Uri.base.resolve('/agents-api/'),
      _client = client ?? http.Client();

  final Uri _base;
  final http.Client _client;
  final Account? Function() _credentials;

  @override
  bool wakeExec = false;

  Uri _url(String path) => _base.resolve(path);

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, Object?>? body,
    bool probe = false,
  }) async {
    if (_base.scheme != 'http' && _base.scheme != 'https') {
      throw AgentsUnavailable();
    }
    final a = _credentials();
    if (a == null) {
      throw AgentsApiException('Sign in to manage agents.', status: 401);
    }
    final req = http.Request(method, _url(path))
      ..headers['Authorization'] =
          'Basic ${base64.encode(utf8.encode('${a.user}:${a.password}'))}'
      ..headers['X-Davdart'] = '1';
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    final http.Response r;
    try {
      r = await http.Response.fromStream(await _client.send(req));
    } on http.ClientException catch (e) {
      if (probe) throw AgentsUnavailable();
      throw AgentsApiException('Could not reach the server: ${e.message}');
    }
    Map<String, dynamic>? json;
    try {
      final d = r.bodyBytes.isEmpty
          ? null
          : jsonDecode(utf8.decode(r.bodyBytes));
      json = d is Map<String, dynamic> ? d : null;
    } on FormatException {
      json = null;
    }
    if (r.statusCode >= 200 && r.statusCode < 300) {
      // A page that is not JSON (a web host's fallback) is not the API.
      if (json == null && r.statusCode != 204) throw AgentsUnavailable();
      return json ?? const {};
    }
    if (r.statusCode == 404 && (probe || json == null)) {
      throw AgentsUnavailable();
    }
    final msg = json?['error'] is String
        ? json!['error'] as String
        : switch (r.statusCode) {
            401 => 'The server login was refused.',
            403 => 'This login may not manage agents.',
            404 => 'No such agent.',
            409 => 'That name is already taken.',
            _ => 'The server answered ${r.statusCode}.',
          };
    throw AgentsApiException(msg, status: r.statusCode);
  }

  static String _seg(String name) => Uri.encodeComponent(name);

  @override
  Future<List<Agent>> list() async {
    final j = await _send('GET', 'agents', probe: true);
    final l = j['agents'];
    if (l is! List) throw AgentsUnavailable();
    wakeExec = j['wakeExec'] == true;
    return [
      for (final a in l)
        if (a is Map<String, dynamic>) Agent.fromJson(a),
    ];
  }

  AgentGrant _grant(String name, Map<String, dynamic> j) => AgentGrant(
    name: name,
    token: '${j['token']}',
    mcpUrl: j['mcpUrl'] is String ? j['mcpUrl'] as String : null,
    mcpLocalUrl: j['mcpLocalUrl'] is String ? j['mcpLocalUrl'] as String : null,
  );

  @override
  Future<AgentGrant> create(
    String name,
    AgentRole role, {
    List<String>? spaces,
  }) async => _grant(
    name,
    await _send(
      'POST',
      'agents',
      body: {'name': name, 'role': role.wire, 'spaces': ?spaces},
    ),
  );

  AgentUpdate _update(Map<String, dynamic> j) => AgentUpdate(
    Agent.fromJson(j),
    webhookSecret: j['webhookSecret'] is String
        ? j['webhookSecret'] as String
        : null,
  );

  @override
  Future<AgentUpdate> setRole(String name, AgentRole role) async => _update(
    await _send('PATCH', 'agents/${_seg(name)}', body: {'role': role.wire}),
  );

  @override
  Future<AgentUpdate> setSpaces(String name, List<String>? spaces) async =>
      _update(
        await _send('PATCH', 'agents/${_seg(name)}', body: {'spaces': spaces}),
      );

  @override
  Future<AgentUpdate> setWebhook(String name, String? url) async => _update(
    await _send(
      'PATCH',
      'agents/${_seg(name)}',
      body: {
        'webhook': url == null ? null : {'url': url},
      },
    ),
  );

  @override
  Future<AgentUpdate> setWake(String name, bool automatic) async => _update(
    await _send(
      'PATCH',
      'agents/${_seg(name)}',
      body: {'wake': automatic ? 'exec' : null},
    ),
  );

  @override
  Future<AgentGrant> rotate(String name) async =>
      _grant(name, await _send('POST', 'agents/${_seg(name)}/rotate'));

  @override
  Future<void> revoke(String name) async {
    await _send('DELETE', 'agents/${_seg(name)}');
  }

  @override
  Future<WebhookTest> testWebhook(String name) async {
    try {
      final j = await _send('POST', 'agents/${_seg(name)}/webhook/test');
      return WebhookTest(
        ok: j['ok'] == true,
        status: j['status'] is int ? j['status'] as int : null,
        error: j['error'] is String ? j['error'] as String : null,
      );
    } on AgentsApiException catch (e) {
      if (e.status == 429) {
        throw AgentsApiException(
          'Rate limited, try again in a minute.',
          status: 429,
        );
      }
      rethrow;
    }
  }

  @override
  Future<WakeTest> testWake(String name) async {
    try {
      final j = await _send('POST', 'agents/${_seg(name)}/wake/test');
      return WakeTest(
        ok: j['ok'] == true,
        error: j['error'] is String ? j['error'] as String : null,
      );
    } on AgentsApiException catch (e) {
      if (e.status == 429) {
        throw AgentsApiException(
          'Rate limited, try again in a minute.',
          status: 429,
        );
      }
      rethrow;
    }
  }
}
