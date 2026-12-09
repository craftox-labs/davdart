/// Who may connect to the MCP server, by bearer token: the [AgentRegistry]
/// interface, the file-backed registry and the file operations behind the
/// `davdart agents` commands. Needs `dart:io` only (no MCP package).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'davdart.dart';

/// What an agent may do. The admin group is never granted by a role.
enum AgentRole {
  /// Read tools only.
  reader({'read'}),

  /// Read and write (create, update, move, rank, comments, inbox), no delete.
  contributor({'read', 'write'}),

  /// Contributor plus the delete group.
  lead({'read', 'write', 'delete'});

  const AgentRole(this.groupNames);

  /// Tool group names (see the MCP server's ToolGroup) this role allows.
  final Set<String> groupNames;

  static AgentRole? byName(String s) {
    for (final r in values) {
      if (r.name == s) return r;
    }
    return null;
  }
}

/// A named agent. [name] is already cleaned with `cleanName`, so it is also a
/// valid writer label. Equal when name and role are equal.
class AgentIdentity {
  const AgentIdentity(this.name, this.role);
  final String name;
  final AgentRole role;

  @override
  bool operator ==(Object other) =>
      other is AgentIdentity && other.name == name && other.role == role;

  @override
  int get hashCode => Object.hash(name, role);

  @override
  String toString() => 'AgentIdentity($name, ${role.name})';
}

/// Resolves bearer tokens to identities. The server only depends on this, so
/// a Radicale- or app-backed registry can replace the file one.
abstract interface class AgentRegistry {
  /// The identity for [bearerToken] (without the "Bearer " prefix), else null.
  /// Called on every request: keep it cheap and constant-time.
  AgentIdentity? lookup(String bearerToken);

  /// The identity currently registered under [name] (null once revoked).
  AgentIdentity? current(String name);
}

/// Minimum time between two last-seen writes for one agent.
const lastSeenInterval = Duration(minutes: 1);

/// Shortest plain token accepted in a hand-written file.
const minAgentTokenLength = 24;

/// Hex SHA-256 of [token].
String hashAgentToken(String token) =>
    sha256.convert(utf8.encode(token)).toString();

/// One entry of the agents file. Either [sha256] (preferred) or a plain
/// [token] (hand-written files); [created] is an ISO-8601 UTC time.
class AgentEntry {
  const AgentEntry({
    required this.name,
    required this.role,
    this.sha256,
    this.token,
    this.created,
    this.webhook,
    this.webhookSecret,
    this.webhookSince,
    this.lastSeen,
  });
  final String name;
  final AgentRole role;
  final String? sha256;
  final String? token;
  final String? created;

  /// Optional delivery webhook (http/https URL, no credentials) and the HMAC
  /// secret used to sign deliveries. Neither affects authentication.
  final String? webhook;
  final String? webhookSecret;

  /// ISO-8601 UTC time the webhook was set or changed: only inbox items
  /// created after it are delivered.
  final String? webhookSince;

  /// ISO-8601 UTC time of the agent's last authenticated MCP request (written
  /// by [FileAgentRegistry], at most once a minute), or null if never seen.
  final String? lastSeen;

  String get hash => sha256 ?? hashAgentToken(token!);
  AgentIdentity get identity => AgentIdentity(name, role);

  AgentEntry withRole(AgentRole r) => AgentEntry(
      name: name,
      role: r,
      sha256: sha256,
      token: token,
      created: created,
      webhook: webhook,
      webhookSecret: webhookSecret,
      webhookSince: webhookSince,
      lastSeen: lastSeen);

  /// A copy with a new token hash (any plain token is dropped).
  AgentEntry withHash(String hash) => AgentEntry(
      name: name,
      role: role,
      sha256: hash,
      created: created,
      webhook: webhook,
      webhookSecret: webhookSecret,
      webhookSince: webhookSince,
      lastSeen: lastSeen);

  /// A copy with the webhook set (both given) or cleared (both null).
  AgentEntry withWebhook(String? url, String? secret, [String? since]) =>
      AgentEntry(
      name: name,
      role: role,
      sha256: sha256,
      token: token,
      created: created,
      webhook: url,
      webhookSecret: secret,
      webhookSince: url == null ? null : since,
      lastSeen: lastSeen);

  /// A copy with [lastSeen] set.
  AgentEntry withLastSeen(String? seen) => AgentEntry(
      name: name,
      role: role,
      sha256: sha256,
      token: token,
      created: created,
      webhook: webhook,
      webhookSecret: webhookSecret,
      webhookSince: webhookSince,
      lastSeen: seen);

  Map<String, Object?> toJson() => {
        'name': name,
        'role': role.name,
        if (sha256 != null) 'sha256': sha256,
        if (token != null) 'token': token,
        if (created != null) 'created': created,
        if (webhook != null) 'webhook': webhook,
        if (webhookSecret != null) 'webhookSecret': webhookSecret,
        if (webhookSince != null) 'webhookSince': webhookSince,
        if (lastSeen != null) 'lastSeen': lastSeen,
      };

  /// Never shows the token or hash.
  @override
  String toString() => 'AgentEntry($name, ${role.name})';
}

/// Parses and validates the agents file text:
/// `{"agents":[{"name":"crx","role":"lead","sha256":"<hex>","created":"..."}]}`
/// (`"token": "<plain>"` instead of `sha256` is accepted for hand-written
/// files). Throws [FormatException] naming the entry, never a token.
List<AgentEntry> parseAgentEntries(String text) {
  final Object? root;
  try {
    root = jsonDecode(text);
  } on FormatException catch (e) {
    throw FormatException('not valid JSON (${e.message})');
  }
  final list = root is Map ? root['agents'] : null;
  if (list is! List) {
    throw const FormatException('expected {"agents": [ ... ]}');
  }
  final out = <AgentEntry>[];
  final names = <String>{};
  final hashes = <String>{};
  for (var i = 0; i < list.length; i++) {
    final e = list[i];
    final where = 'agents[$i]';
    if (e is! Map) throw FormatException('$where is not an object');
    final rawName = e['name'];
    if (rawName is! String) throw FormatException('$where needs a "name"');
    final name = checkAgentName(rawName, where);
    final role = e['role'];
    if (role is! String || AgentRole.byName(role) == null) {
      throw FormatException(
        '$where ($name): unknown role "$role" '
        '(expected ${AgentRole.values.map((r) => r.name).join(', ')})',
      );
    }
    final sha = e['sha256'];
    final token = e['token'];
    if ((sha == null) == (token == null)) {
      throw FormatException('$where ($name): give either sha256 or token');
    }
    if (sha != null &&
        (sha is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha))) {
      throw FormatException(
        '$where ($name): sha256 must be 64 lower-case hex characters',
      );
    }
    if (token != null &&
        (token is! String || token.length < minAgentTokenLength)) {
      throw FormatException(
        '$where ($name): token must be a string of at least '
        '$minAgentTokenLength characters',
      );
    }
    final created = e['created'];
    if (created != null && created is! String) {
      throw FormatException('$where ($name): created must be a string');
    }
    final webhook = e['webhook'];
    final webhookSecret = e['webhookSecret'];
    if (webhook != null && webhook is! String) {
      throw FormatException('$where ($name): webhook must be a string');
    }
    if (webhookSecret != null && webhookSecret is! String) {
      throw FormatException('$where ($name): webhookSecret must be a string');
    }
    final webhookSince = e['webhookSince'];
    if (webhookSince != null && webhookSince is! String) {
      throw FormatException('$where ($name): webhookSince must be a string');
    }
    final lastSeen = e['lastSeen'];
    if (lastSeen != null && lastSeen is! String) {
      throw FormatException('$where ($name): lastSeen must be a string');
    }
    if (!names.add(name)) throw FormatException('duplicate name "$name"');
    final entry = AgentEntry(
      name: name,
      role: AgentRole.byName(role)!,
      sha256: sha as String?,
      token: token as String?,
      created: created as String?,
      webhook: webhook as String?,
      webhookSecret: webhookSecret as String?,
      webhookSince: webhookSince as String?,
      lastSeen: lastSeen as String?,
    );
    if (!hashes.add(entry.hash)) {
      throw FormatException('$where ($name): token is used by another agent');
    }
    out.add(entry);
  }
  return out;
}

/// [name] if it is a clean agent name, else a [FormatException].
/// Names refused for new agents: they could pass for a person or a system
/// label in comments, assignees and history.
const reservedAgentNames = {
  'all', 'tm', 'bot', 'org', 'system', 'maus', 'openbot', 'admin', 'root', //
  'human', 'user', 'me', 'none', 'agent', '.', '..',
};

/// The stricter check for creating an agent: [checkAgentName] plus the
/// [reservedAgentNames], a leading letter or digit, and (case-insensitive)
/// [forbid], e.g. the login of whoever is creating it. The loader does not
/// use this, so an existing file keeps working.
String checkNewAgentName(String name, {String? forbid}) {
  final n = checkAgentName(name);
  if (!RegExp(r'^[a-z0-9]').hasMatch(n)) {
    throw const FormatException('name must start with a letter or digit');
  }
  if (reservedAgentNames.contains(n) ||
      (forbid != null && forbid.isNotEmpty && forbid.toLowerCase() == n)) {
    throw FormatException('name "$n" is reserved');
  }
  return n;
}

String checkAgentName(String name, [String where = 'name']) {
  final clean = cleanName(name);
  if (clean == null) throw FormatException('$where has an empty name');
  if (clean != name) {
    throw FormatException(
      '$where name "$name" is not clean; use "$clean" '
      '(lower case letters, digits and ._- only)',
    );
  }
  if (clean == reservedRecipient) {
    throw FormatException('$where name "$clean" is reserved');
  }
  return clean;
}

bool _constEq(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

/// File-backed registry. Re-reads the file when its stat changes (one `stat`
/// per lookup), so adding, revoking or changing a role needs no restart. A
/// file that cannot be read or fails validation denies everyone (fail
/// closed) until it is fixed; [onProblem] hears about it once per change.
class FileAgentRegistry implements AgentRegistry {
  FileAgentRegistry(this.path,
      {void Function(String)? onProblem, DateTime Function()? clock})
      : _onProblem = onProblem,
        _clock = clock ?? DateTime.now {
    _entries = readAgentEntries(path, requireFile: true); // throws at start
    _stamp = _statStamp();
  }

  final String path;
  final void Function(String)? _onProblem;
  final DateTime Function() _clock;

  /// Last time each name's lastSeen was written by this registry.
  final _touched = <String, DateTime>{};
  late List<(List<int>, AgentEntry)> _table = const [];
  late List<AgentEntry> _entriesField;
  String _stamp = '';

  set _entries(List<AgentEntry> v) {
    _entriesField = v;
    _table = [for (final e in v) (utf8.encode(e.hash), e)];
  }

  String _statStamp() {
    final s = FileStat.statSync(path);
    return '${s.type}|${s.modified.microsecondsSinceEpoch}|'
        '${s.changed.microsecondsSinceEpoch}|${s.size}';
  }

  void _refresh() {
    final now = _statStamp();
    if (now == _stamp) return;
    _stamp = now;
    try {
      _entries = readAgentEntries(path, requireFile: true);
    } on FormatException catch (e) {
      _entries = const [];
      _onProblem?.call('agents file rejected, denying all: ${e.message}');
    }
  }

  @override
  AgentIdentity? lookup(String bearerToken) {
    _refresh();
    final got = utf8.encode(hashAgentToken(bearerToken));
    AgentEntry? hit;
    for (final (want, e) in _table) {
      if (_constEq(got, want)) hit = e; // no early exit
    }
    if (hit != null) _touch(hit);
    return hit?.identity;
  }

  /// The registered agents (name, role), for the MCP `members` tool.
  List<({String name, String role})> roster() {
    _refresh();
    return [
      for (final e in _entriesField) (name: e.name, role: e.role.name),
    ];
  }

  /// Records that [e] just authenticated: at most one write a minute per
  /// agent, under the same lock as add and revoke, re-reading the file so no
  /// concurrent edit is lost. A failure (locked-out disk, bad file) is
  /// ignored: last seen is a nicety, never a reason to refuse a request.
  void _touch(AgentEntry e) {
    final now = _clock();
    final before = _touched[e.name];
    if (before != null && now.difference(before) < lastSeenInterval) return;
    final stored = DateTime.tryParse(e.lastSeen ?? '');
    if (stored != null && now.difference(stored) < lastSeenInterval) {
      _touched[e.name] = now;
      return;
    }
    _touched[e.name] = now;
    try {
      markAgentSeen(path, e.name, now);
    } on Object {
      // ignore
    }
  }

  @override
  AgentIdentity? current(String name) {
    _refresh();
    for (final e in _entriesField) {
      if (e.name == name) return e.identity;
    }
    return null;
  }
}

/// Reads and validates the agents file. A missing file is an empty list
/// unless [requireFile]. Throws [FormatException] (message names the file,
/// never a token).
List<AgentEntry> readAgentEntries(String path, {bool requireFile = false}) {
  final f = File(path);
  if (!f.existsSync()) {
    if (requireFile) throw FormatException('cannot read $path: no such file');
    return [];
  }
  final String text;
  try {
    text = f.readAsStringSync();
  } on FileSystemException catch (e) {
    throw FormatException('cannot read $path: ${e.message}');
  }
  try {
    return parseAgentEntries(text);
  } on FormatException catch (e) {
    throw FormatException('$path: ${e.message}');
  }
}

/// Writes [entries] atomically: an unpredictably named temp file in the same
/// folder, restricted to mode 600 while still empty (a failing chmod aborts),
/// then renamed over [path]. Plain `token` entries are stored as `sha256`, so
/// a plaintext token never persists through a rewrite.
void writeAgentEntries(String path, List<AgentEntry> entries) {
  final f = File(path);
  f.parent.createSync(recursive: true);
  final rnd = Random.secure();
  final suffix = [for (var i = 0; i < 8; i++) rnd.nextInt(256)]
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();
  final tmp = File('$path.tmp-$suffix');
  tmp.createSync(exclusive: true);
  try {
    final r = Process.runSync('/bin/chmod', ['600', tmp.path]);
    if (r.exitCode != 0) {
      throw FileSystemException('cannot restrict ${tmp.path} to mode 600');
    }
    final stored = [
      for (final e in entries)
        e.token == null
            ? e
            : AgentEntry(
                name: e.name,
                role: e.role,
                sha256: e.hash,
                created: e.created,
                webhook: e.webhook,
                webhookSecret: e.webhookSecret,
                webhookSince: e.webhookSince,
                lastSeen: e.lastSeen,
              ),
    ];
    tmp.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert({
            'agents': [for (final e in stored) e.toJson()],
          })}\n',
      flush: true,
    );
    tmp.renameSync(path);
  } finally {
    if (tmp.existsSync()) tmp.deleteSync();
  }
}

/// Runs [body] holding an exclusive lock on `$path.lock` (blocks across
/// processes), so concurrent add, revoke and role changes do not lose edits.
T _locked<T>(String path, T Function() body) {
  final lockFile = File('$path.lock');
  lockFile.parent.createSync(recursive: true);
  final raf = lockFile.openSync(mode: FileMode.append);
  try {
    raf.lockSync(FileLock.blockingExclusive);
    return body();
  } finally {
    try {
      raf.unlockSync();
    } catch (_) {}
    raf.closeSync();
  }
}

/// Default agents file: `DAVDART_AGENTS_FILE`, else
/// `~/.config/davdart/agents.json`.
String defaultAgentsFile(Map<String, String> env) {
  final p = env['DAVDART_AGENTS_FILE'];
  if (p != null && p.isNotEmpty) return p;
  final home = env['HOME'] ?? '.';
  return '$home/.config/davdart/agents.json';
}

/// Thrown by [addAgent] when the name is taken.
class AgentExistsException extends FormatException {
  AgentExistsException(String name)
      : super('agent "$name" already exists (revoke it first)');
}

/// 32 random bytes, base64url, no padding.
String _randomSecret() {
  final rnd = Random.secure();
  return base64Url
      .encode([for (var i = 0; i < 32; i++) rnd.nextInt(256)])
      .replaceAll('=', '');
}

/// [url] if it is an http(s) URL with a host and no credentials, else a
/// [FormatException] (the message never repeats the URL).
String checkWebhookUrl(String url) {
  final u = Uri.tryParse(url.trim());
  if (u == null ||
      !u.hasScheme ||
      (u.scheme != 'http' && u.scheme != 'https') ||
      u.host.isEmpty ||
      u.userInfo.isNotEmpty ||
      u.hasFragment) {
    throw const FormatException(
      'webhook url must be an http(s) URL with a host, no credentials, no #',
    );
  }
  return u.toString();
}

/// Adds an agent and returns its new token (shown once: only its hash is
/// stored). 32 random bytes, base64url.
String addAgent(String path, String name, AgentRole role,
    {DateTime? now, String? forbidName}) {
  final n = checkNewAgentName(name, forbid: forbidName);
  return _locked(path, () {
    final entries = readAgentEntries(path);
    if (entries.any((e) => e.name == n)) throw AgentExistsException(n);
    final token = _randomSecret();
    entries.add(AgentEntry(
      name: n,
      role: role,
      sha256: hashAgentToken(token),
      created: (now ?? DateTime.now()).toUtc().toIso8601String(),
    ));
    writeAgentEntries(path, entries);
    return token;
  });
}

/// Removes an agent; false when it did not exist.
bool revokeAgent(String path, String name) => _locked(path, () {
      final entries = readAgentEntries(path);
      final left = entries.where((e) => e.name != name).toList();
      if (left.length == entries.length) return false;
      writeAgentEntries(path, left);
      return true;
    });

/// Sets an agent's last-seen time; false when it does not exist (or the file
/// is missing). Same lock as the other edits.
bool markAgentSeen(String path, String name, DateTime when) =>
    _locked(path, () {
      if (!File(path).existsSync()) return false;
      final entries = readAgentEntries(path);
      final i = entries.indexWhere((e) => e.name == name);
      if (i < 0) return false;
      entries[i] = entries[i].withLastSeen(when.toUtc().toIso8601String());
      writeAgentEntries(path, entries);
      return true;
    });

/// Changes an agent's role; false when it does not exist.
bool setAgentRole(String path, String name, AgentRole role) =>
    _locked(path, () {
      final entries = readAgentEntries(path);
      final i = entries.indexWhere((e) => e.name == name);
      if (i < 0) return false;
      entries[i] = entries[i].withRole(role);
      writeAgentEntries(path, entries);
      return true;
    });

/// Replaces an agent's token and returns the new one (shown once); null when
/// the agent does not exist. The old token stops working.
String? rotateAgentToken(String path, String name) => _locked(path, () {
      final entries = readAgentEntries(path);
      final i = entries.indexWhere((e) => e.name == name);
      if (i < 0) return null;
      final token = _randomSecret();
      entries[i] = entries[i].withHash(hashAgentToken(token));
      writeAgentEntries(path, entries);
      return token;
    });

/// Result of [updateAgent]: the stored entry and, when a webhook URL was just
/// set, its new secret (shown once).
class AgentUpdate {
  const AgentUpdate(this.entry, this.newWebhookSecret);
  final AgentEntry entry;
  final String? newWebhookSecret;
}

/// Changes an agent's [role] and/or webhook in one locked write. With
/// [setWebhook], [webhookUrl] sets the URL (validated, new secret generated)
/// or, when null, clears the webhook and its secret. Null result: no such
/// agent.
AgentUpdate? updateAgent(
  String path,
  String name, {
  AgentRole? role,
  bool setWebhook = false,
  String? webhookUrl,
}) {
  final url = setWebhook && webhookUrl != null
      ? checkWebhookUrl(webhookUrl)
      : null;
  return _locked(path, () {
    final entries = readAgentEntries(path);
    final i = entries.indexWhere((e) => e.name == name);
    if (i < 0) return null;
    var e = entries[i];
    if (role != null) e = e.withRole(role);
    String? secret;
    if (setWebhook) {
      secret = url == null ? null : _randomSecret();
      e = e.withWebhook(url, secret, DateTime.now().toUtc().toIso8601String());
    }
    entries[i] = e;
    writeAgentEntries(path, entries);
    return AgentUpdate(e, secret);
  });
}
