import 'dart:async';
import 'dart:convert';
import 'dart:io' show IOException;

import 'package:davdart/agent_registry.dart';
import 'package:davdart/davdart.dart' show CollectionInfo, CollectionService;
import 'package:davdart_web/webhook_dispatcher.dart' show WakeGate, WebhookResult;
import 'package:http/http.dart' as http;
import 'package:shelf/shelf.dart';

const defaultMcpPublicUrl = 'http://tm-serve.tailf6fba0.ts.net:8766/mcp';

/// The address for an agent on the same machine as the server: the public
/// one with the loopback host (the MCP port is plain http, tailnet-only).
String localMcpUrl(String publicUrl) {
  final u = Uri.tryParse(publicUrl);
  if (u == null || !u.hasAuthority) return 'http://127.0.0.1:8766/mcp';
  return u.replace(scheme: 'http', host: '127.0.0.1').toString();
}
const _maxBody = 64 * 1024;
const _maxFailures = 60;
const _window = Duration(minutes: 1);
const _maxPings = 10;

/// Agent management for the app, under `/agents-api/` (JSON).
///
/// Auth: the caller's HTTP Basic credentials are checked against the Radicale
/// at [upstream] (any user it accepts may manage agents). CSRF: every request
/// needs `X-Davdart: 1`, and POST/PATCH need `Content-Type: application/json`,
/// so a cross-origin page cannot send one without a CORS preflight (which this
/// server never grants). Failed logins are limited per client IP in memory.
/// `POST agents/{name}/webhook/test` sends a signed ping (see [pingWebhook]).
/// `POST agents/{name}/wake/test` runs the server's wake program once with
/// DAVDART_EVENT=ping (see [pingWake]; null when `DAVDART_WAKE_EXEC` is unset,
/// which also makes `{"wake":"exec"}` refused and `wakeExec` false).
/// The registry file is [agentsFile] (the same file `davdart agents` edits).
/// Tokens and secrets are never logged; responses carry `Cache-Control:
/// no-store`.
Handler agentsApi({
  required Uri upstream,
  required String agentsFile,
  String mcpUrl = defaultMcpPublicUrl,
  String? mcpLocalUrl,
  http.Client? client,
  DateTime Function()? clock,
  Future<WebhookResult> Function(AgentEntry agent)? pingWebhook,
  Future<WebhookResult> Function(AgentEntry agent)? pingWake,
  WakeGate? wakeGate,
}) {
  final c = client ?? http.Client();
  final now = clock ?? DateTime.now;
  final failures = <String, List<DateTime>>{};
  final pings = <String, List<DateTime>>{};

  String userOf(Request req) {
    try {
      final a = req.headers['authorization']!.substring(6).trim();
      final d = utf8.decode(base64.decode(a));
      return d.split(':').first;
    } catch (_) {
      return '';
    }
  }

  Response json(int status, Object? body) => Response(
        status,
        body: jsonEncode(body),
        headers: {
          'content-type': 'application/json; charset=utf-8',
          'cache-control': 'no-store',
        },
      );
  Response err(int status, String msg) => json(status, {'error': msg});

  String ipOf(Request req) {
    final info = req.context['shelf.io.connection_info'];
    try {
      final a = (info as dynamic)?.remoteAddress;
      return a == null ? 'unknown' : (a.address as String);
    } catch (_) {
      return 'unknown';
    }
  }

  bool blocked(String ip) {
    final l = failures[ip];
    if (l == null) return false;
    final cut = now().subtract(_window);
    l.removeWhere((t) => t.isBefore(cut));
    if (l.isEmpty) failures.remove(ip);
    return l.length >= _maxFailures;
  }

  /// null = ok, else the response to send.
  Future<Response?> authenticate(Request req, String ip) async {
    // Keyed on address and attempted user: behind a proxy every caller shares
    // one address, so address alone would let one peer lock out the rest.
    ip = '$ip|${basicUser(req.headers['authorization']) ?? ''}';
    if (blocked(ip)) return err(429, 'too many failed logins, try later');
    final auth = req.headers['authorization'];
    var ok = false;
    if (auth != null && auth.toLowerCase().startsWith('basic ')) {
      final probe = http.Request('PROPFIND', upstream.replace(path: '/'))
        ..followRedirects = false
        ..headers['Authorization'] = auth
        ..headers['Depth'] = '0';
      try {
        final res = await (() async => http.Response.fromStream(
                  await c.send(probe),
                ))()
            .timeout(const Duration(seconds: 10));
        if (res.statusCode == 401 || res.statusCode == 403) {
          ok = false;
        } else if (res.statusCode >= 200 && res.statusCode < 300) {
          ok = true;
        } else {
          return err(502, 'login check failed');
        }
      } on TimeoutException {
        return err(504, 'login check timed out');
      } on Exception {
        return err(502, 'login check unavailable');
      }
    }
    if (!ok) {
      (failures[ip] ??= []).add(now());
      return err(401, 'login required');
    }
    return null;
  }

  Map<String, Object?> view(AgentEntry e, [Map<String, String>? seen]) => {
        'name': e.name,
        'role': e.role.name,
        'created': e.created,
        'lastSeen': (seen ?? readAgentSeen(agentsFile))[e.name],
        'webhook': e.webhook == null
            ? null
            : {'url': e.webhook, 'hasSecret': e.webhookSecret != null},
        'wake': e.wake ?? (e.webhook != null ? 'webhook' : null),
        // The Spaces (collection hrefs) the agent may use; null = all.
        'spaces': e.spaces,
      };

  Future<Object?> readJson(Request req) async {
    final len = req.contentLength;
    if (len != null && len > _maxBody) throw const _Bad('body too large');
    final body = <int>[];
    await for (final chunk in req.read()) {
      body.addAll(chunk);
      if (body.length > _maxBody) throw const _Bad('body too large');
    }
    try {
      return jsonDecode(utf8.decode(body));
    } on FormatException {
      throw const _Bad('body must be JSON');
    }
  }

  /// The caller's Radicale password from the Basic header (kept in memory
  /// for the one listing, never logged).
  String passwordOf(Request req) {
    try {
      final d = utf8.decode(
          base64.decode(req.headers['authorization']!.substring(6).trim()));
      return d.substring(d.indexOf(':') + 1);
    } catch (_) {
      return '';
    }
  }

  /// [v] (a JSON list of collection hrefs or paths) checked against the
  /// caller's real collections on the upstream and returned in the stored
  /// form: the path Radicale reports (`/user/space/`). A leading `/dav/` of
  /// the app's proxy is accepted. Null stays null (all Spaces); an empty list
  /// is kept (no Spaces) without asking the upstream.
  Future<List<String>?> spacesOf(Request req, Object? v) async {
    if (v == null) return null;
    if (v is! List || v.any((x) => x is! String)) {
      throw const _Bad('spaces must be null (all Spaces) or a list of hrefs');
    }
    final wanted = checkSpaces(v.cast<String>());
    if (wanted.isEmpty) return const [];
    final user = userOf(req);
    final List<CollectionInfo> found;
    try {
      found = await CollectionService(
        home: upstream.replace(path: '/${Uri.encodeComponent(user)}/'),
        username: user,
        password: passwordOf(req),
        httpClient: c,
      ).list().timeout(const Duration(seconds: 10));
    } on Object {
      throw const _Bad('could not check the Spaces against the server');
    }
    String norm(String p) {
      final t = p.replaceFirst(RegExp(r'^/+'), '');
      return '/${t.endsWith('/') || t.isEmpty ? t : '$t/'}';
    }

    final byPath = <String, String>{};
    for (final f in found) {
      final canon = norm(f.href.path);
      byPath[canon] = canon;
      final cal = f.calendarHref;
      if (cal != null) byPath[norm(cal.path)] = canon;
    }
    final out = <String>[];
    for (final w in wanted) {
      final p = Uri.tryParse(w)?.path ?? w;
      var hit = byPath[norm(p)];
      if (hit == null && norm(p).startsWith('/dav/')) {
        hit = byPath[norm(norm(p).substring(4))];
      }
      if (hit == null) throw _Bad('unknown Space "$w"');
      if (!out.contains(hit)) out.add(hit);
    }
    return out;
  }

  AgentRole roleOf(Object? v) {
    final r = v is String ? AgentRole.byName(v) : null;
    if (r == null) {
      throw _Bad(
          'role must be one of ${AgentRole.values.map((r) => r.name).join(', ')}');
    }
    return r;
  }

  return (Request req) async {
    if (req.headers['x-davdart'] != '1') {
      return err(403, 'missing X-Davdart header');
    }
    final m = req.method.toUpperCase();
    final hasBody =
        m == 'POST' && req.url.pathSegments.length == 2 || m == 'PATCH';
    if (hasBody) {
      final ct = (req.headers['content-type'] ?? '').toLowerCase();
      if (ct.split(';').first.trim() != 'application/json') {
        return err(403, 'Content-Type must be application/json');
      }
    }
    final denied = await authenticate(req, ipOf(req));
    if (denied != null) return denied;

    // pathSegments are already percent-decoded; decoding again would turn
    // %2561 into "a".
    final segs = req.url.pathSegments;
    // segs: agents-api, agents[, name[, rotate | webhook/test | wake/test]]
    if (segs.length < 2 || segs.length > 5 || segs[1] != 'agents') {
      return err(404, 'not found');
    }
    try {
      if (segs.length == 2) {
        if (m == 'GET') {
          final seen = readAgentSeen(agentsFile);
          return json(200, {
            'wakeExec': pingWake != null,
            'agents': [
              for (final e in readAgentEntries(agentsFile)) view(e, seen),
            ],
          });
        }
        if (m == 'POST') {
          final b = await readJson(req);
          if (b is! Map || b['name'] is! String) {
            return err(400, 'name (string) and role are required');
          }
          final role = roleOf(b['role']);
          final name = checkNewAgentName(b['name'] as String,
              forbid: basicUser(req.headers['authorization']));
          final spaces =
              b.containsKey('spaces') ? await spacesOf(req, b['spaces']) : null;
          final token = addAgent(agentsFile, name, role,
              forbidName: basicUser(req.headers['authorization']),
              spaces: spaces);
          return json(201, {
            'name': name,
            'role': role.name,
            'spaces': spaces,
            'token': token,
            'mcpUrl': mcpUrl,
            'mcpLocalUrl': mcpLocalUrl ?? localMcpUrl(mcpUrl),
          });
        }
        return err(405, 'method not allowed');
      }
      final name = checkAgentName(segs[2]);
      if (segs.length == 5) {
        final isWake = segs[3] == 'wake';
        if (!isWake && segs[3] != 'webhook' || segs[4] != 'test') {
          return err(404, 'not found');
        }
        if (m != 'POST') return err(405, 'method not allowed');
        final e = readAgentEntries(agentsFile)
            .where((e) => e.name == name)
            .firstOrNull;
        if (e == null) return err(404, 'no such agent');
        if (isWake) {
          if (e.wake != 'exec') return err(400, 'agent does not wake automatically');
        } else if (e.webhook == null) {
          return err(400, 'agent has no webhook');
        }
        final ping = isWake ? pingWake : pingWebhook;
        if (ping == null && isWake) {
          return json(200, {'ok': false, 'status': null, 'error': 'not_configured'});
        }
        if (ping == null) return err(501, 'webhook delivery is not enabled');
        final hits = pings[userOf(req)] ??= [];
        final cut = now().subtract(_window);
        hits.removeWhere((t) => t.isBefore(cut));
        if (hits.length >= _maxPings) {
          return err(429, 'too many webhook tests, try later');
        }
        hits.add(now());
        // One wake run per agent at a time (shared with the dispatcher) and
        // a global cap on concurrent runs.
        final gate = isWake ? wakeGate : null;
        if (gate != null) {
          if (gate.busy.contains(name) || gate.full) {
            return err(429, 'busy: a wake run is already active, try again shortly');
          }
          gate.busy.add(name);
          gate.running++;
        }
        final WebhookResult r;
        try {
          r = await ping(e);
        } finally {
          if (gate != null) {
            gate.busy.remove(name);
            gate.running--;
          }
        }
        if (isWake) {
          const wakeClasses = {'not_configured', 'failed', 'timeout'};
          return json(200, {
            'ok': r.ok,
            'status': r.ok ? r.status : null,
            'error': r.ok
                ? null
                : (wakeClasses.contains(r.error) ? r.error : 'failed'),
          });
        }
        const classes = {'unreachable', 'timeout', 'blocked', 'http'};
        return json(200, {
          'ok': r.ok,
          'status': r.status,
          'error': r.ok ? null : (classes.contains(r.error) ? r.error : 'unreachable'),
        });
      }
      if (segs.length == 4) {
        if (segs[3] != 'rotate') return err(404, 'not found');
        if (m != 'POST') return err(405, 'method not allowed');
        final token = rotateAgentToken(agentsFile, name);
        return token == null
            ? err(404, 'no such agent')
            : json(200, {'token': token, 'mcpUrl': mcpUrl, 'mcpLocalUrl': mcpLocalUrl ?? localMcpUrl(mcpUrl)});
      }
      if (m == 'DELETE') {
        return revokeAgent(agentsFile, name)
            ? Response(204, headers: {'cache-control': 'no-store'})
            : err(404, 'no such agent');
      }
      if (m == 'PATCH') {
        final b = await readJson(req);
        if (b is! Map) return err(400, 'body must be an object');
        AgentRole? role;
        if (b.containsKey('role')) role = roleOf(b['role']);
        var setHook = false;
        String? url;
        if (b.containsKey('webhook')) {
          setHook = true;
          final w = b['webhook'];
          if (w != null) {
            if (w is! Map || w['url'] is! String) {
              return err(400, 'webhook must be null or {"url": string}');
            }
            url = w['url'] as String;
          }
        }
        var setWake = false;
        String? wake;
        if (b.containsKey('wake')) {
          setWake = true;
          final w = b['wake'];
          if (w != null && w != 'exec') {
            return err(400, 'wake must be "exec" or null');
          }
          if (w != null && pingWake == null) {
            return err(400, 'automatic wake is not set up on this server');
          }
          wake = w as String?;
        }
        final setSpaces = b.containsKey('spaces');
        final spaces = setSpaces ? await spacesOf(req, b['spaces']) : null;
        final r = updateAgent(agentsFile, name,
            role: role,
            setSpaces: setSpaces,
            spaces: spaces,
            setWebhook: setHook,
            webhookUrl: url,
            setWake: setWake,
            wake: wake);
        if (r == null) return err(404, 'no such agent');
        return json(200, {
          ...view(r.entry),
          if (r.newWebhookSecret != null) 'webhookSecret': r.newWebhookSecret,
        });
      }
      if (m == 'GET') {
        final e = readAgentEntries(agentsFile)
            .where((e) => e.name == name)
            .firstOrNull;
        return e == null ? err(404, 'no such agent') : json(200, view(e));
      }
      return err(405, 'method not allowed');
    } on _Bad catch (e) {
      return err(400, e.message);
    } on AgentExistsException {
      return err(409, 'agent already exists');
    } on FormatException catch (e) {
      // Name, URL and similar validation. A broken registry file also lands
      // here; its message names the file, so do not echo it.
      final msg = e.message;
      if (msg.contains(agentsFile)) return err(500, 'agents file unreadable');
      return err(400, msg);
    } on IOException {
      return err(500, 'agents file not writable');
    }
  };
}

class _Bad implements Exception {
  const _Bad(this.message);
  final String message;
}

/// The user name in a Basic Authorization header, else null.
String? basicUser(String? auth) {
  if (auth == null || !auth.toLowerCase().startsWith('basic ')) return null;
  try {
    final dec = utf8.decode(base64.decode(auth.substring(6).trim()));
    final i = dec.indexOf(':');
    return i < 0 ? dec : dec.substring(0, i);
  } on FormatException {
    return null;
  }
}
