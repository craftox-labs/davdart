import 'dart:convert';

import '../data/key_value_storage.dart';

/// Which items made by someone else (an agent, the CLI, MCP) this device has
/// already seen: a capped set of uids per Space, kept in the prefs, so it is
/// per device and never synced. Oldest entries go first when the cap is hit.
class SeenStore {
  SeenStore(this.prefs);
  final KeyValueStorage? prefs;

  static const cap = 500;
  static String keyFor(String space) => 'davdart.seen.v1.$space';

  final _bySpace = <String, Set<String>>{};

  /// The seen uids of [space] (read once, then kept in memory).
  Set<String> of(String space) => _bySpace.putIfAbsent(space, () {
    final raw = prefs?.read(keyFor(space));
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      return {
        for (final v in jsonDecode(raw) as List<dynamic>)
          if (v is String) v,
      };
    } catch (_) {
      return <String>{};
    }
  });

  void _save(String space) {
    final s = of(space);
    final p = prefs;
    if (p == null) return;
    if (s.isEmpty) {
      p.remove(keyFor(space));
    } else {
      p.write(keyFor(space), jsonEncode(s.toList()));
    }
  }

  /// Marks [uids] seen in [space]; true if anything was new.
  bool add(String space, Iterable<String> uids) {
    final s = of(space);
    final before = s.length;
    s.addAll(uids);
    final changed = s.length != before;
    while (s.length > cap) {
      s.remove(s.first);
    }
    if (changed) _save(space);
    return changed;
  }

  /// Forgets uids of [space] for which [alive] is false (items that are gone).
  void prune(String space, bool Function(String uid) alive) {
    final s = of(space);
    final before = s.length;
    s.removeWhere((u) => !alive(u));
    if (s.length != before) _save(space);
  }
}
