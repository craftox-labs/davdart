import 'dart:convert';
import 'dart:io';

import 'package:davdart/agent_registry.dart';
import 'package:davdart/davdart.dart';
import 'package:davdart/io.dart';
import 'package:http/http.dart' as http;

/// Thin command-line front-end over [ItemService] and [CollectionService].
/// Config: a key=value file (url, user, password) or DAVDART_* environment
/// variables, which win.
Future<void> main(List<String> args) async {
  exitCode = await runCli(args);
}

const usageText = '''usage: davdart COMMAND [ARGS] [OPTIONS]
generic commands (a "kind" is card, note, task, event or update: a card is work on the Board, a task an action item, a note reference, an update a project status report; ID is a uid, href or exact title):
  overview [--depth N] [--under ID|--project P] compact tree and counts
  list [--kind K|all] [--tag T]... [--status S] [--assignee NAME|none] [--under ID] [--no-folders] [--limit N] [--offset N]
  get ID [--kind K]
  create TITLE --kind K [--body TEXT|--stdin] [--tags a,b] [--status S] [--under ID] [--folder] [--health H]
         [--due DATE] [--priority 0-9] [--start WHEN] [--end WHEN] [--location TEXT] [--assignee NAME]
         status update: create TITLE --kind update --under PROJECT --health on-track|at-risk|off-track [--body TEXT|--stdin]
         (list --kind update [--under PROJECT] shows updates newest first with health and date)
  convert ID --to card|note   (a note becomes a card, with status backlog if it has none, or back to a note)
  migrate-cards [--dry-run]   (every note with a status that is not a folder or system note becomes a card;
                               a real run needs --allow-admin)
  update ID [--kind K] [--title T] [--body TEXT|--stdin] [--location L] [--start W] [--end W] [--assignee NAME|none]
  assign ID NAME | unassign ID   (tasks, notes, events: who the item is for; opens an inbox item
                                  for the assignee, reason assigned, also for yourself)
  move ID TARGET|top
  move-to ID --to-collection HREF|NAME --backup-dir DIR --allow-admin [--under FOLDER] [--no-subtree]
          [--allow-unreadable]   (copy to another collection, verify, delete originals; use --dry-run first)
  tag ID [--add a,b] [--remove a,b] [--set a,b]
  status ID STATUS|none
  due ID DATE|none            (tasks; a card: YYYY-MM-DD, kept as a "due:" header line)
  priority ID N|none          (tasks and notes; notes: high|medium|low or 1/5/9)
  rank ID top|bottom|before OTHER|after OTHER|none   (order inside the item's status column)
  comment add TARGET TEXT|--stdin [--mention a,b] [--agent] [--external]
  comment list TARGET [--external]      comment edit UID TEXT|--stdin [--mention a,b]
  comment delete UID                    (edit and delete: only the author's own comments)
  inbox add TITLE [--body TEXT|--stdin] [--to NAME] [--target ID] [--project NAME|UID] [--external]
  inbox list [--for NAME|all] [--all]   (--all includes closed; default for: the actor)
  inbox wait [--timeout N]   (long poll, default 25 s, max 50: prints the actor's open items that
                              arrive after the call started, none at timeout; loop it to wake on news)
  inbox assign UID PROJECT | unassign UID   (PROJECT: name or uid of a project folder)
  inbox close UID | open UID | delete UID | purge    (closed items are purged after 30 days)
  delete ID [--kind K] [--no-adopt]
  history [ID] [--limit N] [--actor NAME]   (activity log: who changed what, one sentence each, newest first; with ID
                                              only that item; entries are the trails the items carry: shared by every client)
  revert ENTRY [--force]                    (restore the previous value of what that entry changed; answers
                                              "changed since" when the item moved on, --force overrides;
                                              deleted items, comments and bulk entries are not revertable)
  collections list | probe [ID] | create NAME [--components VJOURNAL,VTODO,VEVENT]
              | rename ID NAME | delete ID --confirm NAME [--non-empty] [--allow-unreadable] [--backup-dir DIR]
actor: --as NAME (else config actor, DAVDART_ACTOR, or tm) names who comments or captures.
  Created items record the actor as creator (--agent marks an agent); the app shows a quiet dot on others'.
options: --collection HREF|NAME (item commands: another collection under the home; default the configured one),
  --json (machine output), --dry-run (preview a write), --read-only (refuse item writes;
  also DAVDART_READ_ONLY=1), --allow-admin (needed for collections create, rename, delete, migrate-cards)
aliases (old output kept): list, board (cards only: plain status notes need migrate-cards), show TEXT, add TITLE [BODY], new TITLE [--id I --status S
  --owner O --decided-by D --github-ref R --tags a,b --under ID] (body on stdin), set-status MATCH STATUS,
  append MATCH (text on stdin), task TITLE [--tags a,b --status S] (description on stdin),
  folder TITLE [--under MATCH] (text on stdin), export DIR [--no-threads] (backup: includes comment/inbox notes), rm UID
dates: YYYY-MM-DD or YYYY-MM-DDTHH:MM[:SS][Z]
agents (MCP per-agent tokens; no network; file: --file PATH, else DAVDART_AGENTS_FILE, else ~/.config/davdart/agents.json):
  agents add NAME --role reader|contributor|lead [--spaces HREF,HREF]   (prints the token ONCE; the file keeps only its sha256;
                                                    without --spaces the agent may use every Space)
  agents list | revoke NAME | role NAME ROLE        (the MCP server picks changes up on the next request)
  agents spaces NAME HREF,HREF|all|none             (limit the agent to those Spaces; all = no limit; none = no Space)
  agents webhook NAME URL|off                       (prints the signing secret ONCE; deliveries: see docs/webhooks.md)
exit codes: 0 ok, 1 failed, 2 usage, 3 refused by an access flag
config: url (the collection), user, password, optional home (calendar home for collections) in
~/.config/davdart/credentials (key=value lines) or DAVDART_URL, DAVDART_USER, DAVDART_PASSWORD, DAVDART_HOME''';

/// Raised for bad arguments (exit 2).
class UsageError implements Exception {
  UsageError(this.message);
  final String message;
}

/// Raised when an access flag forbids the command (exit 3).
class RefusedError implements Exception {
  RefusedError(this.message);
  final String message;
}

const _boolFlags = {
  'json',
  'dry-run',
  'read-only',
  'allow-admin',
  'folder',
  'stdin',
  'no-folders',
  'no-adopt',
  'non-empty',
  'allow-unreadable',
  'no-subtree',
  'agent',
  'force',
  'external',
  'all',
  'no-threads',
};

/// Parsed command line: positionals, value options (repeatable) and flags.
class Parsed {
  Parsed(this.positional, this.opts, this.flags);
  final List<String> positional;
  final Map<String, List<String>> opts;
  final Set<String> flags;

  String? opt(String k) => opts[k]?.last;
  List<String> all(String k) => opts[k] ?? const [];
  bool flag(String k) => flags.contains(k);

  static Parsed parse(List<String> args) {
    final pos = <String>[];
    final opts = <String, List<String>>{};
    final flags = <String>{};
    for (var i = 0; i < args.length; i++) {
      final a = args[i];
      if (a.startsWith('--') && a.length > 2) {
        var k = a.substring(2);
        String? v;
        final eq = k.indexOf('=');
        if (eq > 0) {
          v = k.substring(eq + 1);
          k = k.substring(0, eq);
        }
        if (_boolFlags.contains(k)) {
          if (v != null) throw UsageError('--$k takes no value');
          flags.add(k);
        } else {
          if (v == null) {
            if (i + 1 >= args.length) throw UsageError('--$k needs a value');
            v = args[++i];
          }
          (opts[k] ??= []).add(v);
        }
      } else {
        pos.add(a);
      }
    }
    return Parsed(pos, opts, flags);
  }
}

List<String> _csv(String? s) => (s ?? '')
    .split(',')
    .map((t) => t.trim())
    .where((t) => t.isNotEmpty)
    .toList();

const _itemWrites = {
  'create', 'update', 'move', 'move-to', 'tag', 'status', 'due', 'priority',
  'rank', 'delete', 'assign', 'unassign', 'revert', 'convert',
  'migrate-cards',
  // aliases
  'add', 'new', 'set-status', 'append', 'task', 'folder', 'rm',
};

const _commentWrites = {'add', 'edit', 'delete'};
const _inboxWrites = {
  'add',
  'close',
  'open',
  'purge',
  'delete',
  'assign',
  'unassign',
};

/// The journal client for [collection] and its paired calendar client, when
/// the server advertises one. One PROPFIND per collection, cached by the
/// caller for this run; servers without the pairing property stay legacy.
Future<(CalDavClient, CalDavClient?)> _clientsFor(
  Uri collection, {
  required String username,
  required String password,
  http.Client? httpClient,
}) async {
  final journal = CalDavClient(
    collection: collection,
    username: username,
    password: password,
    client: httpClient,
  );
  final paired = await CalDavClient.readPairing(
    collection,
    username: username,
    password: password,
    client: httpClient,
  );
  return (
    journal,
    paired == null
        ? null
        : CalDavClient(
            collection: paired,
            username: username,
            password: password,
            client: httpClient,
          ),
  );
}

/// Runs the CLI and returns the exit code. [config], [env], [out], [err],
/// [readStdin] and [httpClient] are injectable for tests.
Future<int> runCli(
  List<String> args, {
  Map<String, String>? config,
  Map<String, String>? env,
  StringSink? out,
  StringSink? err,
  Future<String> Function()? readStdin,
  http.Client? httpClient,
  String? defaultBackupDir,
}) async {
  final o = out ?? stdout;
  final e = err ?? stderr;
  final environ = env ?? Platform.environment;
  Parsed p;
  try {
    p = Parsed.parse(args);
  } on UsageError catch (x) {
    e.writeln(x.message);
    return 2;
  }
  final json = p.flag('json');
  int fail(int code, String msg) {
    e.writeln(json ? jsonEncode({'error': msg}) : msg);
    return code;
  }

  if (p.positional.isEmpty) {
    e.writeln(usageText);
    return 2;
  }
  final cmd = p.positional.first;
  final rest = p.positional.sublist(1);
  if (cmd == 'agents') return _agentsCommand(p, rest, environ, o, e);
  const known = {
    'overview',
    'list',
    'get',
    'collections',
    'board',
    'show',
    'export',
    'comment',
    'inbox',
    'history',
    ..._itemWrites,
  };
  if (!known.contains(cmd)) {
    e.writeln('unknown command $cmd\n$usageText');
    return 2;
  }

  // Access gates, before any network use.
  final ro = p.flag('read-only') ||
      const {'1', 'true', 'yes'}
          .contains((environ['DAVDART_READ_ONLY'] ?? '').toLowerCase());
  final sub = rest.isEmpty ? '' : rest.first;
  final isAdmin = (cmd == 'collections' &&
          const {'create', 'rename', 'delete'}.contains(sub)) ||
      cmd == 'move-to' ||
      (cmd == 'migrate-cards' && !p.flag('dry-run'));
  final threadWrite = (cmd == 'comment' && _commentWrites.contains(sub)) ||
      (cmd == 'inbox' && _inboxWrites.contains(sub));
  if ((_itemWrites.contains(cmd) || threadWrite) && ro) {
    return fail(3,
        'refused: read-only mode (--read-only or DAVDART_READ_ONLY=1) forbids "$cmd"');
  }
  if (isAdmin) {
    if (ro) {
      return fail(3, 'refused: read-only mode forbids "$cmd"');
    }
    if (!p.flag('allow-admin')) {
      return fail(3, 'refused: "$cmd" needs --allow-admin');
    }
  }

  final cfg = config ?? loadConfig();
  final url = cfg['url'], user = cfg['user'], pass = cfg['password'];
  if (url == null || user == null || pass == null) {
    e.writeln('$usageText\nmissing url, user or password in the config');
    return 2;
  }

  /// Resolves a collection href or exact name under the home; only a
  /// collection the home lists is reachable.
  Future<Uri> resolveCollection(String want) async {
    final h = cfg['home'] ?? environ['DAVDART_HOME'];
    final base = Uri.parse(url);
    final segs = base.pathSegments.where((s) => s.isNotEmpty).toList();
    final home = h != null && h.isNotEmpty
        ? Uri.parse(h)
        : base.replace(
            path: '/${segs.take(segs.length - 1).join('/')}/', query: null);
    final cs = CollectionService(
        home: home, username: user, password: pass, httpClient: httpClient);
    String sl(String x) => x.endsWith('/') ? x : '$x/';
    final u = cs.home.resolve(want.trim());
    final all = await cs.list();
    var hits = all
        .where((c) =>
            c.href.host == u.host &&
            c.href.port == u.port &&
            sl(c.href.path) == sl(u.path))
        .toList();
    if (hits.isEmpty) hits = all.where((c) => c.name == want.trim()).toList();
    if (hits.isEmpty) {
      throw ItemServiceException(
          'no collection "$want" under the home (see: collections list)');
    }
    if (hits.length > 1) {
      throw ItemServiceException(
          '${hits.length} collections are named "$want"; pass the href');
    }
    return hits.single.href;
  }

  var target = Uri.parse(url);
  final want = p.opt('collection');
  Uri? moveTarget;
  late final CalDavClient client;
  CalDavClient? calendarClient;
  try {
    if (want != null && cmd != 'collections') {
      target = await resolveCollection(want);
    }
    if (cmd == 'move-to') {
      final to = p.opt('to-collection');
      if (to == null) throw UsageError('move-to needs --to-collection');
      moveTarget = await resolveCollection(to);
    }
    final clients = await _clientsFor(
      target,
      username: user,
      password: pass,
      httpClient: httpClient,
    );
    client = clients.$1;
    calendarClient = clients.$2;
  } on ItemServiceException catch (x) {
    return fail(1, x.message);
  } on UsageError catch (x) {
    return fail(2, x.message);
  } on CalDavException catch (x) {
    return fail(1, 'server: $x');
  } on Object catch (x) {
    return fail(1, 'cannot read pairing: $x');
  }
  final actorName =
      cleanName(p.opt('as') ?? cfg['actor'] ?? environ['DAVDART_ACTOR']);
  final svc = ItemService(
    client,
    calendarClient: calendarClient,
    actor: actorName,
    actorKind: p.flag('agent') ? 'agent' : 'human',
  );
  final ctx = _Ctx(
    p: p,
    o: o,
    e: e,
    svc: svc,
    json: json,
    dry: p.flag('dry-run'),
    readStdin: readStdin ??
        () async =>
            (await stdin.transform(const SystemEncoding().decoder).join())
                .trim(),
    client: client,
    cfg: cfg,
    env: environ,
    httpClient: httpClient,
    defaultBackupDir: defaultBackupDir,
    moveTarget: moveTarget,
  );
  try {
    await ctx.run(cmd, rest);
    return 0;
  } on UsageError catch (x) {
    return fail(2, x.message);
  } on RefusedError catch (x) {
    return fail(3, x.message);
  } on ItemServiceException catch (x) {
    return fail(1, x.message);
  } on CollectionSafetyException catch (x) {
    return fail(1, x.message);
  } on CalDavException catch (x) {
    return fail(1, 'server: $x');
  } on FormatException catch (x) {
    return fail(2, x.message);
  } finally {
    // A caller-supplied http client stays open.
    if (httpClient == null) {
      client.close();
      calendarClient?.close();
    }
  }
}

class _Ctx {
  _Ctx({
    required this.p,
    required this.o,
    required this.e,
    required this.svc,
    required this.json,
    required this.dry,
    required this.readStdin,
    required this.client,
    required this.cfg,
    required this.env,
    required this.httpClient,
    required this.defaultBackupDir,
    this.moveTarget,
  });
  final Parsed p;
  final StringSink o;
  final StringSink e;
  final ItemService svc;
  final bool json;
  final bool dry;
  final Future<String> Function() readStdin;
  final CalDavClient client;
  final Map<String, String> cfg;
  final Map<String, String> env;
  final http.Client? httpClient;
  final String? defaultBackupDir;
  final Uri? moveTarget;

  /// `--kind card`: a card is a note marked with the card tag.
  bool get cardKind => p.opt('kind')?.toLowerCase().trim() == 'card';

  /// `--kind update`: a project status update, a note with the update tag.
  bool get updateKind => p.opt('kind')?.toLowerCase().trim() == 'update';

  ItemKind? get kind => p.opt('kind') == null || p.opt('kind') == 'all'
      ? null
      : cardKind || updateKind
          ? ItemKind.note
          : ItemKind.parse(p.opt('kind')!);

  void emit(Object? j) => o.writeln(jsonEncode(j));

  String _need(List<String> rest, int i, String what) {
    if (rest.length <= i) throw UsageError('${p.positional.first} needs $what');
    return rest[i];
  }

  int _int(String? s, int def, String name) {
    if (s == null) return def;
    return int.tryParse(s) ?? (throw UsageError('--$name needs a number'));
  }

  Future<String?> _body() async {
    if (p.flag('stdin')) return readStdin();
    return p.opt('body');
  }

  /// Resolves [q] to one item: exact uid, href or title through the service,
  /// else (the old CLI habit) a unique title substring or plan item id.
  Future<ItemData> resolve(String q, {ItemKind? kind}) async {
    try {
      return await svc.get(q, kind: kind);
    } on ItemServiceException catch (x) {
      if (!x.message.startsWith('no item matches')) rethrow;
    }
    final low = q.toLowerCase();
    final page = await svc.list(kind: kind, includeFolders: true, limit: 500);
    final hits = page.items.where((i) {
      if (i.title.toLowerCase().contains(low)) return true;
      if (i.kind != ItemKind.note) return false;
      return PlanItem.fromNote(Note(
                  uid: i.uid,
                  summary: i.title,
                  description: i.body,
                  categories: i.tags))
              .itemId ==
          q;
    }).toList();
    if (hits.isEmpty) throw ItemServiceException('no item matches "$q"');
    if (hits.length > 1) {
      throw ItemServiceException(
          '${hits.length} items match "$q": ${hits.map((h) => h.title).join(' | ')}');
    }
    return hits.single;
  }

  /// Prints a write result: JSON, or [text] (plain) / a change summary.
  void done(ItemChange c, String text) {
    if (json) {
      emit(c.toJson());
    } else if (c.dryRun) {
      o.writeln('dry run, nothing changed:');
      for (final ch in c.changes) {
        o.writeln('  $ch');
      }
    } else {
      o.writeln(text);
    }
    if (json) return;
    for (final i in c.inbox) {
      o.writeln('  inbox ${i.uid} for ${i.recipient} (assigned)');
    }
    for (final i in c.inboxClosed) {
      o.writeln('  closed inbox ${i.uid} for ${i.recipient}');
    }
  }

  String listLine(ItemData i, {required bool withKind}) => [
        i.uid,
        if (withKind) i.isCard ? 'card' : i.kind.name,
        i.status ?? '-',
        i.tags.join(','),
        i.title
      ].join('\t');

  static String _day(DateTime? d) =>
      d == null ? '-' : d.toUtc().toIso8601String().substring(0, 10);

  /// `uid  date  health  title` for a status update.
  String listUpdateLine(ItemData i) =>
      [i.uid, _day(i.created), i.health ?? '-', i.title].join('\t');

  void showItem(ItemData i) {
    o.writeln('# ${i.title}');
    o.writeln('uid: ${i.uid}');
    o.writeln(
        'kind: ${i.isCard ? 'card' : i.isUpdate ? 'update' : i.kind.name}');
    if (i.health != null) o.writeln('health: ${i.health}');
    if (i.isUpdate) o.writeln('date: ${_day(i.created)}');
    o.writeln('categories: ${i.tags.join(", ")}');
    if (i.status != null) o.writeln('status: ${i.status}');
    if (i.parentUid != null) o.writeln('parent: ${i.parentUid}');
    if (i.due != null) o.writeln('due: ${i.due}');
    if (i.priority != null) o.writeln('priority: ${i.priority}');
    if (i.rank != null) o.writeln('rank: ${i.rank}');
    if (i.assignee != null) o.writeln('assignee: ${i.assignee}');
    if (i.start != null) o.writeln('start: ${i.start}');
    if (i.end != null) o.writeln('end: ${i.end}');
    if (i.location != null && i.location!.isNotEmpty) {
      o.writeln('location: ${i.location}');
    }
    o.writeln('\n${i.body}\n');
  }

  void tree(List<OverviewNode> nodes, int depth) {
    for (final n in nodes) {
      final tag = n.folder ? '[folder] ' : '';
      final st = n.status == null ? '' : ' (${n.status})';
      o.writeln(
          '${'  ' * depth}$tag${n.title}$st  ${n.kind.name} ${n.uid}${n.hiddenChildren > 0 ? '  +${n.hiddenChildren} more' : ''}');
      tree(n.children, depth + 1);
    }
  }

  static String _today() {
    final d = DateTime.now();
    String t(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${t(d.month)}-${t(d.day)}';
  }

  /// Old plan-item behaviour: bump the `updated` header after a change.
  Future<void> bumpUpdated(ItemData i) async {
    if (i.kind != ItemKind.note || dry) return;
    final fresh = await svc.get(i.uid, kind: ItemKind.note);
    final n = Note(
        uid: fresh.uid,
        summary: fresh.title,
        description: fresh.body,
        categories: List.of(fresh.tags));
    final pi = PlanItem.fromNote(n);
    if (pi.fields.isEmpty) return;
    pi.setField('updated', _today());
    pi.apply();
    if (n.description != fresh.body) {
      await svc.update(fresh.uid, kind: ItemKind.note, body: n.description);
    }
  }

  /// Who is acting: `--as`, else the config key `actor`, else DAVDART_ACTOR,
  /// else `tm`.
  String get actor {
    final a = cleanName(p.opt('as') ?? cfg['actor'] ?? env['DAVDART_ACTOR']);
    return a ?? 'tm';
  }

  /// `agent` with `--agent`, else `human`: how the actor is recorded as the
  /// creator of what `create`, `add`, `new`, `task` and `folder` make.
  /// `me` in a filter is the actor.
  String? _meAlias(String? v) => v?.toLowerCase() == 'me' ? actor : v;

  String get creatorKind => p.flag('agent') ? 'agent' : 'human';

  static String _firstLine(String s) {
    final t = s.trim();
    final i = t.indexOf('\n');
    return i < 0 ? t : '${t.substring(0, i)} ...';
  }

  String _commentLine(Comment c) => [
        c.uid,
        c.created?.toIso8601String() ?? '-',
        '${c.author}${c.authorKind == 'agent' ? ' (agent)' : ''}${c.edited ? ' (edited)' : ''}',
        _firstLine(c.body),
      ].join('\t');

  String _inboxLine(InboxItem i) => [
        i.uid,
        i.closed ? 'closed' : 'open',
        i.reason.name,
        i.recipient,
        i.from,
        i.created?.toIso8601String() ?? '-',
        i.title,
        if (i.projectUid != null) 'project:${i.projectUid}',
      ].join('\t');

  void _showResult(CommentResult r, String text) {
    if (json) {
      emit(r.toJson());
      return;
    }
    if (r.dryRun) o.writeln('dry run, nothing changed:');
    o.writeln(text);
    for (final i in r.notified) {
      o.writeln('  inbox ${i.uid} for ${i.recipient}');
    }
  }

  Future<void> comment(List<String> rest) async {
    final sub = _need(rest, 0, 'add, list, edit or delete');
    final ext = p.flag('external');
    switch (sub) {
      case 'add':
        final target = _need(rest, 1, 'a TARGET');
        final text =
            p.flag('stdin') ? await readStdin() : _need(rest, 2, 'TEXT');
        final r = await svc.addComment(target, text,
            author: actor,
            authorKind: p.flag('agent') ? 'agent' : 'human',
            mentions: _csv(p.opt('mention')),
            external: ext,
            dryRun: dry);
        _showResult(r, 'commented ${r.comment.uid}');
      case 'list':
        final t =
            await svc.getThread(_need(rest, 1, 'a TARGET'), external: ext);
        if (json) {
          emit(t.toJson());
        } else {
          for (final c in t.comments) {
            o.writeln(_commentLine(c));
          }
        }
      case 'edit':
        final text =
            p.flag('stdin') ? await readStdin() : _need(rest, 2, 'TEXT');
        final r = await svc.editComment(_need(rest, 1, 'a comment UID'),
            body: text,
            mentions: _csv(p.opt('mention')),
            actor: actor,
            dryRun: dry);
        _showResult(r, 'edited ${r.comment.uid}');
      case 'delete':
        final r = await svc.deleteComment(_need(rest, 1, 'a comment UID'),
            actor: actor, dryRun: dry);
        _showResult(r, 'deleted ${r.comment.uid}');
      default:
        throw UsageError('comment needs add, list, edit or delete');
    }
  }

  Future<void> inbox(List<String> rest) async {
    final sub = _need(
        rest, 0, 'add, list, wait, assign, unassign, close, open or purge');
    void show(InboxChange c) {
      if (json) {
        emit(c.toJson());
      } else {
        if (c.dryRun) o.writeln('dry run, nothing changed:');
        o.writeln('${c.action} ${c.item.uid}');
      }
    }

    switch (sub) {
      case 'add':
        final title = _need(rest, 1, 'a TITLE');
        show(await svc.addInboxItem(title,
            body: await _body() ?? '',
            recipient: p.opt('to'),
            from: actor,
            target: p.opt('target'),
            project: p.opt('project'),
            external: p.flag('external'),
            dryRun: dry));
      case 'assign':
        show(await svc.assignInbox(_need(rest, 1, 'an inbox UID'),
            project: _need(rest, 2, 'a PROJECT'), dryRun: dry));
      case 'unassign':
        show(
            await svc.assignInbox(_need(rest, 1, 'an inbox UID'), dryRun: dry));
      case 'list':
        final f = p.opt('for') ?? actor;
        final items = await svc.listInbox(
            recipient: f.toLowerCase() == 'all' ? null : f,
            includeClosed: p.flag('all'));
        if (json) {
          emit({
            'count': items.length,
            'items': [for (final i in items) i.toJson()],
          });
        } else {
          for (final i in items) {
            o.writeln(_inboxLine(i));
          }
        }
      case 'wait':
        final secs = (int.tryParse(p.opt('timeout') ?? '25') ??
                (throw UsageError('--timeout needs a whole number of seconds')))
            .clamp(1, 50);
        final seen = {
          for (final i in await svc.listInbox(recipient: actor))
            if (!i.closed) i.uid,
        };
        final end = DateTime.now().add(Duration(seconds: secs));
        var fresh = <InboxItem>[];
        while (true) {
          final left = end.difference(DateTime.now());
          if (left <= Duration.zero) break;
          await Future<void>.delayed(left < const Duration(seconds: 3)
              ? left
              : const Duration(seconds: 3));
          fresh = [
            for (final i in await svc.listInbox(recipient: actor))
              if (!i.closed && !seen.contains(i.uid)) i,
          ];
          if (fresh.isNotEmpty) break;
        }
        if (json) {
          emit({
            'count': fresh.length,
            'items': [for (final i in fresh) i.toJson()],
          });
        } else {
          for (final i in fresh) {
            o.writeln(_inboxLine(i));
          }
        }
      case 'close':
        show(await svc.closeInbox(_need(rest, 1, 'an inbox UID'), dryRun: dry));
      case 'delete':
        show(
            await svc.deleteInbox(_need(rest, 1, 'an inbox UID'), dryRun: dry));
      case 'open':
        show(
            await svc.reopenInbox(_need(rest, 1, 'an inbox UID'), dryRun: dry));
      case 'purge':
        final gone = await svc.purgeInbox(dryRun: dry);
        if (json) {
          emit({
            'dryRun': dry,
            'purged': [for (final i in gone) i.toJson()],
          });
        } else {
          o.writeln('${dry ? 'would purge' : 'purged'} ${gone.length} item(s)');
        }
      default:
        throw UsageError(
            'inbox needs add, list, wait, assign, unassign, close, open or purge');
    }
  }

  Future<void> run(String cmd, List<String> rest) async {
    switch (cmd) {
      case 'history':
        String? uid;
        if (rest.isNotEmpty) uid = (await resolve(rest[0], kind: kind)).uid;
        final es = await svc.history(
            uid: uid,
            actor: p.opt('actor'),
            limit: _int(p.opt('limit'), 20, 'limit'));
        if (json) {
          emit({
            'count': es.length,
            'entries': [for (final x in es) x.toJson()]
          });
        } else if (es.isEmpty) {
          o.writeln('no activity');
        } else {
          for (final x in es) {
            o.writeln('${x.time.toIso8601String()}  ${x.id}  '
                '${uid == null ? x.namedSentence : x.sentence}'
                '${x.actorKind == 'agent' ? ' (agent)' : ''}');
          }
        }
      case 'revert':
        final r = await svc.revert(_need(rest, 0, 'an ENTRY id'),
            actor: actor, force: p.flag('force'), dryRun: dry);
        if (json) {
          emit(r.toJson());
        } else if (r.hasConflict && !r.reverted) {
          throw ItemServiceException(
              '${r.conflictText}; use --force to override');
        } else {
          o.writeln(r.dryRun
              ? 'dry run, nothing changed'
              : 'reverted: ${r.entry.sentence}');
        }
      case 'comment':
        await comment(rest);
      case 'inbox':
        await inbox(rest);
      case 'overview':
        final ov = await svc.overview(
            maxDepth: _int(p.opt('depth'), 2, 'depth'),
            under: p.opt('under'),
            project: p.opt('project'));
        if (json) {
          emit(ov.toJson());
        } else {
          o.writeln(
              '${ov.total} items  kinds ${ov.byKind}  status ${ov.byStatus}');
          if (ov.byTag.isNotEmpty) o.writeln('tags ${ov.byTag}');
          final pr = ov.project;
          if (pr != null) {
            o.writeln('project ${pr['title']}: ${pr['items']} items  '
                'status ${pr['byStatus']}');
          }
          tree(ov.roots, 0);
        }
      case 'list':
        // Old default: notes only, folders included.
        final noKind = p.opt('kind') == null;
        final k = noKind ? ItemKind.note : kind;
        // --kind card lists cards only; --kind note leaves them out.
        final cardFilter = cardKind
            ? true
            : p.opt('kind')?.toLowerCase().trim() == 'note'
                ? false
                : null;
        final tags = p.all('tag');
        final page = await svc.list(
            kind: k,
            tag: tags.isEmpty ? null : tags.first,
            status: p.opt('status'),
            under: p.opt('under'),
            assignee: _meAlias(p.opt('assignee')),
            includeFolders: !p.flag('no-folders'),
            card: cardFilter,
            update: updateKind ? true : null,
            limit: _int(p.opt('limit'), 50, 'limit'),
            offset: _int(p.opt('offset'), 0, 'offset'));
        // More than one --tag: all must match (filtered after paging is
        // wrong, so re-query unpaged).
        var shown = page;
        if (tags.length > 1) {
          final big = await svc.list(
              kind: k,
              tag: tags.first,
              status: p.opt('status'),
              under: p.opt('under'),
              assignee: _meAlias(p.opt('assignee')),
              includeFolders: !p.flag('no-folders'),
              card: cardFilter,
              update: updateKind ? true : null,
              limit: 500);
          final items =
              big.items.where((i) => tags.every(i.tags.contains)).toList();
          final off = _int(p.opt('offset'), 0, 'offset');
          final lim = _int(p.opt('limit'), 50, 'limit');
          shown = ItemPage(
              items.skip(off).take(lim).toList(), items.length, off, lim);
        }
        if (json) {
          emit(shown.toJson());
        } else {
          for (final i in shown.items) {
            o.writeln(updateKind
                ? listUpdateLine(i)
                : listLine(i, withKind: k != ItemKind.note));
          }
          if (shown.hasMore) {
            e.writeln(
                '# ${shown.total - shown.offset - shown.items.length} more: use --offset ${shown.offset + shown.items.length}');
          }
        }
      case 'get':
        final it = await resolve(_need(rest, 0, 'an ID'), kind: kind);
        if (cardKind && !it.isCard) {
          throw UsageError('"${it.title}" is not a card');
        }
        if (json) {
          emit(it.toJson());
        } else {
          showItem(it);
        }
      case 'show':
        final q = _need(rest, 0, 'a uid or title text').toLowerCase();
        final page = await svc.list(
            kind: ItemKind.note, includeFolders: true, limit: 500);
        final hits = page.items
            .where((i) => i.uid == rest[0] || i.title.toLowerCase().contains(q))
            .toList();
        if (json) {
          emit([for (final h in hits) h.toJson()]);
        } else {
          hits.forEach(showItem);
        }
      case 'create':
        final title = _need(rest, 0, 'a TITLE');
        final k = p.opt('kind') == null
            ? (p.flag('folder') ? ItemKind.note : null)
            : kind;
        if (k == null) throw UsageError('create needs --kind note|task|event');
        final c = await svc.create(k, title,
            body: await _body() ?? '',
            tags: _csv(p.opt('tags')),
            status: p.opt('status'),
            parent: p.opt('under'),
            folder: p.flag('folder'),
            due: p.opt('due'),
            priority: p.opt('priority') == null
                ? null
                : _int(p.opt('priority'), 0, 'priority'),
            start: p.opt('start'),
            end: p.opt('end'),
            location: p.opt('location'),
            creator: actor,
            creatorKind: creatorKind,
            assignee: p.opt('assignee'),
            card: cardKind,
            update: updateKind,
            health: p.opt('health'),
            dryRun: dry);
        done(
            c,
            'created ${c.item.isCard ? 'card' : c.item.isUpdate ? 'update' : c.item.kind.name} ${c.item.uid}'
            '${c.item.isCard && !cardKind ? ' (a note with a status is a card)' : ''}');
      case 'convert':
        final to = p.opt('to')?.toLowerCase().trim();
        if (to != 'card' && to != 'note') {
          throw UsageError('convert needs --to card|note');
        }
        final it = await resolve(_need(rest, 0, 'an ID'), kind: ItemKind.note);
        final c = await svc.convert(it.uid,
            toCard: to == 'card', writer: actor, dryRun: dry);
        done(
            c,
            c.changes.isEmpty
                ? '${it.title}: already a $to'
                : '${it.title}: now a $to');
      case 'migrate-cards':
        final hit = await svc.migrateCards(writer: actor, dryRun: dry);
        if (json) {
          emit({
            'dry_run': dry,
            'cards': [for (final i in hit) i.toJson(full: false)]
          });
        } else {
          if (dry) o.writeln('dry run, nothing changed:');
          for (final i in hit) {
            o.writeln('${i.uid}\t${i.status ?? '-'}\t${i.title}');
          }
          o.writeln(dry
              ? '${hit.length} note(s) would become cards'
              : '${hit.length} note(s) are now cards');
        }
      case 'update':
        final it = await resolve(_need(rest, 0, 'an ID'), kind: kind);
        final c = await svc.update(it.uid,
            kind: it.kind,
            title: p.opt('title'),
            body: await _body(),
            location: p.opt('location'),
            start: p.opt('start'),
            end: p.opt('end'),
            assignee: p.opt('assignee') == 'none' ? '' : p.opt('assignee'),
            actor: actor,
            dryRun: dry);
        done(c, c.changes.isEmpty ? 'no change' : 'updated ${c.item.uid}');
      case 'assign':
        final it = await resolve(_need(rest, 0, 'an ID'), kind: kind);
        final who = _need(rest, 1, 'a NAME (or "none")');
        final c = await svc.setAssignee(it.uid, who == 'none' ? null : who,
            kind: it.kind, actor: actor, dryRun: dry);
        done(c, '${it.title}: assignee ${c.item.assignee ?? '-'}');
      case 'unassign':
        final it = await resolve(_need(rest, 0, 'an ID'), kind: kind);
        final c = await svc.setAssignee(it.uid, null,
            kind: it.kind, actor: actor, dryRun: dry);
        done(c, '${it.title}: assignee -');
      case 'move':
        final it = await resolve(_need(rest, 0, 'an ID'), kind: kind);
        final t = _need(rest, 1, 'a TARGET (an item, or "top")');
        final target = t == 'top' ? null : await resolve(t);
        final c = await svc.move(it.uid, target?.uid, dryRun: dry);
        done(c, '${it.title}: now under ${target?.title ?? 'top'}');
      case 'move-to':
        final id = _need(rest, 0, 'an ID');
        final dir = p.opt('backup-dir');
        if (!dry && (dir == null || dir.isEmpty)) {
          throw UsageError('move-to needs --backup-dir DIR');
        }
        final tClients = await _clientsFor(
          moveTarget!,
          username: cfg['user']!,
          password: cfg['password']!,
          httpClient: httpClient,
        );
        final tsvc = ItemService(tClients.$1, calendarClient: tClients.$2);
        try {
          final r = await svc.moveToCollection(tsvc, id,
              under: p.opt('under'),
              subtree: !p.flag('no-subtree'),
              backupDir: dir,
              allowUnreadable: p.flag('allow-unreadable'),
              dryRun: dry);
          if (json) {
            emit(r.toJson());
          } else {
            if (r.dryRun) o.writeln('dry run, nothing changed:');
            for (final l in r.plan) {
              o.writeln('  $l');
            }
            if (!r.dryRun) {
              o.writeln('moved ${r.entries.length} item(s); backup: '
                  '${r.backupPath}');
              if (r.viewNotesLeft > 0) {
                o.writeln('left behind, ${r.viewNotesLeft} view notes '
                    '(re-parented)');
              }
              o.writeln('old uid\tnew uid');
              for (final x in r.entries) {
                o.writeln('${x.oldUid}\t${x.newUid}');
              }
            }
          }
        } finally {
          if (httpClient == null) {
            tsvc.client.close();
            tsvc.calendarClient?.close();
          }
        }
      case 'tag':
        final it = await resolve(_need(rest, 0, 'an ID'), kind: kind);
        final c = await svc.setTags(it.uid,
            kind: it.kind,
            set: p.opt('set') == null ? null : _csv(p.opt('set')),
            add: _csv(p.opt('add')),
            remove: _csv(p.opt('remove')),
            dryRun: dry);
        done(c, 'tags: ${c.item.tags.join(',')}');
      case 'status':
        final it = await resolve(_need(rest, 0, 'an ID'), kind: kind);
        final w = _need(rest, 1, 'a STATUS (or "none")');
        final c = await svc.setStatus(it.uid, w == 'none' ? null : w,
            kind: it.kind, dryRun: dry);
        done(
            c,
            '${it.title}: status ${c.item.status ?? '-'}'
            '${c.changes.contains('kind: note -> card') ? ' (a note with a status is a card: now a card)' : ''}');
      case 'set-status':
        final it = await resolve(_need(rest, 0, 'MATCH'));
        final w = _need(rest, 1, 'STATUS');
        final c = await svc.setStatus(it.uid, w, kind: it.kind, dryRun: dry);
        if (!dry) await bumpUpdated(it);
        done(c, '${it.title}: status $w');
      case 'due':
        final it = await resolve(_need(rest, 0, 'an ID'), kind: kind);
        final v = _need(rest, 1, 'a DATE (or "none")');
        final c = await svc.setDue(it.uid, v == 'none' ? null : v,
            kind: it.kind, dryRun: dry);
        done(c, '${it.title}: due ${c.item.due ?? '-'}');
      case 'priority':
        final it = await resolve(_need(rest, 0, 'an ID'), kind: kind);
        final v = _need(rest, 1, 'a number 0-9, high|medium|low (or "none")');
        final c = await svc.setPriority(
            it.uid,
            v == 'none'
                ? null
                : (notePriorities[v.toLowerCase()] ?? _int(v, 0, 'priority')),
            kind: it.kind,
            dryRun: dry);
        done(c, '${it.title}: priority ${c.item.priority ?? '-'}');
      case 'rank':
        final it = await resolve(_need(rest, 0, 'an ID'), kind: kind);
        final how = _need(rest, 1, 'top|bottom|before OTHER|after OTHER|none')
            .toLowerCase();
        String? other;
        if (how == 'before' || how == 'after') {
          other = (await resolve(_need(rest, 2, 'the other item'))).uid;
        } else if (!const {'top', 'bottom', 'none'}.contains(how)) {
          throw UsageError(
              'rank needs top, bottom, before OTHER, after OTHER or none');
        }
        final r = await svc.rankItem(it.uid,
            top: how == 'top',
            bottom: how == 'bottom',
            before: how == 'before' ? other : null,
            after: how == 'after' ? other : null,
            clear: how == 'none',
            dryRun: dry);
        if (json) {
          emit(r.toJson());
        } else {
          o.writeln(r.dryRun
              ? 'dry run, nothing changed (${r.status} column after):'
              : '${it.title}: ${r.status} column now:');
          for (final x in r.order) {
            o.writeln('  ${x.rank ?? '-'}  ${x.title}  ${x.uid}');
          }
        }
      case 'delete':
        final it = await resolve(_need(rest, 0, 'an ID'), kind: kind);
        final c = await svc.delete(it.uid,
            kind: it.kind, adoptChildren: !p.flag('no-adopt'), dryRun: dry);
        done(c, 'deleted ${it.uid}');
      case 'rm':
        final uid = _need(rest, 0, 'a uid');
        final hit = (await svc.list(
                kind: ItemKind.note, includeFolders: true, limit: 500))
            .items
            .where((i) => i.uid == uid)
            .firstOrNull;
        if (hit == null) throw ItemServiceException('no note $uid');
        final c = await svc.delete(uid,
            kind: ItemKind.note, adoptChildren: false, dryRun: dry);
        done(c, 'deleted $uid');
      case 'add':
        final c = await svc.create(ItemKind.note, _need(rest, 0, 'a title'),
            body: rest.length > 1 ? rest[1] : '',
            creator: actor,
            creatorKind: creatorKind,
            dryRun: dry);
        done(c, 'created ${c.item.uid}');
      case 'new':
        final body = await readStdin();
        final rawStatus = p.opt('status');
        final status = rawStatus == null ? null : canonicalStatus(rawStatus);
        if (rawStatus != null && status == null) {
          throw ItemServiceException('unknown status "$rawStatus"; '
              'allowed: ${allowedStatuses.join(', ')}');
        }
        final under = p.opt('under');
        final parent = under == null ? null : (await resolve(under)).uid;
        final tmp =
            Note(uid: 'tmp', summary: _need(rest, 0, 'a TITLE'), categories: [
          ..._csv(p.opt('tags')),
          if (status != null) 'status-$status',
        ]);
        final pi = PlanItem.fromNote(tmp);
        if (p.opt('id') != null) {
          pi
            ..setField('item_id', p.opt('id')!)
            ..setField('status', status ?? 'backlog')
            ..setField('owner', p.opt('owner') ?? '')
            ..setField('decided_by', p.opt('decided-by') ?? '')
            ..setField('github_ref', p.opt('github-ref') ?? '(none)')
            ..setField('created', _today())
            ..setField('updated', _today());
        }
        pi.text = body;
        pi.apply();
        final c = await svc.create(ItemKind.note, tmp.summary,
            body: tmp.description,
            tags: tmp.categories,
            parent: parent,
            creator: actor,
            creatorKind: creatorKind,
            dryRun: dry);
        done(c, 'created ${c.item.uid}');
      case 'append':
        final it = await resolve(_need(rest, 0, 'MATCH'));
        final text = await readStdin();
        final n = Note(
            uid: it.uid,
            summary: it.title,
            description: it.body,
            categories: List.of(it.tags));
        final pi = PlanItem.fromNote(n);
        pi.text = pi.text.trimRight().isEmpty
            ? text
            : '${pi.text.trimRight()}\n\n$text';
        if (pi.fields.isNotEmpty) pi.setField('updated', _today());
        pi.apply();
        final c = await svc.update(it.uid,
            kind: it.kind, body: n.description, dryRun: dry);
        done(c, '${it.title}: appended ${text.length} chars');
      case 'task':
        if (rest.isEmpty || rest.first.startsWith('--')) {
          throw UsageError('task needs a TITLE first; description on stdin');
        }
        final c = await svc.create(ItemKind.task, rest.first,
            body: await readStdin(),
            tags: _csv(p.opt('tags')),
            status: p.opt('status'),
            creator: actor,
            creatorKind: creatorKind,
            assignee: p.opt('assignee'),
            dryRun: dry);
        done(c, 'created task ${c.item.uid}');
      case 'folder':
        final text = await readStdin();
        final c = await svc.create(ItemKind.note, _need(rest, 0, 'a TITLE'),
            body: text,
            folder: true,
            parent: p.opt('under') == null
                ? null
                : (await resolve(p.opt('under')!)).uid,
            creator: actor,
            creatorKind: creatorKind,
            dryRun: dry);
        done(c, 'folder ${c.item.uid}');
      case 'board':
        for (final (k, items) in await svc.board(limit: 500)) {
          o.writeln('\n== $k (${items.length})');
          for (final pi in items) {
            final who = pi.owner == null ? '' : '  [${pi.owner}]';
            o.writeln('  ${pi.itemId ?? pi.title}$who');
          }
        }
      case 'export':
        final dir = _need(rest, 0, 'a directory');
        Directory(dir).createSync(recursive: true);
        var count = 0;
        for (final n in await client.listNotes()) {
          if (p.flag('no-threads') && isThreadNote(n)) continue;
          File('$dir/${Uri.encodeComponent(n.uid)}.ics')
              .writeAsStringSync(serializeNote(n));
          count++;
        }
        o.writeln('exported $count notes to $dir');
      case 'collections':
        await collections(rest);
    }
  }

  Uri get _home {
    final h = cfg['home'] ?? env['DAVDART_HOME'];
    if (h != null && h.isNotEmpty) return Uri.parse(h);
    final base = Uri.parse(cfg['url']!);
    final segs = base.pathSegments.where((s) => s.isNotEmpty).toList();
    return base.replace(
        path: '/${segs.take(segs.length - 1).join('/')}/', query: null);
  }

  Future<void> collections(List<String> rest) async {
    final sub = rest.isEmpty ? 'list' : rest.first;
    final cs = CollectionService(
        home: _home,
        username: cfg['user']!,
        password: cfg['password']!,
        httpClient: httpClient);
    Future<CollectionInfo> find(String q) async {
      final all = await cs.list();
      String id(CollectionInfo c) =>
          c.href.pathSegments.where((s) => s.isNotEmpty).lastOrNull ?? '';
      final hits = all
          .where((c) => id(c) == q || c.href.toString() == q || c.name == q)
          .toList();
      if (hits.isEmpty) throw ItemServiceException('no collection "$q"');
      if (hits.length > 1) {
        throw ItemServiceException(
            '${hits.length} collections match "$q"; use the id');
      }
      return hits.single;
    }

    void change(CollectionChange c, String text) {
      if (json) {
        emit(c.toJson());
      } else if (c.dryRun) {
        o.writeln('dry run, nothing changed:');
        for (final ch in c.changes) {
          o.writeln('  $ch');
        }
      } else {
        o.writeln(text);
      }
    }

    switch (sub) {
      case 'list':
        final all = await cs.list();
        if (json) {
          emit([
            for (final c in all)
              {
                'id': c.href.pathSegments.where((s) => s.isNotEmpty).last,
                'name': c.name,
                'href': c.href.toString(),
                'calendar': c.calendarHref?.toString(),
                'notes': c.holdsNotes,
                'tasks': c.holdsTasks,
                'events': c.holdsEvents,
              }
          ]);
        } else {
          for (final c in all) {
            o.writeln(
                '${c.href.pathSegments.where((s) => s.isNotEmpty).last}\t${c.name}');
          }
        }
      case 'probe':
        final href = rest.length > 1
            ? (await find(rest[1])).href
            : Uri.parse(cfg['url']!);
        final cap = await cs.probe(href);
        if (json) {
          emit(cap.toJson());
        } else {
          cap.toJson().forEach((k, v) => o.writeln('$k: $v'));
        }
      case 'create':
        final name = _need(rest, 1, 'a NAME');
        final components = p.opt('components');
        if (components == null) {
          final c = await cs.createWorkspace(name, dryRun: dry);
          change(c, 'created workspace ${c.href ?? '"$name"'}');
        } else {
          final comps = _csv(components).map((s) => s.toUpperCase()).toList();
          if (comps.isEmpty) {
            throw UsageError('--components needs at least one component');
          }
          final c = await cs.create(name, components: comps, dryRun: dry);
          change(c, 'created collection ${c.href ?? '"$name"'}');
        }
      case 'rename':
        final info = await find(_need(rest, 1, 'a collection ID'));
        final c = await cs.rename(info.href, _need(rest, 2, 'a new NAME'),
            dryRun: dry);
        change(c, 'renamed ${info.name}');
      case 'delete':
        final info = await find(_need(rest, 1, 'a collection ID'));
        final confirm = p.opt('confirm');
        if (confirm == null) {
          throw UsageError(
              'collections delete needs --confirm "<exact collection name>"');
        }
        final dir = p.opt('backup-dir') ??
            env['DAVDART_BACKUP_DIR'] ??
            defaultBackupDir ??
            '${env['HOME']}/.local/share/davdart/backups';
        final c = await cs.delete(info.href,
            confirmName: confirm,
            backupDir: dir,
            allowNonEmpty: p.flag('non-empty'),
            allowUnreadable: p.flag('allow-unreadable'),
            dryRun: dry);
        final backups =
            c.backupPaths ?? [if (c.backupPath != null) c.backupPath!];
        change(
            c,
            'deleted collection ${info.name}'
            '${backups.isEmpty ? '' : ' (backup: ${backups.join(', ')})'}');
      default:
        throw UsageError('collections: unknown subcommand "$sub"');
    }
  }
}

List<String> _splitSpaces(String s) =>
    checkSpaces(s.split(',').where((x) => x.trim().isNotEmpty));

/// `davdart agents ...`: manages the MCP agents file (see `--tokens-file` of
/// davdart_mcp). Never prints a stored token; `add` prints the new one once.
int _agentsCommand(
  Parsed p,
  List<String> rest,
  Map<String, String> environ,
  StringSink o,
  StringSink e,
) {
  final path = p.opt('file') ?? defaultAgentsFile(environ);
  final sub = rest.isEmpty ? '' : rest.first;
  AgentRole? role(String? s) {
    final r = s == null ? null : AgentRole.byName(s);
    if (r == null) {
      e.writeln('role must be one of '
          '${AgentRole.values.map((r) => r.name).join(', ')}');
    }
    return r;
  }

  try {
    switch (sub) {
      case 'add':
        if (rest.length != 2) {
          e.writeln('usage: agents add NAME --role reader|contributor|lead '
              '[--spaces HREF,HREF]');
          return 2;
        }
        final r = role(p.opt('role'));
        if (r == null) return 2;
        final sp = p.opt('spaces');
        final token = addAgent(path, rest[1], r,
            spaces: sp == null ? null : _splitSpaces(sp));
        o.writeln('agent ${rest[1]} (${r.name}) added to $path');
        if (sp != null) o.writeln('Spaces: ${_splitSpaces(sp).join(', ')}');
        o.writeln('token (shown once, not stored): $token');
        o.writeln('MCP: send it as "Authorization: Bearer <token>" to the '
            'server\'s /mcp URL (davdart_mcp --http PORT --tokens-file $path)');
        return 0;
      case 'list':
        final entries = readAgentEntries(path);
        if (p.flag('json')) {
          o.writeln(jsonEncode([
            for (final a in entries)
              {
                'name': a.name,
                'role': a.role.name,
                'created': a.created,
                'spaces': a.spaces,
              },
          ]));
        } else if (entries.isEmpty) {
          o.writeln('no agents in $path');
        } else {
          for (final a in entries) {
            o.writeln('${a.name}\t${a.role.name}\t${a.created ?? '-'}\t'
                '${a.spaces == null ? 'all Spaces' : a.spaces!.isEmpty ? 'no Spaces' : a.spaces!.join(',')}');
          }
        }
        return 0;
      case 'revoke':
        if (rest.length != 2) {
          e.writeln('usage: agents revoke NAME');
          return 2;
        }
        if (!revokeAgent(path, rest[1])) {
          e.writeln('no agent "${rest[1]}" in $path');
          return 1;
        }
        o.writeln(
            'revoked ${rest[1]}: its token stops working on the next request');
        return 0;
      case 'role':
        if (rest.length != 3) {
          e.writeln('usage: agents role NAME reader|contributor|lead');
          return 2;
        }
        final r = role(rest[2]);
        if (r == null) return 2;
        if (!setAgentRole(path, rest[1], r)) {
          e.writeln('no agent "${rest[1]}" in $path');
          return 1;
        }
        o.writeln('${rest[1]} is now ${r.name}');
        return 0;
      case 'spaces':
        if (rest.length != 3) {
          e.writeln('usage: agents spaces NAME HREF,HREF|all|none');
          return 2;
        }
        final all = rest[2] == 'all';
        final list = all
            ? null
            : (rest[2] == 'none' ? <String>[] : _splitSpaces(rest[2]));
        if (updateAgent(path, rest[1], setSpaces: true, spaces: list) == null) {
          e.writeln('no agent "${rest[1]}" in $path');
          return 1;
        }
        o.writeln(list == null
            ? '${rest[1]} may use all Spaces'
            : list.isEmpty
                ? '${rest[1]} has no Spaces'
                : '${rest[1]} is limited to: ${list.join(', ')}');
        return 0;
      case 'webhook':
        if (rest.length != 3) {
          e.writeln('usage: agents webhook NAME URL|off');
          return 2;
        }
        final off = rest[2] == 'off';
        final u = updateAgent(
          path,
          rest[1],
          setWebhook: true,
          webhookUrl: off ? null : rest[2],
        );
        if (u == null) {
          e.writeln('no agent "${rest[1]}" in $path');
          return 1;
        }
        if (off) {
          o.writeln('${rest[1]}: webhook removed');
        } else {
          o.writeln('${rest[1]}: webhook set to ${u.entry.webhook}');
          o.writeln('secret (shown once): ${u.newWebhookSecret}');
        }
        return 0;
      default:
        e.writeln(
            'usage: agents add|list|revoke|role|spaces|webhook (see davdart --help)');
        return 2;
    }
  } on FormatException catch (x) {
    e.writeln(x.message);
    return 1;
  }
}
