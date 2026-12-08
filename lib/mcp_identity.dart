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

/// Serves Streamable HTTP at `/mcp` where each bearer token is an identity.
/// [serverFactory] builds the session's [McpServer] for that identity.
///
/// How the identity reaches the session: mcp_dart's authenticator sees every
/// request but the factory only gets a session id. Requests that carry no
/// known session id (initialize, stateless) take a gate that holds the
/// authenticated identity until the factory runs or the response ends, so two
/// agents initialising at once cannot swap identities. The factory records
/// session id -> identity; every later request must present a token that the
/// [registry] still resolves to the same identity (name and role), else 403.
/// Sessions whose agent was revoked or changed role are closed on the next
/// request of anyone.
StreamableMcpServer buildAgentHttpServer(
  McpServer Function(AgentIdentity identity) serverFactory, {
  required AgentRegistry registry,
  int port = 0,
  String host = '127.0.0.1',
  Set<String> allowedHosts = const {},
}) {
  final owners = <String, (AgentIdentity, McpServer)>{};
  var tail = Future<void>.value();
  AgentIdentity? pending;
  void Function()? releaseGate;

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

  return StreamableMcpServer(
    serverFactory: (sid) {
      final who = pending;
      pending = null;
      final release = releaseGate;
      releaseGate = null;
      release?.call();
      if (who == null) throw StateError('no authenticated identity');
      final server = serverFactory(who);
      if (sid.isNotEmpty) {
        owners[sid] = (who, server);
        final prev = server.server.onclose;
        server.server.onclose = () {
          owners.remove(sid);
          prev?.call();
        };
      }
      return server;
    },
    host: host,
    port: port,
    enableJsonResponse: true,
    allowedHosts: allowedHosts.isEmpty
        ? null
        : {host, 'localhost', '127.0.0.1', ...allowedHosts},
    authenticator: (req) async {
      sweep();
      final who = resolve(req);
      if (who == null) return false;
      final sid = req.headers.value('mcp-session-id');
      final owner = sid == null ? null : owners[sid]?.$1;
      if (owner != null) return owner == who;
      // No known session: this request may reach the factory. Serialise.
      final prior = tail;
      final mine = Completer<void>();
      tail = mine.future;
      await prior;
      pending = who;
      var done = false;
      void release() {
        if (done) return;
        done = true;
        if (identical(pending, who)) pending = null;
        if (releaseGate == release) releaseGate = null;
        mine.complete();
      }

      releaseGate = release;
      req.response.done.then((_) => release(), onError: (_) => release());
      return true;
    },
  );
}
