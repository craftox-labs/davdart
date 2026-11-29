import 'dart:convert';

import '../data/key_value_storage.dart';

/// The last few action ids run from the palette, newest first, kept in the
/// prefs like other per-viewer choices.
class PaletteRecents {
  PaletteRecents(this.prefs);
  final KeyValueStorage? prefs;

  static const key = 'davdart.palette.recent.v1';
  static const max = 5;

  List<String> read() {
    final raw = prefs?.read(key);
    if (raw == null || raw.isEmpty) return const [];
    try {
      return [
        for (final v in jsonDecode(raw) as List<dynamic>)
          if (v is String) v,
      ].take(max).toList();
    } catch (_) {
      return const [];
    }
  }

  void add(String id) {
    final p = prefs;
    if (p == null) return;
    final next = [id, ...read().where((e) => e != id)].take(max).toList();
    p.write(key, jsonEncode(next));
  }
}

/// The items last opened in each Space, newest first, in the prefs (per
/// device). Callers filter out the ones that are gone.
class RecentItems {
  RecentItems(this.prefs);
  final KeyValueStorage? prefs;

  static const max = 8;

  /// Kept longer than [max] so deleted items do not shorten what is shown.
  static const keep = 24;
  static String keyFor(String space) => 'davdart.palette.items.v1.$space';

  List<String> read(String space) {
    final raw = prefs?.read(keyFor(space));
    if (raw == null || raw.isEmpty) return const [];
    try {
      return [
        for (final v in jsonDecode(raw) as List<dynamic>)
          if (v is String) v,
      ].take(keep).toList();
    } catch (_) {
      return const [];
    }
  }

  void add(String space, String uid) {
    final p = prefs;
    if (p == null) return;
    final cur = read(space);
    if (cur.isNotEmpty && cur.first == uid) return;
    final next = [uid, ...cur.where((e) => e != uid)].take(keep).toList();
    p.write(keyFor(space), jsonEncode(next));
  }
}
