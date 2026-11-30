import 'comment.dart';
import 'extra_lines.dart';
import 'note.dart';

/// Extra property: who the item is for.
const inboxRecipientProperty = 'X-DAVDART-RECIPIENT';

/// Extra property: who created it.
const inboxFromProperty = 'X-DAVDART-FROM';

/// Extra property: why it exists (an [InboxReason] name).
const inboxReasonProperty = 'X-DAVDART-REASON';

/// Extra property: uid of the comment an item points to (mentions).
const inboxCommentProperty = 'X-DAVDART-COMMENT';

/// Extra property: uid of the project folder the item is assigned to.
const inboxProjectProperty = 'X-DAVDART-PROJECT';

/// How long a closed item is kept (for undo) before it is purged.
const inboxKeepDays = 30;

/// Why an inbox item exists.
enum InboxReason {
  captured,
  assigned,
  mention,
  notify;

  static InboxReason parse(String s) => InboxReason.values.firstWhere(
        (r) => r.name == s.toLowerCase().trim(),
        orElse: () => throw FormatException(
          'unknown reason "$s" (expected ${InboxReason.values.map((r) => r.name).join(', ')})',
        ),
      );

  static InboxReason? tryParse(String? s) {
    for (final r in InboxReason.values) {
      if (r.name == s?.toLowerCase().trim()) return r;
    }
    return null;
  }
}

/// One inbox item, read from an [inboxTag] note. STATUS DRAFT is open, FINAL
/// closed; the close time is the note's last-modified time.
class InboxItem {
  const InboxItem({
    required this.uid,
    required this.title,
    required this.recipient,
    required this.from,
    required this.reason,
    this.body = '',
    this.targetUid,
    this.commentUid,
    this.projectUid,
    this.closed = false,
    this.created,
    this.modified,
    this.href,
    this.etag,
  });

  factory InboxItem.fromNote(Note n) => InboxItem(
        uid: n.uid,
        title: n.summary,
        body: n.description,
        recipient: extraValue(n.extraLines, inboxRecipientProperty) ?? '',
        from: extraValue(n.extraLines, inboxFromProperty) ?? '',
        reason: InboxReason.tryParse(
              extraValue(n.extraLines, inboxReasonProperty),
            ) ??
            InboxReason.notify,
        targetUid: extraValue(n.extraLines, commentTargetProperty),
        commentUid: extraValue(n.extraLines, inboxCommentProperty),
        projectUid: extraValue(n.extraLines, inboxProjectProperty),
        closed: n.status?.toUpperCase() == 'FINAL',
        created: n.created,
        modified: n.lastModified,
        href: n.href,
        etag: n.etag,
      );

  final String uid;
  final String title;
  final String body;
  final String recipient;
  final String from;
  final InboxReason reason;

  /// Uid of the item this points to, or null.
  final String? targetUid;

  /// Uid of the comment this points to (mentions), or null.
  final String? commentUid;

  /// Uid of the project folder this item is assigned to, or null.
  final String? projectUid;
  final bool closed;
  final DateTime? created;

  /// Last change; for a closed item, when it was closed.
  final DateTime? modified;
  final String? href;
  final String? etag;

  Map<String, Object?> toJson() => {
        'uid': uid,
        'title': title,
        if (body.isNotEmpty) 'body': body,
        'recipient': recipient,
        'from': from,
        'reason': reason.name,
        if (targetUid != null) 'target': targetUid,
        if (commentUid != null) 'comment': commentUid,
        if (projectUid != null) 'project': projectUid,
        'status': closed ? 'closed' : 'open',
        if (created != null) 'created': created!.toIso8601String(),
        if (closed && modified != null) 'closed': modified!.toIso8601String(),
        if (href != null) 'href': href,
        if (etag != null) 'etag': etag,
      };
}

/// The title of the notice an assignment writes to [recipient]'s inbox: from
/// [actor], or neutral when [actor] assigns the item to themselves (it is a
/// reminder then, not a message from somebody else).
String assignNoticeTitle({
  required String actor,
  required String recipient,
  required String itemTitle,
}) =>
    actor == recipient
        ? 'Assigned to yourself: $itemTitle'
        : '@$actor assigned you "$itemTitle"';

/// What an assignment change does to the open inbox items for the item (see
/// [planAssignInbox]). The CLI/MCP service and the app both follow the plan
/// and only differ in how they store it, so the two cannot drift.
class AssignInboxPlan {
  const AssignInboxPlan({
    this.close = const [],
    this.kept,
    this.open = false,
  });

  /// Uids of the open assigned items to close: the previous assignee's, and
  /// any of the new assignee's beyond the first.
  final List<String> close;

  /// The open item kept for the new assignee, when one was already there.
  final String? kept;

  /// Whether a new open item for the new assignee must be written.
  final bool open;

  /// Nothing to close and nothing to write.
  bool get isEmpty => close.isEmpty && !open;
}

/// The inbox side of one assignment, decided without storage: [items] is the
/// inbox as currently read, [targetUid] the item being assigned, [prev] the
/// name it was assigned to and [next] the new one (null clears).
///
/// Every open item for [prev] goes, and so do all but the first for [next]:
/// two writers assigning at once can leave a duplicate, and the next
/// assignment or unassign repairs it (at most one open item per item and
/// assignee in normal use). Assigning the same name again writes nothing,
/// but it is the repair path: an open item left behind for another name, or
/// a duplicate, is closed, so a close that was lost does not stay lost. It
/// never opens one then (a closed reminder stays closed).
AssignInboxPlan planAssignInbox({
  required Iterable<InboxItem> items,
  required String targetUid,
  required String? prev,
  required String? next,
}) {
  final same = prev == next;
  final target = next == reservedRecipient ? null : next;
  final close = <String>[];
  InboxItem? keep;
  for (final i in items) {
    if (i.closed ||
        i.reason != InboxReason.assigned ||
        i.targetUid != targetUid) {
      continue;
    }
    if (target != null && i.recipient == target) {
      if (keep == null) {
        keep = i;
      } else {
        close.add(i.uid);
      }
    } else if (same || (prev != null && i.recipient == prev)) {
      // The previous assignee's item; on a repeat assignment anything else
      // still open for the item, since nothing but [next] can be right.
      close.add(i.uid);
    }
  }
  return AssignInboxPlan(
    close: close,
    kept: keep?.uid,
    open: !same && target != null && keep == null,
  );
}

/// The note that stores an inbox item.
Note buildInboxNote({
  required String uid,
  required String title,
  required String body,
  required String recipient,
  required String from,
  required InboxReason reason,
  String? targetUid,
  String? commentUid,
  String? projectUid,
  required DateTime now,
}) {
  final n = Note(
    uid: uid,
    summary: title,
    description: body,
    categories: [inboxTag],
    status: 'DRAFT',
    created: now,
    lastModified: now,
  );
  setExtraValue(n.extraLines, inboxRecipientProperty, recipient);
  setExtraValue(n.extraLines, inboxFromProperty, from);
  setExtraValue(n.extraLines, inboxReasonProperty, reason.name);
  setExtraValue(n.extraLines, commentTargetProperty, targetUid);
  setExtraValue(n.extraLines, inboxCommentProperty, commentUid);
  setExtraValue(n.extraLines, inboxProjectProperty, projectUid);
  return n;
}
