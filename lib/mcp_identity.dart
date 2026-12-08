/// Per-agent identity for the MCP HTTP server: each bearer token resolves
/// (through an [AgentRegistry]) to a name and a role, and each session is
/// bound to the identity that opened it. Needs `dart:io` and `mcp_dart`.
library;

import 'dart:async';
import 'dart:io';

import 'package:mcp_dart/mcp_dart.dart';

import 'agent_registry.dart';
import 'mcp_server.dart' show ToolGroup;

export 'agent_registry.dart';

extension AgentRoleGroups on AgentRole {
  /// The tool groups this role allows.
  Set<ToolGroup> get groups =>
      {for (final g in ToolGroup.values) if (groupNames.contains(g.name)) g};
}

/// One holder of the initialise gate: the identity a request authenticated
/// as, valid until the factory takes it, the response ends or the timeout.
class _Gate {
  _Gate(this.who);
  final AgentIdentity who;
  bool done = false;

  /// Set by the first factory call under this gate; a second one throws.
  bool consumed = false;
}

/// Serves Streamable HTTP at `/mcp` where each bearer token is an identity.
/// [serverFactory] builds the session's [McpServer] for that identity.
///
/// How the identity reaches the session: mcp_dart's authenticator sees every
/// request but the factory only gets a session id. Requests that carry no
/// known session id (initialize) take a gate that holds the authenticated
/// identity until the factory runs, the response ends or [gateTimeout]
/// passes (then the stalled request's socket is destroyed), so two agents
/// initialising at once cannot swap identities. The factory fails closed: it
/// refuses the stateless call (session id '') and any call without a gate
/// holder. Requests with a protocol version header this server does not
/// support, or a stateless one, are refused (they would route to the stateless
/// path). The factory records session id -> identity; every later request must
/// present a token that the [registry] still resolves to the same identity
/// (name and role), else mcp_dart answers 403 (it only sends 401
/// with OAuth metadata, which we do not have). Sessions whose agent was
/// revoked or changed role are closed on the next request of anyone.
StreamableMcpServer buildAgentHttpServer(
  McpServer Function(AgentIdentity identity) serverFactory, {
  required AgentRegistry registry,
  int port = 0,
  String host = '127.0.0.1',
  Set<String> allowedHosts = const {},
  Duration gateTimeout = const Duration(seconds: 10),
}) {
  final owners = <String, (AgentIdentity, McpServer)>{};
  var tail = Future<void>.value();
  _Gate? gate;
  void Function()? releaseGate;
  late final StreamableMcpServer srv;

  AgentIdentity? resolve(HttpRequest req) {
    const prefix = 'Bearer ';
    final h = req.headers.value('authorization') ?? '';
    final token = h.startsWith(prefix) ? h.substring(prefix.length) : '';
    return registry.lookup(token);
  }

  /// Closes sessions whose agent is gone or has another role now.
  void sweep() {
    for (final sid in owners.keys.toList()) {
      final (who, server) = owners[sid]!;
      if (registry.current(who.name) != who) {
        owners.remove(sid);
        unawaited(server.close().catchError((Object _) {}));
      }
    }
  }

  Future<bool> decide(HttpRequest req) async {
      final version = req.headers.value('mcp-protocol-version')?.trim();
      if (version != null &&
          version.isNotEmpty &&
          (isStatelessProtocolVersion(version) ||
              !srv.protocol.supportedVersions.contains(version))) {
        return false;
      }
      final who = resolve(req);
      if (who == null) return false;
      final sid = req.headers.value('mcp-session-id');
      if (sid != null) {
        // Any session id must be a live, bound session of this same
        // identity (name and role); an unknown one is refused outright.
        return owners[sid]?.$1 == who;
      }
      // No known session: this request may reach the factory. Serialise.
      final prior = tail;
      final mine = Completer<void>();
      tail = mine.future;
      await prior;
      final mineGate = _Gate(who);
      gate = mineGate;
      void release() {
        if (mineGate.done) return;
        mineGate.done = true;
        if (identical(gate, mineGate)) gate = null;
        if (identical(releaseGate, release)) releaseGate = null;
        mine.complete();
      }

      releaseGate = release;
      req.response.done.then((_) => release(), onError: (_) => release());
      Timer(gateTimeout, () {
        if (mineGate.done) return;
        release();
        // Kill the stalled request so it can never reach the factory later.
        try {
          req.response.detachSocket(writeHeaders: false).then(
                (s) => s.destroy(),
                onError: (Object _) {},
              );
        } catch (_) {}
      });
      return true;
  }

  srv = StreamableMcpServer(
    serverFactory: (sid) {
      final g = gate;
      if (sid.isEmpty || g == null || g.done || g.consumed) {
        // Stateless route or no gate holder: never hand out an identity.
        throw StateError('no authenticated identity for this session');
      }
      g.consumed = true;
      releaseGate?.call();
      final who = g.who;
      final server = serverFactory(who);
      owners[sid] = (who, server);
      final prev = server.server.onclose;
      server.server.onclose = () {
        owners.remove(sid);
        prev?.call();
      };
      return server;
    },
    host: host,
    port: port,
    enableJsonResponse: true,
    allowedHosts: allowedHosts.isEmpty
        ? null
        : {host, 'localhost', '127.0.0.1', ...allowedHosts},
    authenticator: (req) async {
      final ok = await decide(req);
      sweep(); // after the decision, so a demoted agent's own request fails
      return ok;
    },
  );
  return srv;
}
