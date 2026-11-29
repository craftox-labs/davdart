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
