/// davdart_hook: a small generic receiver for davdart agent webhooks.
///
/// Verifies the signature, answers 200 at once, then runs a fixed program
/// with the event data in environment variables only (never in argv, never
/// through a shell). Free text from the payload (titles, bodies) is never
/// passed on: the agent fetches details itself through the MCP.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:davdart/agent_registry.dart';

const _usage =
    '''davdart_hook: run a program when a davdart agent webhook arrives.

  --agent NAME            agent whose webhook this receives (required)
  --agents-file PATH      agents file with the agent's webhookSecret (required);
                          read on every request, so a rotated secret applies
                          at once
  --exec PROGRAM          program to run (no shell; required)
  --exec-arg ARG          fixed argument for PROGRAM (repeatable)
  --listen HOST:PORT      default 127.0.0.1:8830 (loopback only)
  --allow-public-bind     allow a non-loopback --listen address
  --path /hook            URL path accepted (default /hook)
  --debounce-seconds 5    coalesce inbox events arriving within this window
  --tolerance 300         accepted clock skew of X-Davdart-Timestamp, seconds

Event data reaches PROGRAM only as environment variables: DAVDART_AGENT,
DAVDART_EVENT, DAVDART_DELIVERY, DAVDART_ITEM_UIDS (comma list),
DAVDART_ITEM_COUNT.
''';

/// Largest request body accepted.
const maxBodyBytes = 16 * 1024;

final _uidRe = RegExp(r'^[A-Za-z0-9@._-]{1,128}$');
final _deliveryRe = RegExp(r'^[A-Za-z0-9._-]{1,128}$');

class HookConfig {
  HookConfig({
    required this.agent,
    required this.agentsFile,
    required this.exec,
    this.execArgs = const [],
    this.host = '127.0.0.1',
    this.port = 8830,
    this.allowPublicBind = false,
    this.path = '/hook',
    this.debounce = const Duration(seconds: 5),
    this.toleranceSeconds = 300,
    this.execTimeout = const Duration(seconds: 120),
  });
  final String agent;
  final String agentsFile;
  final String exec;
  final List<String> execArgs;
  final String host;
  final int port;
  final bool allowPublicBind;
  final String path;
  final Duration debounce;
  final int toleranceSeconds;
  final Duration execTimeout;
}

bool _isLoopbackHost(String host) {
  if (host == 'localhost') return true;
  final a = InternetAddress.tryParse(host);
  return a != null && a.isLoopback;
}

class HookServer {
  HookServer._(this.config, this._server, this._log);

  final HookConfig config;
  final HttpServer _server;
  final void Function(String) _log;

  final _seen = <String>{};
  static const _seenMax = 1000;

  final _uids = <String>{};
  String _lastDelivery = '';
  Timer? _timer;
  bool _running = false;
  bool _again = false;
  bool _closed = false;
  Process? _child;
  Timer? _killTimer;

  /// The bound port (useful with port 0).
  int get port => _server.port;

  /// Binds the server. Throws [ArgumentError] for a non-loopback host without
  /// [HookConfig.allowPublicBind].
  static Future<HookServer> start(
    HookConfig config, {
    void Function(String)? log,
  }) async {
    if (!config.allowPublicBind && !_isLoopbackHost(config.host)) {
      throw ArgumentError(
        'refusing to bind ${config.host}: not loopback '
        '(use --allow-public-bind)',
      );
    }
    final server = await HttpServer.bind(config.host, config.port);
    final s = HookServer._(config, server, log ?? (m) => stderr.writeln(m));
    server.listen(s._handle);
    return s;
  }

  Future<void> close() async {
    _closed = true;
    _timer?.cancel();
    _killTimer?.cancel();
    _child?.kill(ProcessSignal.sigkill);
    await _server.close(force: true);
  }

  /// Completes when no exec is running and none is pending (for tests).
  Future<void> get idle async {
    while (_running || _again || _timer != null) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<void> _reply(HttpRequest req, int status) async {
    try {
      req.response.statusCode = status;
      await req.response.close();
    } catch (_) {}
  }

  Future<void> _handle(HttpRequest req) async {
    try {
      await _handle2(req);
    } catch (e) {
      _log('request error: ${e.runtimeType}');
      await _reply(req, 500);
    }
  }

  Future<void> _handle2(HttpRequest req) async {
    if (req.uri.path != config.path) return _reply(req, 404);
    if (req.method != 'POST') return _reply(req, 405);
    if (req.contentLength > maxBodyBytes) {
      _log('rejected: body too large');
      return _reply(req, 413);
    }
    final bytes = <int>[];
    var tooBig = false;
    await for (final chunk in req) {
      bytes.addAll(chunk);
      if (bytes.length > maxBodyBytes) {
        tooBig = true;
        break;
      }
    }
    if (tooBig) {
      _log('rejected: body too large');
      return _reply(req, 413);
    }

    // Current secret, every request.
    String? secret;
    try {
      for (final e in readAgentEntries(config.agentsFile, requireFile: true)) {
        if (e.name == config.agent) secret = e.webhookSecret;
      }
    } on FormatException {
      secret = null;
    }
    if (secret == null || secret.isEmpty) {
      _log('no secret for agent ${config.agent}: 503');
      return _reply(req, 503);
    }

    final ts = req.headers.value('x-davdart-timestamp') ?? '';
    final sig = req.headers.value('x-davdart-signature') ?? '';
    final mac = Hmac(
      sha256,
      utf8.encode(secret),
    ).convert([...utf8.encode('$ts.'), ...bytes]);
    final want = utf8.encode('sha256=$mac');
    if (!_constEq(utf8.encode(sig), want)) {
      _log('rejected: bad signature');
      return _reply(req, 401);
    }
    final tsInt = int.tryParse(ts);
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (tsInt == null || (now - tsInt).abs() > config.toleranceSeconds) {
      _log('rejected: bad timestamp');
      return _reply(req, 401);
    }

    Object? body;
    try {
      body = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      body = null;
    }
    if (body is! Map || body['agent'] != config.agent) {
      _log('rejected: wrong agent');
      return _reply(req, 401);
    }
    final event = req.headers.value('x-davdart-event') ?? body['event'];
    final delivery = req.headers.value('x-davdart-delivery') ?? '';

    // Answer before anything runs.
    await _reply(req, 200);

    if (event == 'ping') {
      _log('ping ok');
      return;
    }
    if (event != 'inbox') {
      _log('ignored event');
      return;
    }
    if (delivery.isNotEmpty) {
      if (_seen.contains(delivery)) {
        _log('duplicate delivery ignored');
        return;
      }
      _seen.add(delivery);
      if (_seen.length > _seenMax) _seen.remove(_seen.first);
      if (_deliveryRe.hasMatch(delivery)) _lastDelivery = delivery;
    }
    final item = body['item'];
    final uid = item is Map ? item['uid'] : null;
    if (uid is String && _uidRe.hasMatch(uid)) {
      _uids.add(uid);
    } else {
      _log('inbox event without a valid item uid');
    }
    _log('inbox event queued');
    _timer ??= Timer(config.debounce, () {
      _timer = null;
      _flush();
    });
  }

  void _flush() {
    if (_closed || _uids.isEmpty) return;
    if (_running) {
      _again = true;
      return;
    }
    _run();
  }

  Future<void> _run() async {
    _running = true;
    final uids = _uids.toList();
    _uids.clear();
    final delivery = _lastDelivery;
    try {
      final p = await Process.start(
        config.exec,
        config.execArgs,
        environment: {
          'DAVDART_AGENT': config.agent,
          'DAVDART_EVENT': 'inbox',
          'DAVDART_DELIVERY': delivery,
          'DAVDART_ITEM_UIDS': uids.join(','),
          'DAVDART_ITEM_COUNT': '${uids.length}',
        },
        runInShell: false,
      );
      _child = p;
      _killTimer = Timer(config.execTimeout, () {
        _log('exec timed out, killing');
        p.kill(ProcessSignal.sigkill);
      });
      unawaited(p.stdout.drain<void>());
      final err = StringBuffer();
      final errDone = p.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .forEach((s) {
            if (err.length < 200) err.write(s);
          });
      final code = await p.exitCode;
      await errDone;
      var e = err.toString();
      if (e.length > 200) e = e.substring(0, 200);
      _log(
        'exec exit $code (${uids.length} items)'
        '${e.isEmpty ? '' : ' stderr: ${e.replaceAll('\n', ' ')}'}',
      );
    } on ProcessException catch (e) {
      _log('exec failed to start: ${e.errorCode}');
    } finally {
      _killTimer?.cancel();
      _child = null;
      _running = false;
    }
    if (_closed) return;
    if (_again) {
      _again = false;
      _flush();
    }
  }
}

bool _constEq(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var d = 0;
  for (var i = 0; i < a.length; i++) {
    d |= a[i] ^ b[i];
  }
  return d == 0;
}

Never _die(String msg) {
  stderr.writeln('davdart_hook: $msg');
  exit(2);
}

Future<void> main(List<String> args) async {
  String? agent, agentsFile, exec;
  final execArgs = <String>[];
  var listen = '127.0.0.1:8830';
  var path = '/hook';
  var allowPublic = false;
  var debounce = 5.0;
  var tolerance = 300;
  var i = 0;
  String val(String flag) {
    if (i + 1 >= args.length) _die('$flag needs a value');
    return args[++i];
  }

  for (; i < args.length; i++) {
    switch (args[i]) {
      case '--agent':
        agent = val('--agent');
      case '--agents-file':
        agentsFile = val('--agents-file');
      case '--exec':
        exec = val('--exec');
      case '--exec-arg':
        execArgs.add(val('--exec-arg'));
      case '--listen':
        listen = val('--listen');
      case '--path':
        path = val('--path');
      case '--allow-public-bind':
        allowPublic = true;
      case '--debounce-seconds':
        debounce =
            double.tryParse(val('--debounce-seconds')) ??
            _die('bad --debounce-seconds');
      case '--tolerance':
        tolerance = int.tryParse(val('--tolerance')) ?? _die('bad --tolerance');
      case '-h' || '--help':
        stdout.write(_usage);
        return;
      default:
        _die('unknown argument ${args[i]}\n$_usage');
    }
  }
  if (agent == null || agentsFile == null || exec == null) {
    _die('--agent, --agents-file and --exec are required\n$_usage');
  }
  if (!path.startsWith('/')) _die('--path must start with /');
  final at = listen.lastIndexOf(':');
  final port = at < 0 ? null : int.tryParse(listen.substring(at + 1));
  if (port == null) _die('--listen must be HOST:PORT');
  final host = listen.substring(0, at).replaceAll(RegExp(r'^\[|\]$'), '');

  final HookServer server;
  try {
    server = await HookServer.start(
      HookConfig(
        agent: agent,
        agentsFile: agentsFile,
        exec: exec,
        execArgs: execArgs,
        host: host,
        port: port,
        allowPublicBind: allowPublic,
        path: path,
        debounce: Duration(milliseconds: (debounce * 1000).round()),
        toleranceSeconds: tolerance,
      ),
      log: (m) =>
          stderr.writeln('${DateTime.now().toUtc().toIso8601String()} $m'),
    );
  } on ArgumentError catch (e) {
    _die('${e.message}');
  } on SocketException catch (e) {
    _die('cannot listen: ${e.message}');
  }
  stderr.writeln(
    'davdart_hook: listening on $host:${server.port}$path for $agent',
  );

  final done = Completer<void>();
  for (final sig in [ProcessSignal.sigint, ProcessSignal.sigterm]) {
    sig.watch().listen((_) async {
      if (done.isCompleted) return;
      await server.close();
      done.complete();
    });
  }
  await done.future;
  exit(0);
}
