import 'extra_lines.dart';
import 'note.dart';

/// Tag of a comment note: a VJOURNAL whose `RELATED-TO` parent (or
/// [commentTargetProperty]) is the item it comments on. Hidden from every
/// note, task, search, tree, board and count listing, like `kind-view`.
const commentTag = 'kind-comment';

/// Tag of an inbox item note (see `inbox.dart`). Hidden like [commentTag].
const inboxTag = 'kind-inbox';

/// Extra property naming the target of a comment or inbox item by uid. Used
/// for targets that are not notes or tasks of the same collection (events),
/// and by inbox items always.
const commentTargetProperty = 'X-DAVDART-TARGET';

/// Extra property: the author's name.
const commentAuthorProperty = 'X-DAVDART-AUTHOR';

/// Extra property: `human` or `agent`.
const commentAuthorKindProperty = 'X-DAVDART-AUTHOR-KIND';

/// Extra property, one line per mentioned recipient.
const commentMentionProperty = 'X-DAVDART-MENTION';

/// Author kinds.
const authorKinds = ['human', 'agent'];

/// True for a note tagged [commentTag].
bool isCommentNote(Note n) => n.categories.contains(commentTag);

/// True for a note tagged [inboxTag].
bool isInboxNote(Note n) => n.categories.contains(inboxTag);

/// True for a comment or inbox note: the one shared predicate every listing
/// uses to leave them out (and `isStructuralNote` includes).
bool isThreadNote(Note n) => isCommentNote(n) || isInboxNote(n);

/// A name (author, recipient, mention) made safe for a property line:
/// lower case, no leading `@`, only letters, digits and `._-`. Null when
/// nothing is left.
String? cleanName(String? name) {
  if (name == null) return null;
  var s = name.trim();
  while (s.startsWith('@')) {
    s = s.substring(1);
  }
  s = s.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_').toLowerCase();
  if (s.length > 64) s = s.substring(0, 64);
  return s.isEmpty ? null : s;
}

/// Reserved name: `inbox list --for all` means everyone, so it is never a
/// mention or a recipient.
const reservedRecipient = 'all';

final _mention = RegExp(r'(?<![\w@.])@([A-Za-z0-9][A-Za-z0-9._-]*)');

/// The `@name` mentions in [text], cleaned, without duplicates, in order of
/// appearance. A trailing `.`, `-` or `_` (sentence end) is not part of a name.
List<String> mentionsIn(String text) {
  final out = <String>[];
  for (final m in _mention.allMatches(text)) {
    final n = cleanName(m.group(1)!.replaceAll(RegExp(r'[._-]+$'), ''));
    if (n != null && n != reservedRecipient && !out.contains(n)) out.add(n);
  }
  return out;
}

/// One comment on an item, read from a [commentTag] note.
class Comment {
  const Comment({
    required this.uid,
    required this.targetUid,
    required this.author,
    required this.authorKind,
    required this.body,
    this.mentions = const [],
    this.created,
    this.modified,
    this.href,
    this.etag,
  });

  factory Comment.fromNote(Note n) => Comment(
        uid: n.uid,
        targetUid: extraValue(n.extraLines, commentTargetProperty) ??
            n.parentUid ??
            '',
        author: extraValue(n.extraLines, commentAuthorProperty) ?? '',
        authorKind:
            extraValue(n.extraLines, commentAuthorKindProperty) == 'agent'
                ? 'agent'
                : 'human',
        body: n.description,
        mentions: extraValues(n.extraLines, commentMentionProperty),
        created: n.created,
        modified: n.lastModified,
        href: n.href,
        etag: n.etag,
      );

  final String uid;

  /// Uid of the item commented on.
  final String targetUid;
  final String author;

  /// `human` or `agent`.
  final String authorKind;
  final String body;

  /// Recipients named in the comment (the author too, when named).
  final List<String> mentions;
  final DateTime? created;
  final DateTime? modified;
  final String? href;
  final String? etag;

  /// True once the body was changed after it was written. A few seconds of
  /// slack: saving stamps the modified time a moment after the created time.
  bool get edited =>
      created != null &&
      modified != null &&
      modified!.difference(created!) > const Duration(seconds: 5);

  Map<String, Object?> toJson() => {
        'uid': uid,
        'target': targetUid,
        'author': author,
        'authorKind': authorKind,
        'body': body,
        if (mentions.isNotEmpty) 'mentions': mentions,
        if (created != null) 'created': created!.toIso8601String(),
        if (edited) 'modified': modified!.toIso8601String(),
        if (href != null) 'href': href,
        if (etag != null) 'etag': etag,
      };
}

/// The note that stores a comment. [parent] is set for a target that is a note
/// or task of the same collection; otherwise the target uid goes in
/// [commentTargetProperty].
Note buildCommentNote({
  required String uid,
  required String targetUid,
  required bool asParent,
  required String author,
  required String authorKind,
  required String body,
  required List<String> mentions,
  required DateTime now,
}) {
  final n = Note(
    uid: uid,
    description: body,
    categories: [commentTag],
    parentUid: asParent ? targetUid : null,
    created: now,
    lastModified: now,
  );
  if (!asParent) setExtraValue(n.extraLines, commentTargetProperty, targetUid);
  setExtraValue(n.extraLines, commentAuthorProperty, author);
  setExtraValue(n.extraLines, commentAuthorKindProperty, authorKind);
  setExtraValues(n.extraLines, commentMentionProperty, mentions);
  return n;
}
