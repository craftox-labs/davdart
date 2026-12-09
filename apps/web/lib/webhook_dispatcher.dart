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
    // NAT64 64:ff9b::/96 would reach any IPv4 address, metadata included.
    if (b[0] == 0 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b &&
        b.sublist(4, 12).every((x) => x == 0)) {
      throw const WebhookRefused('nat64 address');
    }
    return;
  }
  if (b[0] == 0) throw const WebhookRefused('unspecified address');
  if (b[0] == 100 && b[1] == 100 && b[2] == 100 && b[3] == 200) {
    throw const WebhookRefused('metadata address');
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
    final host = _host(url.host);
    final allow = {for (final h in allowHosts) _host(h)};
    if (url.scheme != 'http' && url.scheme != 'https' || host.isEmpty) {
      return const WebhookResult(null, 'blocked');
    }
    if (allow.isNotEmpty && !allow.contains(host)) {
      return const WebhookResult(null, 'blocked');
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
            res.statusCode >= 200 && res.statusCode < 300 ? null : 'http');
      }()
          .timeout(timeout);
    } on WebhookRefused {
      return const WebhookResult(null, 'blocked');
    } on TimeoutException {
      return const WebhookResult(null, 'timeout');
    } on HandshakeException {
      return const WebhookResult(null, 'unreachable');
    } on SocketException {
      return const WebhookResult(null, 'unreachable');
    } on HttpException {
      return const WebhookResult(null, 'unreachable');
    } catch (e) {
      // connectionFactory errors may arrive wrapped.
      if (e.toString().contains('WebhookRefused')) {
        return const WebhookResult(null, 'blocked');
      }
      return const WebhookResult(null, 'unreachable');
    } finally {
      client.close(force: true);
    }
  };
}

String _host(String h) {
  var x = h.toLowerCase();
  while (x.endsWith('.')) {
    x = x.substring(0, x.length - 1);
  }
  return x;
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
  if (url == null) return const WebhookResult(null, 'unreachable');
  if (secret == null) return const WebhookResult(null, 'unreachable');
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

/// Runs the operator's wake program once. [env] holds only DAVDART_* values;
/// the result is ok, or one of the fixed phrases `failed` / `timeout` /
/// `not_configured` (never program output).
typedef WakeRunner = Future<WebhookResult> Function(Map<String, String> env);

final _wakeUid = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._@-]{0,199}$');

/// Builds the environment for one wake run, or null when [agent] or any of
/// [uids] is not safe to pass (a hostile agent name or uid never reaches the
/// program). Only validated names and uids go in: no titles, no free text.
Map<String, String>? wakeEnv(String agent, String event, List<String> uids) {
  final name = cleanName(agent);
  if (name == null || name != agent) return null;
  if (event != 'inbox' && event != 'ping') return null;
  for (final u in uids) {
    if (!_wakeUid.hasMatch(u)) return null;
  }
  return {
    'DAVDART_AGENT': name,
    'DAVDART_EVENT': event,
    'DAVDART_ITEM_UIDS': uids.join(','),
    'DAVDART_ITEM_COUNT': '${uids.length}',
  };
}

/// Pids below [pid] (children, grandchildren, ...), read from
/// `/proc/<pid>/task/*/children`. Linux only; empty elsewhere.
List<int> descendantPids(int pid) {
  final out = <int>[];
  final todo = [pid];
  while (todo.isNotEmpty) {
    final p = todo.removeLast();
    try {
      for (final t in Directory('/proc/$p/task').listSync()) {
        final f = File('${t.path}/children');
        if (!f.existsSync()) continue;
        for (final c in f.readAsStringSync().split(' ')) {
          final n = int.tryParse(c.trim());
          if (n != null && !out.contains(n)) {
            out.add(n);
            todo.add(n);
          }
        }
      }
    } on FileSystemException {
      // gone already
    }
  }
  return out;
}

/// Stops [pid] and everything it started: SIGTERM to the process and its
/// descendants, then after [grace] SIGKILL to whatever is left. Best effort
/// and Linux only (Dart cannot start a process group; a descendant that
/// detaches itself with `setsid` or double-forks away before the timeout is
/// not found).
Future<void> killTree(int pid, {Duration grace = const Duration(seconds: 2)}) async {
  final all = [pid, ...descendantPids(pid)];
  for (final p in all) {
    Process.killPid(p, ProcessSignal.sigterm);
  }
  await Future<void>.delayed(grace);
  final left = {...all, ...descendantPids(pid)};
  for (final p in left) {
    Process.killPid(p, ProcessSignal.sigkill);
  }
}

/// The default [WakeRunner]: runs [executable] with [args], no shell, an
/// environment of PATH and HOME plus the given values, output discarded,
/// killed after [timeout]. The path comes from the server's own environment
/// only (see [wakeRunnerFromEnv]).
WakeRunner execWakeRunner(
  String executable, {
  List<String> args = const [],
  Duration timeout = const Duration(seconds: 120),
  Duration killGrace = const Duration(seconds: 2),
  Map<String, String>? inherited,
}) {
  final base = inherited ?? Platform.environment;
  return (env) async {
    final Process p;
    try {
      p = await Process.start(
        executable,
        args,
        environment: {
          for (final k in const ['PATH', 'HOME'])
            if (base[k] != null) k: base[k]!,
          ...env,
        },
        includeParentEnvironment: false,
        runInShell: false,
      );
    } on ProcessException {
      return const WebhookResult(null, 'failed');
    }
    unawaited(p.stdout.drain<void>().catchError((Object _) {}));
    unawaited(p.stderr.drain<void>().catchError((Object _) {}));
    var timedOut = false;
    final timer = Timer(timeout, () {
      timedOut = true;
      unawaited(killTree(p.pid, grace: killGrace));
    });
    final code = await p.exitCode;
    timer.cancel();
    if (timedOut) return const WebhookResult(null, 'timeout');
    return code == 0
        ? const WebhookResult(200)
        : const WebhookResult(null, 'failed');
  };
}

/// The runner configured by the operator, or null when the feature is off:
/// `DAVDART_WAKE_EXEC` (program path, no shell) and optional
/// `DAVDART_WAKE_EXEC_ARGS` (space-separated arguments, no quoting).
/// [wakeCooldownFromEnv] reads `DAVDART_WAKE_COOLDOWN_SECONDS`.
WakeRunner? wakeRunnerFromEnv(Map<String, String> env,
    {Duration timeout = const Duration(seconds: 120)}) {
  final exe = (env['DAVDART_WAKE_EXEC'] ?? '').trim();
  if (exe.isEmpty) return null;
  final args = (env['DAVDART_WAKE_EXEC_ARGS'] ?? '')
      .split(' ')
      .where((a) => a.isNotEmpty)
      .toList();
  return execWakeRunner(exe, args: args, timeout: timeout, inherited: env);
}

/// Per-agent wake cooldown from `DAVDART_WAKE_COOLDOWN_SECONDS`: default 60,
/// 0 disables, invalid or negative values fall back to the default.
Duration wakeCooldownFromEnv(Map<String, String> env) {
  final n = int.tryParse((env['DAVDART_WAKE_COOLDOWN_SECONDS'] ?? '').trim());
  return Duration(seconds: n == null || n < 0 ? 60 : n);
}

/// Who is being woken right now, shared by the dispatcher and the wake test
/// endpoint: an agent in [busy] has a round or test in flight, and at most
/// [maxRunning] wake programs run at once across all agents.
class WakeGate {
  static const maxRunning = 2;
  final busy = <String>{};
  int running = 0;
  bool get full => running >= maxRunning;
}

const maxWebhookAttempts = 8;
const maxDeliveriesPerTick = 20;
const _defaultMaxItems = 2000;
const _skew = Duration(seconds: 60);
const _firstBackoff = Duration(seconds: 30);
const _maxBackoff = Duration(hours: 1);
const _maxPayloadBytes = 4096;

/// Delay before retry after failed attempt number [attempt] (1-based).
Duration webhookBackoff(int attempt) {
  final s = _firstBackoff.inSeconds * (1 << (attempt - 1).clamp(0, 20));
  return Duration(seconds: min(s, _maxBackoff.inSeconds));
}

/// A random version-4 uuid.
String webhookUuid([Random? r]) => _uuid(r ?? Random.secure());

final _control = RegExp(r'[\u0000-\u001f\u007f-\u009f  ]');

String _clean(String s, int max) {
  final t = s.replaceAll(_control, ' ').trim();
  final r = t.runes.toList();
  return r.length <= max ? t : String.fromCharCodes(r.take(max));
}

/// Wakes agents: polls the open inbox items of every agent with a webhook and
/// POSTs each new one once (retrying with backoff). State (baseline, delivered
/// uids, attempts) lives in [stateFile] so restarts do not redeliver.
///
/// Each agent has its own round: at most [maxDeliveriesPerTick] sends, and the
/// round stops at the first failure, so one slow receiver neither stalls the
/// others nor piles up. A round still running when the next tick fires is
/// left alone. State is saved before the first attempt of an item (so its
/// delivery id survives a crash) and after every attempt. An item keeps its
/// delivery id across retries and when it changes after a final failure.
/// Entries of closed items are dropped; above [maxItems] entries, delivered
/// and failed ones go first, pending ones are never evicted (an evicted
/// delivered item that is still open would be sent again).
class WebhookDispatcher {
  WebhookDispatcher({
    required this.agents,
    required this.source,
    required this.stateFile,
    required this.send,
    this.wake,
    WakeGate? gate,
    this.debounce = const Duration(seconds: 5),
    this.cooldown = const Duration(seconds: 60),
    this.interval = const Duration(seconds: 15),
    this.maxItems = _defaultMaxItems,
    DateTime Function()? clock,
    void Function(String)? log,
    Random? random,
  })  : _now = clock ?? DateTime.now,
        _log = log ?? ((s) => stderr.writeln(s)),
        _rnd = random ?? Random.secure(),
        gate = gate ?? WakeGate();

  /// In-flight agents and the global cap on wake runs (see [WakeGate]).
  final WakeGate gate;

  /// The registry entries. Throwing means the read failed: the round is
  /// skipped and nothing is pruned.
  final List<AgentEntry> Function() agents;
  final InboxSource source;
  final String stateFile;
  final WebhookSender send;

  /// Runs the wake program for agents with wake=exec; null = feature off
  /// (such agents are ignored).
  final WakeRunner? wake;

  /// Pause after new items are seen and before the program runs, so items
  /// opened together wake the agent once.
  final Duration debounce;

  /// At most one automatic wake run per agent per window. Items arriving
  /// inside it stay pending and are covered by one run when it ends (the next
  /// round after that). Zero disables. The wake test endpoint ignores it.
  final Duration cooldown;
  final _lastWake = <String, DateTime>{};
  final Duration interval;
  final int maxItems;
  final DateTime Function() _now;
  final void Function(String) _log;
  final Random _rnd;

  Timer? _timer;
  Set<String> get _busy => gate.busy;
  final _detached = <Future<void>>{};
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

  /// Completes when every detached wake round has finished (for tests and
  /// shutdown).
  Future<void> idle() async {
    while (_detached.isNotEmpty) {
      await Future.wait(_detached.toList());
    }
  }

  /// One polling round over all agents (each on its own, see the class doc).
  Future<void> tick() async {
    final List<AgentEntry> hooked;
    try {
      hooked = [
        for (final a in agents())
          if ((a.webhook != null && a.webhookSecret != null) ||
              (a.wake == 'exec' && wake != null))
            a,
      ];
    } catch (_) {
      _log('webhooks: agents file unreadable, round skipped');
      return;
    }
    try {
      final st = _load();
      final before = st.length;
      st.removeWhere((k, _) => !hooked.any((a) => a.name == k));
      if (st.length != before) _save();
      Future<void> guarded(AgentEntry a) => _round(a, st)
          .catchError((Object e) {
            _log('webhooks: ${a.name}: round failed (${e.runtimeType})');
          })
          .whenComplete(() => _busy.remove(a.name));
      // Wake rounds can wait on a debounce and a long program: they run
      // detached so they never hold up the other agents' webhooks.
      final webhooks = <Future<void>>[];
      for (final a in hooked) {
        if (!_busy.add(a.name)) continue;
        if (a.wake == 'exec') {
          late final Future<void> f;
          f = guarded(a).whenComplete(() => _detached.remove(f));
          _detached.add(f);
        } else {
          webhooks.add(guarded(a));
        }
      }
      await Future.wait(webhooks);
    } catch (e) {
      _log('webhooks: round failed (${e.runtimeType})');
    }
  }

  Future<void> _round(AgentEntry a, Map<String, Object?> st) async {
    final exec = a.wake == 'exec';
    final setAt = exec ? a.wakeSince : a.webhookSince;
    final hook = sha256
        .convert(utf8.encode(exec ? 'exec|$setAt' : '${a.webhook}|$setAt'))
        .toString();
    var s = st[a.name] as Map<String, Object?>?;
    var bootstrap = false;
    if (s == null || s['hook'] != hook) {
      // New or changed webhook (or wake): only items created after it was set
      // count. Without a recorded time (older registry entry) the baseline is
      // now, and items without a creation time seen this round are skipped.
      final since = DateTime.tryParse(setAt ?? '') ?? _now();
      bootstrap = setAt == null;
      s = st[a.name] = {
        'hook': hook,
        'since': since.toUtc().toIso8601String(),
        'items': <String, Object?>{},
      };
      _save();
    }
    final since = DateTime.parse(s['since'] as String).subtract(_skew);
    final items = s['items'] as Map<String, Object?>;
    final List<WebhookItem> open;
    try {
      open = await source(a.name);
    } catch (_) {
      _log('webhooks: ${a.name}: inbox unreadable, round skipped');
      return;
    }
    final openUids = {for (final i in open) i.uid};
    final nowIso = _now().toUtc().toIso8601String();
    var dirty = items.keys.any((k) => !openUids.contains(k));
    items.removeWhere((uid, _) => !openUids.contains(uid));
    var sent = 0;
    // Exec wake: due items are collected here and the program runs once for
    // the batch; webhooks are delivered one by one inside the loop.
    final batch = <(WebhookItem, Map<String, Object?>)>[];
    Future<void> scan(List<WebhookItem> open) async {
    batch.clear();
    for (final i in open) {
      if (sent >= maxDeliveriesPerTick) break;
      var e = items[i.uid] as Map<String, Object?>?;
      final mod = i.modified?.toUtc().toIso8601String();
      if (e == null) {
        final c = i.created;
        if (c != null) {
          if (!c.isAfter(since)) continue;
        } else if (bootstrap) {
          // Unknown age and no recorded baseline: do not wake for old items.
          items[i.uid] = {'state': 'skipped', 'seen': nowIso};
          dirty = true;
          continue;
        }
        e = items[i.uid] = {
          'state': 'pending',
          'attempts': 0,
          'next': 0,
          'delivery': _uuid(_rnd),
          'mod': mod,
          'seen': nowIso,
        };
        _save(); // delivery id persisted before the first send
        dirty = false;
      } else {
        if (e['state'] == 'delivered' || e['state'] == 'skipped') continue;
        if (e['state'] == 'failed') {
          if (e['mod'] == mod) continue;
          e
            ..['state'] = 'pending'
            ..['attempts'] = 0
            ..['next'] = 0
            ..['mod'] = mod;
          _save();
          dirty = false;
        }
      }
      final now = _now();
      if ((e['next'] as int) > now.millisecondsSinceEpoch) continue;
      if (exec) {
        batch.add((i, e));
        sent++;
        continue;
      }
      final r = await _deliver(a, i, e['delivery'] as String, now);
      sent++;
      if (!_record(a, e, r, now)) {
        _evict(items);
        _save();
        dirty = false;
        break; // one failure ends this agent's round
      }
      _evict(items);
      _save();
      dirty = false;
    }
    }

    await scan(open);
    if (exec && batch.isNotEmpty && _coolingDown(a.name)) {
      // Not lost: the items stay pending and join the run after the window.
      batch.clear();
      if (dirty) _evict(items);
      _save();
      return;
    }
    if (exec && batch.isNotEmpty) {
      // Debounce: wait, look again so items opened meanwhile join the run.
      await Future<void>.delayed(debounce);
      try {
        final again = await source(a.name);
        final uids = {for (final x in again) x.uid};
        items.removeWhere((uid, _) => !uids.contains(uid));
        sent = 0;
        await scan(again);
      } catch (_) {
        _log('webhooks: ${a.name}: inbox unreadable, round skipped');
        return;
      }
      if (batch.isNotEmpty) {
        final now = _now();
        // A bad uid (or name) never reaches the program and never blocks the
        // good ones: those items are marked failed, the rest run.
        final good = <(WebhookItem, Map<String, Object?>)>[];
        for (final b in batch) {
          if (wakeEnv(a.name, 'inbox', [b.$1.uid]) == null) {
            b.$2['state'] = 'failed';
            _log('webhooks: ${a.name}: item uid not allowed, skipped');
          } else {
            good.add(b);
          }
        }
        final run = wake;
        if (good.isNotEmpty) {
          if (gate.full) {
            _log('webhooks: ${a.name}: wake runs busy, retry next round');
            _save();
            return;
          }
          final env = wakeEnv(a.name, 'inbox', [for (final b in good) b.$1.uid])!;
          gate.running++;
          _lastWake[a.name] = now;
          final WebhookResult r;
          try {
            r = run == null
                ? const WebhookResult(null, 'not_configured')
                : await run(env);
          } finally {
            gate.running--;
          }
          for (final b in good) {
            _record(a, b.$2, r, now);
          }
        }
        _evict(items);
        _save();
        dirty = false;
      }
    }
    if (dirty) {
      _evict(items);
      _save();
    }
  }

  bool _coolingDown(String agent) {
    if (cooldown <= Duration.zero) return false;
    final last = _lastWake[agent];
    return last != null && _now().difference(last) < cooldown;
  }

  /// Applies one attempt's result to an item's state; returns whether it
  /// succeeded.
  bool _record(AgentEntry a, Map<String, Object?> e, WebhookResult r,
      DateTime now) {
    final n = (e['attempts'] as int) + 1;
    e['attempts'] = n;
    if (r.ok) {
      e
        ..['state'] = 'delivered'
        ..['next'] = 0;
    } else if (n >= maxWebhookAttempts) {
      e['state'] = 'failed';
      _log('webhooks: ${a.name}: giving up after $n attempts '
          '(${r.status ?? r.error})');
    } else {
      e['next'] = now.add(webhookBackoff(n)).millisecondsSinceEpoch;
      _log('webhooks: ${a.name}: delivery failed, attempt $n '
          '(${r.status ?? r.error})');
    }
    return r.ok;
  }

  void _evict(Map<String, Object?> items) {
    if (items.length <= maxItems) return;
    for (final states in const [
      ['delivered'],
      ['failed'],
      ['skipped'],
    ]) {
      for (final k in items.keys.toList()) {
        if (items.length <= maxItems) return;
        if (states.contains((items[k] as Map)['state'])) items.remove(k);
      }
    }
  }

  Future<WebhookResult> _deliver(
      AgentEntry a, WebhookItem i, String delivery, DateTime now) {
    Map<String, Object?> payload(int max) => {
          'item': {
            'uid': _clean(i.uid, 200),
            'title': _clean(i.title, max),
            'kind': i.kind,
            'target': i.targetUid == null
                ? null
                : {
                    'uid': _clean(i.targetUid!, 200),
                    'title': _clean(i.targetTitle ?? '', max),
                  },
            'collection': _clean(i.collection, max),
            'from': _clean(i.from, 64),
            'created': i.created?.toUtc().toIso8601String(),
          },
        };
    var p = payload(200);
    for (final max in const [100, 50, 20, 0]) {
      if (utf8.encode(jsonEncode(p)).length <= _maxPayloadBytes - 300) break;
      p = payload(max);
    }
    return deliverWebhook(
      send: send,
      agent: a,
      event: 'inbox',
      delivery: delivery,
      payload: p,
      now: now,
    );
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
