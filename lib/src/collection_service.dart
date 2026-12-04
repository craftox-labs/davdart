import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import 'caldav.dart';
import 'collection_backup_stub.dart'
    if (dart.library.io) 'collection_backup_io.dart';
import 'ical.dart';

/// Stores a backup: [files] maps each .ics file name to its text, [dir] is
/// the target folder. The default writes to disk (not available on web).
/// Writes the backup files; returns how many it wrote, or null when it
/// cannot tell (a browser download).
typedef BackupWriter = int? Function(String dir, Map<String, String> files);

/// A refused collection operation (wrong confirmation, not empty, unknown).
class CollectionSafetyException implements Exception {
  CollectionSafetyException(this.message);
  final String message;
  @override
  String toString() => 'CollectionSafetyException: $message';
}

/// What a server was seen to support for one collection. A null value means
/// "could not be determined"; the reason is in [undetermined].
class CollectionCapabilities {
  CollectionCapabilities({
    this.syncCollection,
    this.ctag,
    this.mkcalendar,
    this.proppatch,
    this.components,
    this.vjournal,
    this.vtodo,
    this.vevent,
    this.davClasses = const [],
    this.undetermined = const {},
  });

  /// RFC 6578 sync-collection listed in supported-report-set.
  final bool? syncCollection;

  /// A getctag or sync-token property exists, so change detection can fall
  /// back to it when sync-collection is absent.
  final bool? ctag;

  /// MKCALENDAR / PROPPATCH advertised in the Allow header of the collection.
  final bool? mkcalendar;
  final bool? proppatch;

  /// supported-calendar-component-set (for example VJOURNAL, VTODO, VEVENT);
  /// null when the server does not say (then all are assumed).
  final List<String>? components;
  final bool? vjournal;
  final bool? vtodo;
  final bool? vevent;
  final List<String> davClasses;

  /// Capability name to the reason it could not be determined.
  final Map<String, String> undetermined;

  Map<String, Object?> toJson() => {
        'syncCollection': syncCollection,
        'ctag': ctag,
        'mkcalendar': mkcalendar,
        'proppatch': proppatch,
        'components': components,
        'vjournal': vjournal,
        'vtodo': vtodo,
        'vevent': vevent,
        'dav': davClasses,
        'undetermined': undetermined,
      };
}

/// Outcome of a collection write. With [dryRun] nothing was changed.
class CollectionChange {
  const CollectionChange(
    this.action,
    this.dryRun,
    this.changes, {
    this.href,
    this.backupPath,
    this.backupPaths,
    this.itemCount,
  });
  final String action;
  final bool dryRun;
  final List<String> changes;
  final Uri? href;

  /// Directory the ICS snapshot was (or would be) written to, for delete.
  /// For a pair this is the journal's directory; [backupPaths] has both.
  final String? backupPath;
  final List<String>? backupPaths;
  final int? itemCount;
  Map<String, Object?> toJson() => {
        'action': action,
        'dryRun': dryRun,
        'changes': changes,
        if (href != null) 'href': href.toString(),
        if (backupPath != null) 'backup': backupPath,
        if (backupPaths != null) 'backups': backupPaths,
        if (itemCount != null) 'items': itemCount,
      };
}

/// One validated half of a collection delete, ready to be written and
/// removed. Both halves are prepared before anything is deleted.
class _DeleteStep {
  _DeleteStep(this.info, this.client, this.changes, this.count, this.dir,
      this.files, this.signature);

  final CollectionInfo info;
  final CalDavClient client;
  final List<String> changes;
  final int count;
  final String? dir;
  final Map<String, String> files;
  final String signature;

  String? get backupPath => count > 0 ? dir : null;
}

/// Collection management under one calendar home: list, create, rename,
/// delete (with the safety rules), and a capability probe. Safety lives here
/// so every front-end gets it.
class CollectionService {
  CollectionService({
    required Uri home,
    required this.username,
    required this.password,
    this.httpClient,
    DateTime Function()? now,
  })  : home = home.path.endsWith('/')
            ? home
            : home.replace(path: '${home.path}/'),
        _now = now ?? DateTime.now;

  final Uri home;
  final String username;
  final String password;
  final http.Client? httpClient;
  final DateTime Function() _now;

  CalDavClient _client(Uri collection) => CalDavClient(
        collection: collection,
        username: username,
        password: password,
        client: httpClient,
      );

  /// Everything the server lists, including calendars claimed by a journal.
  Future<List<CollectionInfo>> _discoverAll() => CalDavClient.discover(
        home,
        username: username,
        password: password,
        client: httpClient,
      );

  static String _path(Uri u) => u.path.endsWith('/') ? u.path : '${u.path}/';

  /// Workspaces under the home. A calendar claimed by a journal is folded
  /// into that workspace and is not listed as a separate one.
  Future<List<CollectionInfo>> list() async {
    final all = await _discoverAll();
    final claimed = {
      for (final c in all)
        if (c.calendarHref != null) _path(c.calendarHref!),
    };
    return all.where((c) => !claimed.contains(_path(c.href))).toList();
  }

  /// Resolves [href] for a rename or delete and checks who owns its pairing.
  /// A calendar claimed by a journal is refused: callers must address the
  /// journal. A journal whose existing calendar is claimed by another
  /// journal is also refused, so one workspace can never delete or rename
  /// another's half; a gone calendar can still be cleaned up.
  Future<(CollectionInfo, Map<String, CollectionInfo>)> _targetInfo(
      Uri href) async {
    final all = await _discoverAll();
    final byPath = {for (final c in all) _path(c.href): c};
    final want = _path(href);
    final info = byPath[want];
    if (info == null) {
      throw CollectionSafetyException('no collection at $want');
    }
    final claims = <String, List<CollectionInfo>>{};
    for (final c in all) {
      if (c.calendarHref != null) {
        claims.putIfAbsent(_path(c.calendarHref!), () => []).add(c);
      }
    }
    final owner = claims[want]?.firstOrNull;
    if (owner != null) {
      throw CollectionSafetyException(
        '"${info.name}" is the calendar of journal "${owner.name}"; '
        'rename or delete the journal instead',
      );
    }
    final calendar = info.calendarHref;
    if (calendar != null) {
      final cp = _path(calendar);
      final half = byPath[cp];
      // A missing calendar is nothing to act on, so a half pair can still be
      // cleaned up even if another journal points at the same gone href.
      if (half != null) {
        final other = (claims[cp] ?? const <CollectionInfo>[])
            .where((c) => _path(c.href) != want)
            .firstOrNull;
        if (other != null) {
          throw CollectionSafetyException(
            'calendar "$cp" is also claimed by another journal '
            '"${other.name}"; refusing to act on this pair',
          );
        }
        if (half.calendarHref != null && _path(half.calendarHref!) != want) {
          throw CollectionSafetyException(
            'calendar "$cp" is a journal paired with another collection; '
            'refusing to act on this pair',
          );
        }
      }
    }
    return (info, byPath);
  }

  /// Creates a workspace as a pair: the journal holds VJOURNAL (notes,
  /// folders, comments, inbox items) and `<name>-cal` holds VTODO and VEVENT.
  /// The pairing is stored on the journal as `{urn:davdart}calendar`. A
  /// failure after either creation removes what was made, so no half pair is
  /// left behind. [id] chooses the journal's collection id (its calendar gets
  /// `<id>-cal`); by default both ids are random. Legacy [create] is unchanged.
  Future<CollectionChange> createWorkspace(
    String name, {
    String? id,
    bool dryRun = false,
  }) async {
    if (name.trim().isEmpty) {
      throw CollectionSafetyException('collection name is empty');
    }
    final calName = '$name-cal';
    final desc = [
      'create journal "$name" (VJOURNAL)',
      'create calendar "$calName" (VTODO, VEVENT)',
      'pair "$name" with "$calName"',
    ];
    if (dryRun) {
      return CollectionChange('create-workspace', true, desc);
    }
    final journal = await CalDavClient.createCollection(
      home,
      name,
      username: username,
      password: password,
      client: httpClient,
      id: id,
      components: const ['VJOURNAL'],
    );
    Uri? calendar;
    try {
      calendar = await CalDavClient.createCollection(
        home,
        calName,
        username: username,
        password: password,
        client: httpClient,
        id: id == null ? null : '$id-cal',
        components: const ['VTODO', 'VEVENT'],
      );
      await CalDavClient.setPairing(
        journal,
        calendar,
        username: username,
        password: password,
        client: httpClient,
      );
    } catch (e) {
      // Try both deletions even if one fails: the error must name every
      // collection that is still on the server.
      final failures = <String>[];
      final leftovers = <Uri>[];
      for (final target in [if (calendar != null) calendar, journal]) {
        try {
          await CalDavClient.deleteCollection(
            target,
            username: username,
            password: password,
            client: httpClient,
          );
        } catch (cleanup) {
          failures.add('${target.path}: $cleanup');
          leftovers.add(target);
        }
      }
      if (failures.isEmpty) rethrow;
      throw CollectionSafetyException(
        'create failed: $e; rollback failed: ${failures.join('; ')}. '
        'Left behind: ${leftovers.map((u) => u.path).join(', ')}',
      );
    }
    return CollectionChange(
      'create-workspace',
      false,
      desc,
      href: journal,
    );
  }

  /// Creates a collection named [name]; returns its URL in the result.
  Future<CollectionChange> create(
    String name, {
    List<String> components = const ['VJOURNAL', 'VTODO', 'VEVENT'],
    bool dryRun = false,
  }) async {
    if (name.trim().isEmpty) {
      throw CollectionSafetyException('collection name is empty');
    }
    final desc = ['create collection "$name" (${components.join(', ')})'];
    if (dryRun) return CollectionChange('create', true, desc);
    final url = await CalDavClient.createCollection(
      home,
      name,
      username: username,
      password: password,
      client: httpClient,
      components: components,
    );
    return CollectionChange('create', false, desc, href: url);
  }

  /// Renames (display name) the collection at [href].
  Future<CollectionChange> rename(
    Uri href,
    String name, {
    bool dryRun = false,
  }) async {
    if (name.trim().isEmpty) {
      throw CollectionSafetyException('collection name is empty');
    }
    final (info, _) = await _targetInfo(href);
    final desc = ['rename "${info.name}" -> "$name"'];
    if (!dryRun) {
      await CalDavClient.renameCollection(
        info.href,
        name,
        username: username,
        password: password,
        client: httpClient,
      );
    }
    return CollectionChange('rename', dryRun, desc, href: info.href);
  }

  /// Deletes the workspace at [href]. For a paired journal both it and its
  /// calendar are backed up and deleted; the confirmation names the journal.
  /// Refused unless [confirmName] equals the journal's name exactly, and
  /// unless each collection is empty or [allowNonEmpty] is set. Before any
  /// DELETE, every resource in both halves is validated and written as an
  /// .ics file under [backupDir], and both are checked for changes made while
  /// backing up. The calendar is deleted first so the journal keeps its
  /// pointer on a partial failure. Resources that cannot be read as notes,
  /// tasks or events abort the delete unless [allowUnreadable] is set. A dry
  /// run reports the same plan and refusals without writing or deleting.
  Future<CollectionChange> delete(
    Uri href, {
    required String confirmName,
    required String backupDir,
    bool allowNonEmpty = false,
    bool allowUnreadable = false,
    bool dryRun = false,
    BackupWriter? backupWriter,
  }) async {
    final (info, byPath) = await _targetInfo(href);
    if (confirmName != info.name) {
      throw CollectionSafetyException(
        'confirmation "$confirmName" does not match the collection name '
        '"${info.name}"',
      );
    }
    final calendarPath =
        info.calendarHref == null ? null : _path(info.calendarHref!);
    final calendar = calendarPath == null ? null : byPath[calendarPath];
    final notes = <String>[
      if (info.calendarHref != null && calendar == null)
        'calendar ${info.calendarHref!.path} is already gone; '
            'deleting only the journal',
    ];
    final steps = <_DeleteStep>[];
    try {
      steps.add(await _prepareDelete(
        info,
        backupDir: backupDir,
        allowNonEmpty: allowNonEmpty,
        allowUnreadable: allowUnreadable,
        dryRun: dryRun,
      ));
      if (calendar != null) {
        steps.add(await _prepareDelete(
          calendar,
          backupDir: backupDir,
          allowNonEmpty: allowNonEmpty,
          allowUnreadable: allowUnreadable,
          dryRun: dryRun,
        ));
      }
    } catch (e) {
      _closeSteps(steps);
      if (e is CollectionSafetyException) rethrow;
      throw CollectionSafetyException(
        'nothing was deleted; both halves remain at '
        '${info.href.path}${calendar == null ? '' : ' and ${calendar.href.path}'}: $e',
      );
    }
    try {
      if (!dryRun) {
        try {
          for (final step in steps) {
            if (step.count == 0) continue;
            final written =
                (backupWriter ?? writeBackupFiles)(step.dir!, step.files);
            if (written != null && written != step.files.length) {
              throw CollectionSafetyException(
                'backup wrote $written of ${step.files.length} files for '
                '"${step.info.name}"; nothing was deleted',
              );
            }
          }
          for (final step in steps) {
            final sig = _signature(step.client, await step.client.listRaw());
            if (sig != step.signature) {
              throw CollectionSafetyException(
                '"${step.info.name}" changed while it was being backed up; '
                'nothing was deleted. Run the delete again',
              );
            }
          }
        } on CollectionSafetyException {
          rethrow;
        } catch (e) {
          throw CollectionSafetyException(
            'backup failed: $e; nothing was deleted and both halves remain',
          );
        }
        final deleted = <_DeleteStep>[];
        try {
          // Calendar first: the journal keeps its pointer while the calendar
          // is gone, so a failed journal delete remains retryable and no
          // calendar is left orphaned without a pointer.
          for (final step in steps.reversed) {
            await CalDavClient.deleteCollection(
              step.info.href,
              username: username,
              password: password,
              client: httpClient,
            );
            deleted.add(step);
          }
        } catch (e) {
          final remaining = steps
              .where((s) => !deleted.contains(s))
              .map((s) => s.info.href.path)
              .join(', ');
          final done = deleted.map((s) => s.info.href.path).join(', ');
          final dangling = calendar != null &&
                  deleted.any((s) => _path(s.info.href) == calendarPath)
              ? ' (dangling pairing on the journal; retry delete there)'
              : '';
          throw CollectionSafetyException(
            '${done.isEmpty ? 'nothing was deleted' : 'deleted $done'}; '
            'remaining: $remaining$dangling. $e',
          );
        }
      }
      return CollectionChange(
        'delete',
        dryRun,
        [...notes, for (final step in steps) ...step.changes],
        href: info.href,
        backupPath: steps.first.backupPath,
        backupPaths: [
          for (final step in steps)
            if (step.backupPath != null) step.backupPath!,
        ],
        itemCount: steps.fold<int>(0, (n, s) => n + s.count),
      );
    } finally {
      _closeSteps(steps);
    }
  }

  void _closeSteps(Iterable<_DeleteStep> steps) {
    if (httpClient != null) return;
    for (final step in steps) {
      step.client.close();
    }
  }

  /// Lists and validates one collection and prepares its backup files,
  /// without writing anything or deleting anything.
  Future<_DeleteStep> _prepareDelete(
    CollectionInfo info, {
    required String backupDir,
    bool allowNonEmpty = false,
    bool allowUnreadable = false,
    bool dryRun = false,
  }) async {
    final c = CalDavClient(
      collection: info.href,
      username: username,
      password: password,
      client: httpClient,
    );
    try {
      final raw = await c.listRaw();
      final notes = await c.listNotes();
      final tasks = await c.listTasks();
      final events = await c.listEvents();
      // Every item with the raw body it came from (null href: no raw body).
      final items = <(String? href, String uid, String Function() text)>[
        for (final n in notes) (n.href, n.uid, () => serializeNote(n)),
        for (final t in tasks) (t.href, t.uid, () => serializeTask(t)),
        for (final e in events) (e.href, e.uid, () => serializeEvent(e)),
      ];
      final seen = <String>{
        for (final i in items)
          if (i.$1 != null) c.pathOf(i.$1!),
      };
      final unreadable = <RawResource>[
        for (final r in raw)
          if (!seen.contains(c.pathOf(r.href))) r,
      ];
      final count = items.length + unreadable.length;
      if (unreadable.isNotEmpty && !allowUnreadable) {
        throw CollectionSafetyException(
          '"${info.name}" holds ${unreadable.length} unreadable '
          'resource(s) that cannot be parsed as notes, tasks or events '
          '(${unreadable.map((r) => r.href).take(5).join(', ')}'
          '${unreadable.length > 5 ? ', ...' : ''}); nothing was deleted. '
          'Set allowUnreadable to back up their raw bodies and delete anyway',
        );
      }
      if (count > 0 && !allowNonEmpty) {
        throw CollectionSafetyException(
          '"${info.name}" holds $count items; set allowNonEmpty to delete it',
        );
      }
      final stamp = _now()
          .toUtc()
          .toIso8601String()
          .replaceAll(RegExp(r'[:.]'), '')
          .replaceAll('-', '');
      final id = info.href.pathSegments.where((s) => s.isNotEmpty).lastOrNull ??
          'collection';
      final dir = '$backupDir/${Uri.encodeComponent(id)}-$stamp';
      final desc = [
        if (count > 0) 'back up $count items to $dir',
        if (unreadable.isNotEmpty)
          'includes ${unreadable.length} unreadable resource(s), raw',
        'delete collection "${info.name}"',
      ];
      if (dryRun) {
        return _DeleteStep(info, c, desc, count, dir, const {}, '');
      }
      final files = <String, String>{};
      if (count > 0) {
        final rawByPath = {for (final r in raw) c.pathOf(r.href): r};
        final width = '$count'.length;
        String name(int i, String label) {
          final safe = label
              .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')
              .replaceAll(RegExp(r'^\.+'), '_');
          final clipped = safe.length > 80 ? safe.substring(0, 80) : safe;
          return '${'${i + 1}'.padLeft(width, '0')}-$clipped.ics';
        }

        var i = 0;
        for (final it in items) {
          final r = it.$1 == null ? null : rawByPath[c.pathOf(it.$1!)];
          final body = r?.data ?? it.$3();
          final label = it.$1 == null
              ? it.$2
              : c.pathOf(it.$1!).split('/').where((x) => x.isNotEmpty).last;
          files[name(i++, label)] = body;
        }
        for (final r in unreadable) {
          final bytes = await c.getRawBytes(r.href);
          final label =
              c.pathOf(r.href).split('/').where((x) => x.isNotEmpty).last;
          files[name(i++, label)] = utf8.decode(bytes, allowMalformed: true);
        }
        if (files.length != count) {
          throw CollectionSafetyException(
            'backup would hold ${files.length} files for $count items; '
            'nothing was deleted',
          );
        }
      }
      return _DeleteStep(
        info,
        c,
        desc,
        count,
        dir,
        files,
        _signature(c, raw),
      );
    } catch (e) {
      if (httpClient == null) c.close();
      rethrow;
    }
  }

  static String _signature(CalDavClient c, Iterable<RawResource> resources) =>
      (resources.map((r) => '${c.pathOf(r.href)}|${r.etag ?? ''}').toList()
            ..sort())
          .join('\n');

  static const _probeBody = '''<?xml version="1.0" encoding="utf-8"?>
<d:propfind xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"
    xmlns:cs="http://calendarserver.org/ns/">
  <d:prop><d:supported-report-set/><c:supported-calendar-component-set/>
  <cs:getctag/><d:sync-token/></d:prop>
</d:propfind>''';

  /// Asks the server what it supports for the collection at [href]. Never
  /// throws on a server answer: what could not be found out is null in the
  /// result, with the reason in `undetermined`.
  Future<CollectionCapabilities> probe(Uri href) async {
    final url =
        href.path.endsWith('/') ? href : href.replace(path: '${href.path}/');
    final c = _client(url);
    final why = <String, String>{};
    bool? mk, pp, sync, ctag, vj, vt, ve;
    List<String>? comps;
    var dav = <String>[];
    try {
      try {
        final r = await c.sendRaw('OPTIONS', url);
        final allow = r.headers['allow'];
        dav = (r.headers['dav'] ?? '')
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        if (r.statusCode >= 400) {
          why['mkcalendar'] = why['proppatch'] = 'OPTIONS ${r.statusCode}';
        } else if (allow == null) {
          why['mkcalendar'] = why['proppatch'] = 'no Allow header';
        } else {
          final ms = allow.toUpperCase().split(RegExp(r'[,\s]+'));
          mk = ms.contains('MKCALENDAR');
          pp = ms.contains('PROPPATCH');
        }
      } catch (e) {
        why['mkcalendar'] = why['proppatch'] = 'OPTIONS failed: $e';
      }
      try {
        final r = await c.sendRaw(
          'PROPFIND',
          url,
          headers: {
            'Depth': '0',
            'Content-Type': 'application/xml; charset=utf-8',
          },
          body: _probeBody,
        );
        if (r.statusCode != 207) {
          for (final k in ['syncCollection', 'ctag', 'components']) {
            why[k] = 'PROPFIND ${r.statusCode}';
          }
        } else {
          final doc = XmlDocument.parse(utf8.decode(r.bodyBytes));
          // Properties the server answered with 200.
          Iterable<XmlElement> okProps(String name) => doc.descendantElements
              .where((p) => p.localName == 'propstat')
              .where(
                (p) => p.childElements.any(
                  (s) =>
                      s.localName == 'status' && s.innerText.contains(' 200'),
                ),
              )
              .expand((p) => p.descendantElements)
              .where((e) => e.localName == name);
          final reports = okProps('supported-report-set').toList();
          if (reports.isEmpty) {
            why['syncCollection'] = 'supported-report-set not returned';
          } else {
            sync = reports.first.descendantElements.any(
              (e) => e.localName == 'sync-collection',
            );
          }
          final cs = okProps('getctag').toList();
          final st = okProps('sync-token').toList();
          ctag = cs.isNotEmpty || st.isNotEmpty ? true : null;
          if (ctag == null) why['ctag'] = 'no getctag or sync-token property';
          final set = okProps('supported-calendar-component-set').toList();
          if (set.isEmpty) {
            why['components'] = 'supported-calendar-component-set not returned';
          } else {
            comps = [
              for (final e in set.first.descendantElements)
                if (e.localName == 'comp') e.getAttribute('name') ?? '',
            ]..removeWhere((s) => s.isEmpty);
            vj = comps.contains('VJOURNAL');
            vt = comps.contains('VTODO');
            ve = comps.contains('VEVENT');
          }
        }
      } catch (e) {
        for (final k in ['syncCollection', 'ctag', 'components']) {
          why.putIfAbsent(k, () => 'PROPFIND failed: $e');
        }
      }
    } finally {
      if (httpClient == null) c.close();
    }
    return CollectionCapabilities(
      syncCollection: sync,
      ctag: ctag,
      mkcalendar: mk,
      proppatch: pp,
      components: comps,
      vjournal: vj,
      vtodo: vt,
      vevent: ve,
      davClasses: dav,
      undetermined: why,
    );
  }
}
