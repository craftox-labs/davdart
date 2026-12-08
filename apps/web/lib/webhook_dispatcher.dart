import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:davdart/agent_registry.dart';
import 'package:davdart/davdart.dart';

/// Outcome of one HTTP delivery. [status] is null when no response came;
/// [error] is a short fixed phrase (never a URL, header or body).
class WebhookResult {
  const WebhookResult(this.status, [this.error]);
  final int? status;
  final String? error;
  bool get ok => status != null && status! >= 200 && status! < 300;
}

/// Sends one signed POST. Injectable for tests.
typedef WebhookSender = Future<WebhookResult> Function(
    Uri url, Map<String, String> headers, String body);

typedef HostResolver = Future<List<InternetAddress>> Function(String host);

/// An open inbox item, reduced to what a webhook carries.
class WebhookItem {
  const WebhookItem({
    required this.uid,
    required this.title,
    required this.kind,
    required this.from,
    required this.collection,
    this.targetUid,
    this.targetTitle,
    this.created,
    this.modified,
  });
  final String uid, title, kind, from, collection;
  final String? targetUid, targetTitle;
  final DateTime? created, modified;
}

/// Open inbox items addressed to [recipient]. Throws when any collection
/// cannot be read (the dispatcher then skips the round, so a partial answer
/// never looks like "the items were closed").
typedef InboxSource = Future<List<WebhookItem>> Function(String recipient);

/// Why [checkWebhookAddress] refuses.
class WebhookRefused implements Exception {
  const WebhookRefused(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Loopback, private and tailnet addresses are fine (agents run locally);
/// link-local and unspecified ones (cloud metadata and the like) are not.
void checkWebhookAddress(InternetAddress a) {
  final b = a.rawAddress;
  if (a.type == InternetAddressType.IPv6) {
    final mapped = b.length == 16 &&
        b.sublist(0, 10).every((x) => x == 0) &&
        b[10] == 0xff &&
        b[11] == 0xff;
    if (mapped) {
      return checkWebhookAddress(InternetAddress.fromRawAddress(
          Uint8List.fromList(b.sublist(12)),
          type: InternetAddressType.IPv4));
    }
    if (b.every((x) => x == 0)) throw const WebhookRefused('unspecified address');
    if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) {
      throw const WebhookRefused('link-local address');
    }
    if (b[0] == 0xff) throw const WebhookRefused('multicast address');
    return;
  }
  if (b[0] == 0 && b.every((x) => x == 0)) {
    throw const WebhookRefused('unspecified address');
  }
  if (b[0] == 169 && b[1] == 254) {
    throw const WebhookRefused('link-local address');
  }
  if (b[0] >= 224) throw const WebhookRefused('multicast or broadcast address');
}

/// The default [WebhookSender]: http/https only, no redirects, 5 s total,
/// response body ignored. Every connection resolves the host and checks the
/// address it actually connects to ([resolver] is injectable), so a DNS
/// answer that changes between check and connect cannot slip through.
/// [allowHosts], when non-empty, limits targets to those host names.
WebhookSender httpWebhookSender({
  HostResolver? resolver,
  Set<String> allowHosts = const {},
  Duration timeout = const Duration(seconds: 5),
}) {
  final resolve = resolver ?? InternetAddress.lookup;
  return (url, headers, body) async {
    final host = url.host.toLowerCase();
    if (url.scheme != 'http' && url.scheme != 'https' || host.isEmpty) {
      return const WebhookResult(null, 'url must be http or https');
    }
    if (allowHosts.isNotEmpty && !allowHosts.contains(host)) {
      return const WebhookResult(null, 'host not in allow list');
    }
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..autoUncompress = false
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = (uri, proxyHost, proxyPort) async {
        final addrs = await resolve(uri.host);
        if (addrs.isEmpty) throw const WebhookRefused('host not found');
        for (final a in addrs) {
          checkWebhookAddress(a);
        }
        return Socket.startConnect(addrs.first, uri.port);
      };
    try {
      return await () async {
        final req = await client.postUrl(url);
        req.followRedirects = false;
        headers.forEach(req.headers.set);
        req.headers.contentLength = utf8.encode(body).length;
        req.add(utf8.encode(body));
        final res = await req.close();
        return WebhookResult(res.statusCode,
            res.statusCode >= 200 && res.statusCode < 300 ? null : 'http ${res.statusCode}');
      }()
          .timeout(timeout);
    } on WebhookRefused catch (e) {
      return WebhookResult(null, 'refused: ${e.message}');
    } on TimeoutException {
      return const WebhookResult(null, 'timeout');
    } on HandshakeException {
      return const WebhookResult(null, 'tls failed');
    } on SocketException {
      return const WebhookResult(null, 'connection failed');
    } on HttpException {
      return const WebhookResult(null, 'http error');
    } catch (e) {
      // connectionFactory errors may arrive wrapped.
      if (e.toString().contains('WebhookRefused') || e is WebhookRefused) {
        return WebhookResult(null, 'refused: ${e.toString()}');
      }
      return const WebhookResult(null, 'delivery failed');
    } finally {
      client.close(force: true);
    }
  };
}

/// Hex HMAC-SHA256 of `<timestamp>.<body>` with [secret], prefixed `sha256=`.
String signWebhook(String secret, int timestamp, String body) =>
    'sha256=${Hmac(sha256, utf8.encode(secret)).convert(utf8.encode('$timestamp.$body')).toString()}';

String _uuid(Random r) {
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// Sends one event to [agent]'s webhook (signing it) with [send].
Future<WebhookResult> deliverWebhook({
  required WebhookSender send,
  required AgentEntry agent,
  required String event,
  required String delivery,
  required Map<String, Object?> payload,
  required DateTime now,
}) async {
  final url = agent.webhook == null ? null : Uri.tryParse(agent.webhook!);
  final secret = agent.webhookSecret;
  if (url == null) return const WebhookResult(null, 'no webhook set');
  if (secret == null) return const WebhookResult(null, 'no webhook secret');
  final body = jsonEncode({
    'event': event,
    'delivery': delivery,
    'agent': agent.name,
    ...payload,
  });
  final ts = now.millisecondsSinceEpoch ~/ 1000;
  return send(url, {
    'Content-Type': 'application/json',
    'X-Davdart-Event': event,
    'X-Davdart-Delivery': delivery,
    'X-Davdart-Timestamp': '$ts',
    'X-Davdart-Signature': signWebhook(secret, ts, body),
  }, body);
}

const maxWebhookAttempts = 8;
const _maxItemsPerAgent = 500;
const _firstBackoff = Duration(seconds: 30);
const _maxBackoff = Duration(hours: 1);

/// Delay before retry after failed attempt number [attempt] (1-based).
Duration webhookBackoff(int attempt) {
  final s = _firstBackoff.inSeconds * (1 << (attempt - 1).clamp(0, 20));
  return Duration(seconds: min(s, _maxBackoff.inSeconds));
}

/// Wakes agents: polls the open inbox items of every agent with a webhook and
/// POSTs each new one once (retrying with backoff). State (baseline, delivered
/// uids, attempts) lives in [stateFile] so restarts do not redeliver.
class WebhookDispatcher {
  WebhookDispatcher({
    required this.agents,
    required this.source,
    required this.stateFile,
    required this.send,
    this.interval = const Duration(seconds: 15),
    DateTime Function()? clock,
    void Function(String)? log,
    Random? random,
  })  : _now = clock ?? DateTime.now,
        _log = log ?? ((s) => stderr.writeln(s)),
        _rnd = random ?? Random.secure();

  final List<AgentEntry> Function() agents;
  final InboxSource source;
  final String stateFile;
  final WebhookSender send;
  final Duration interval;
  final DateTime Function() _now;
  final void Function(String) _log;
  final Random _rnd;

  Timer? _timer;
  bool _busy = false;
  Map<String, Object?>? _state;

  void start() {
    if (_timer != null) return;
    _log('webhooks: dispatcher started (every ${interval.inSeconds}s)');
    _timer = Timer.periodic(interval, (_) => tick());
    tick();
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _log('webhooks: dispatcher stopped');
  }

  /// A ping to [agent]'s webhook, for the test endpoint.
  Future<WebhookResult> ping(AgentEntry agent) => deliverWebhook(
        send: send,
        agent: agent,
        event: 'ping',
        delivery: _uuid(_rnd),
        payload: const {},
        now: _now(),
      );

  Map<String, Object?> _load() {
    if (_state != null) return _state!;
    try {
      final j = jsonDecode(File(stateFile).readAsStringSync());
      if (j is Map<String, Object?>) return _state = j;
    } catch (_) {}
    return _state = {};
  }

  void _save() {
    final f = File(stateFile);
    f.parent.createSync(recursive: true);
    final tmp = File('$stateFile.tmp');
    tmp.writeAsStringSync(jsonEncode(_state), flush: true);
    if (!Platform.isWindows) Process.runSync('chmod', ['600', tmp.path]);
    tmp.renameSync(stateFile);
  }

  /// One polling round; at most one runs at a time.
  Future<void> tick() async {
    if (_busy) return;
    _busy = true;
    try {
      final hooked = [
        for (final a in agents())
          if (a.webhook != null && a.webhookSecret != null) a,
      ];
      final st = _load();
      final before = jsonEncode(st);
      st.removeWhere((k, _) => !hooked.any((a) => a.name == k));
      await Future.wait([for (final a in hooked) _round(a, st)]);
      if (jsonEncode(st) != before) _save();
    } catch (e) {
      _log('webhooks: round failed (${e.runtimeType})');
    } finally {
      _busy = false;
    }
  }

  Future<void> _round(AgentEntry a, Map<String, Object?> st) async {
    final hook = sha256.convert(utf8.encode(a.webhook!)).toString();
    var s = st[a.name] as Map<String, Object?>?;
    if (s == null || s['hook'] != hook) {
      // New or changed webhook: only items created from now on count.
      s = st[a.name] = {
        'hook': hook,
        'since': _now().toUtc().toIso8601String(),
        'items': <String, Object?>{},
      };
      return;
    }
    final since = DateTime.parse(s['since'] as String);
    final items = s['items'] as Map<String, Object?>;
    final List<WebhookItem> open;
    try {
      open = await source(a.name);
    } catch (_) {
      _log('webhooks: ${a.name}: inbox unreadable, round skipped');
      return;
    }
    final openUids = {for (final i in open) i.uid};
    items.removeWhere((uid, _) => !openUids.contains(uid));
    for (final i in open) {
      final c = i.created;
      if (c == null || !c.isAfter(since)) continue;
      final e = items[i.uid] as Map<String, Object?>?;
      final mod = i.modified?.toUtc().toIso8601String();
      if (e != null) {
        if (e['state'] == 'delivered') continue;
        if (e['state'] == 'failed') {
          if (e['mod'] == mod) continue;
          e
            ..['state'] = 'pending'
            ..['attempts'] = 0
            ..['next'] = 0
            ..['mod'] = mod;
        }
      }
      final entry = items[i.uid] = e ??
          {
            'state': 'pending',
            'attempts': 0,
            'next': 0,
            'delivery': _uuid(_rnd),
            'mod': mod,
          };
      final now = _now();
      if ((entry['next'] as int) > now.millisecondsSinceEpoch) continue;
      final r = await deliverWebhook(
        send: send,
        agent: a,
        event: 'inbox',
        delivery: entry['delivery'] as String,
        payload: {
          'item': {
            'uid': i.uid,
            'title': i.title,
            'kind': i.kind,
            'target': i.targetUid == null
                ? null
                : {'uid': i.targetUid, 'title': i.targetTitle ?? ''},
            'collection': i.collection,
            'from': i.from,
            'created': i.created?.toUtc().toIso8601String(),
          },
        },
        now: now,
      );
      final n = (entry['attempts'] as int) + 1;
      entry['attempts'] = n;
      if (r.ok) {
        entry
          ..['state'] = 'delivered'
          ..['next'] = 0;
      } else if (n >= maxWebhookAttempts) {
        entry['state'] = 'failed';
        _log('webhooks: ${a.name}: giving up after $n attempts '
            '(${r.status ?? r.error})');
      } else {
        entry['next'] =
            now.add(webhookBackoff(n)).millisecondsSinceEpoch;
        _log('webhooks: ${a.name}: delivery failed, attempt $n '
            '(${r.status ?? r.error})');
      }
    }
    if (items.length > _maxItemsPerAgent) {
      final keys = items.keys.toList();
      for (final k in keys.take(items.length - _maxItemsPerAgent)) {
        items.remove(k);
      }
    }
  }
}

/// The real [InboxSource]: open items for the recipient in every collection
/// the configured login lists (the one the CLI and MCP use).
InboxSource inboxSourceFor(
    ({ItemService items, CollectionService collections}) svc) {
  return (recipient) async {
    final out = <WebhookItem>[];
    for (final c in await svc.collections.list()) {
      if (!c.holdsNotes) continue;
      final items = ItemService(CalDavClient(
        collection: c.href,
        username: svc.collections.username,
        password: svc.collections.password,
        client: svc.collections.httpClient,
      ));
      for (final i in await items.listInbox(recipient: recipient)) {
        String? title;
        if (i.targetUid != null) {
          try {
            title = (await items.get(i.targetUid!)).title;
          } catch (_) {}
        }
        out.add(WebhookItem(
          uid: i.uid,
          title: i.title,
          kind: i.reason.name,
          from: i.from,
          collection: c.name,
          targetUid: i.targetUid,
          targetTitle: title,
          created: i.created,
          modified: i.modified,
        ));
      }
    }
    return out;
  };
}
