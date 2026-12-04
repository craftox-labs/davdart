import 'caldav.dart';
import 'ical.dart' show ICalException;
import 'merge.dart';
import 'store.dart' show Revision;
import 'sync_engine.dart' show SyncReport;
import 'event.dart';
import 'event_store.dart';

/// Offline-first sync between a [EventStore] and one CalDAV collection.
///
/// Edit through [save] and [delete]; they only touch the store. [sync] pulls
/// server changes (incrementally when the server supports sync tokens),
/// merges them with local edits against the last-synced copy, then pushes
/// what is left. A true conflict never creates a duplicate event: the later
/// edit wins that value, and the earlier local text is kept as a [Revision].
class EventSyncEngine {
  EventSyncEngine(this.client, this.store, {DateTime Function()? now})
      : _now = now ?? DateTime.now;

  final CalDavClient client;
  final EventStore store;
  final DateTime Function() _now;

  /// Saves [event] locally (new or edited) and marks it for the next sync.
  Future<Event> save(Event event) async {
    final existing = await store.get(event.uid);
    final local = event.copyWith(lastModified: _now().toUtc());
    local.href = existing?.base?.href ?? existing?.local.href ?? event.href;
    local.etag = existing?.base?.etag;
    await store.put(
      event.uid,
      StoredEvent(
        local: local,
        base: existing?.base,
        dirty: true,
        deleted: false,
      ),
    );
    return local;
  }

  /// Deletes locally; the server copy goes at the next sync.
  Future<void> delete(String uid) async {
    final s = await store.get(uid);
    if (s == null) return;
    if (s.base == null) {
      await store.remove(uid);
    } else {
      s.deleted = true;
      s.dirty = true;
      await store.put(uid, s);
    }
  }

  /// Events to show: everything not deleted locally.
  Future<List<Event>> events() async => [
        for (final s in await store.all())
          if (!s.deleted) s.local,
      ];

  String _path(String href) => client.collection.resolve(href).path;

  Future<SyncReport> sync() async {
    var token = await store.getSyncToken();
    EventSyncResult res;
    try {
      res = await client.syncEvents(syncToken: token);
    } on SyncTokenInvalid {
      token = null;
      res = await client.syncEvents();
    }
    return applyFetchedAndPush(res, tokenUsed: token);
  }

  /// Applies [res] from a fetch another caller performed, then pushes local
  /// edits as [sync] would. [tokenUsed] is the token the request used; null
  /// means the full-listing deletion rules apply.
  Future<SyncReport> applyFetchedAndPush(
    EventSyncResult res, {
    required String? tokenUsed,
    bool collectionEmpty = false,
  }) async {
    final report = SyncReport();
    await applyFetched(
      res,
      tokenUsed: tokenUsed,
      report: report,
      collectionEmpty: collectionEmpty,
    );
    await _push(report);
    return report;
  }

  /// Applies one already-fetched response for events. Kept separate from the
  /// fetch so a combined multi-component response can feed this engine.
  Future<void> applyFetched(
    EventSyncResult res, {
    required String? tokenUsed,
    SyncReport? report,

    /// The whole collection (every component in it) came back empty on a full
    /// listing: synced items here mean it was recreated, not emptied.
    bool collectionEmpty = false,
  }) async {
    final out = report ?? SyncReport();
    for (final h in res.unparsableHrefs) {
      out.errors.add('$h: cannot be read, left as is');
    }
    for (final r in res.changed) {
      await _applyRemote(r, out);
    }
    final all = await store.all();
    if (tokenUsed == null || tokenUsed.isEmpty) {
      // Full listing: anything synced before that the server no longer has
      // was deleted there.
      final present = {
        for (final r in res.changed) _path(r.href ?? ''),
        // Present but unreadable: never treated as deleted.
        for (final h in res.unparsableHrefs) _path(h),
      };
      // Residuals, accepted: this covers only a full listing that is empty
      // for the whole collection. If another device already re-uploaded into
      // a recreated collection, the listing is not empty and clean items it
      // never had are removed as ordinary remote deletions. And if every
      // item was really deleted elsewhere while this token expired, they all
      // come back here and are uploaded again.
      if (collectionEmpty && present.isEmpty && await _remoteWasWiped(all)) {
        // The whole collection is empty while synced items exist here: it
        // was recreated, not emptied one item at a time. Send them again.
      } else {
        for (final s in all) {
          final href = s.base?.href;
          if (href != null && !present.contains(_path(href))) {
            await _remoteDeleted(s);
          }
        }
      }
    } else {
      final gone = res.deletedHrefs.map(_path).toSet();
      for (final s in all) {
        final href = s.base?.href ?? s.local.href;
        if (href != null && gone.contains(_path(href))) {
          await _remoteDeleted(s);
        }
      }
    }
    await store.setSyncToken(res.syncToken);
  }

  /// True, after re-attaching every item, when a full listing came back empty
  /// but clean synced items exist here. Pending local deletions are dropped
  /// (the item is gone remotely anyway); the rest count as not yet uploaded.
  Future<bool> _remoteWasWiped(List<StoredEvent> all) async {
    final synced = all.where((s) => s.base?.href != null).toList();
    if (!synced.any((s) => !s.dirty && !s.deleted)) return false;
    for (final s in synced) {
      if (s.deleted) {
        await store.remove(s.local.uid);
        continue;
      }
      s.base = null;
      s.local.href = null;
      s.local.etag = null;
      s.dirty = true;
      await store.put(s.local.uid, s);
    }
    return true;
  }

  Future<void> _remoteDeleted(StoredEvent s) async {
    final uid = s.local.uid;
    if (!s.dirty || s.deleted) {
      await store.remove(uid);
    } else {
      // Edited here, deleted there: keep the edit and recreate it on push.
      s.base = null;
      s.local.etag = null;
      await store.put(uid, s);
    }
  }

  bool _sameList(List<String> a, List<String> b) =>
      a.length == b.length &&
      [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);

  bool _sameContent(Event a, Event b) =>
      _sameList(a.extraLines, b.extraLines) &&
      a.propertyParams.length == b.propertyParams.length &&
      a.propertyParams.entries.every(
        (e) => b.propertyParams[e.key] == e.value,
      ) &&
      a.parentUid == b.parentUid &&
      a.summary == b.summary &&
      a.description == b.description &&
      a.location == b.location &&
      a.status == b.status &&
      a.dtstart == b.dtstart &&
      a.dtend == b.dtend &&
      a.duration == b.duration &&
      a.rrule == b.rrule &&
      _sameList(a.exdates, b.exdates) &&
      _sameList(a.rdates, b.rdates) &&
      _sameList(a.siblingLines, b.siblingLines) &&
      a.categories.length == b.categories.length &&
      a.categories.toSet().containsAll(b.categories);

  Future<void> _applyRemote(Event r, SyncReport report) async {
    final s = await store.get(r.uid);
    if (s == null) {
      await store.put(r.uid, StoredEvent(local: r, base: r));
      report.pulled++;
      return;
    }
    if (r.etag != null && s.base?.etag == r.etag) return; // our own push
    if (s.deleted) {
      // Deleted here, edited there: the edit is someone's work, so the event
      // comes back, and the event is recorded rather than silent.
      await store.addRevision(
        Revision(
          uid: r.uid,
          at: _now().toUtc(),
          reason: 'deleted locally, edited on the server; restored',
          summary: s.local.summary,
          body: s.local.description,
        ),
      );
      await store.put(r.uid, StoredEvent(local: r, base: r));
      report.restored++;
      return;
    }
    if (!s.dirty) {
      await store.put(r.uid, StoredEvent(local: r, base: r));
      report.pulled++;
      return;
    }
    final base = s.base ?? Event(uid: r.uid);
    final m = mergeEvents(base, s.local, r);
    if (m.hadConflict) {
      report.conflicts.addAll(m.conflicts);
      await store.addRevision(
        Revision(
          uid: r.uid,
          at: _now().toUtc(),
          reason:
              'merge conflict: ${m.conflicts.map((c) => c.what).join(", ")}',
          summary: s.local.summary,
          body: s.local.description,
        ),
      );
    }
    report.merged++;
    await store.put(
      r.uid,
      StoredEvent(local: m.event, base: r, dirty: !_sameContent(m.event, r)),
    );
  }

  Future<void> _push(SyncReport report) async {
    for (final first in await store.all()) {
      if (!first.dirty) continue;
      final uid = first.local.uid;
      for (var attempt = 0; attempt < 3; attempt++) {
        final s = await store.get(uid);
        if (s == null || !s.dirty) break;
        try {
          if (s.deleted) {
            await client.deleteEvent(s.base!);
            final cur = await store.get(uid);
            if (cur != null && !cur.deleted) {
              // Edited again while the delete was in flight: keep the edit
              // and recreate it on the next push.
              cur.base = null;
              cur.local.etag = null;
              cur.dirty = true;
              await store.put(uid, cur);
            } else {
              await store.remove(uid);
            }
            report.deleted++;
          } else {
            final stored = await client.putEvent(
              s.local.copyWith()
                ..href = s.local.href
                ..etag = s.local.etag,
            );
            final cur = await store.get(uid);
            if (cur != null &&
                (cur.deleted ||
                    cur.local.lastModified != s.local.lastModified)) {
              // Edited or deleted while the PUT was in flight: keep that
              // change, now on top of what was just stored.
              cur.base = stored.copyWith();
              cur.local.href = stored.href;
              cur.local.etag = stored.etag;
              cur.dirty = true;
              await store.put(uid, cur);
            } else {
              await store.put(
                uid,
                StoredEvent(local: stored, base: stored.copyWith()),
              );
            }
            report.pushed++;
          }
          break;
        } on ConflictException {
          if (!await _refetch(s, report)) break;
        } on CalDavException catch (e) {
          report.errors.add('$uid: $e');
          break;
        }
        if (attempt == 2) report.errors.add('$uid: still conflicting');
      }
    }
  }

  /// After a 412: pull the server copy of [s] and merge, so the next push
  /// carries the current etag.
  ///
  /// Returns false when the server copy cannot be parsed: the local item stays
  /// as it is (dirty) and the problem is reported, nothing is deleted.
  Future<bool> _refetch(StoredEvent s, SyncReport report) async {
    final href = s.base?.href ?? s.local.href ?? '${s.local.uid}.ics';
    try {
      await _applyRemote(await client.getEvent(href), report);
      return true;
    } on ICalException catch (e) {
      report.errors.add('${s.local.uid}: server copy cannot be read ($e)');
      return false;
    } on CalDavException catch (e) {
      if (e.statusCode != 404) rethrow;
      // Gone from the server: a deletion is done, an edit is recreated.
      if (s.deleted) {
        await store.remove(s.local.uid);
      } else {
        s.base = null;
        s.local.etag = null;
        await store.put(s.local.uid, s);
      }
    }
    return true;
  }
}
