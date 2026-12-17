import 'note.dart';
import 'plan_item.dart';

/// Tag that marks a note as a project status update: a dated health report
/// (`health:` header plus the update text as body) filed under a project
/// through the parent link, like the latest update on a Linear project.
/// Updates are not cards, work items or plain notes. Like every `kind-*` tag
/// it is hidden from user tag lists.
const updateTag = 'kind-update';

/// The canonical health words, best first.
const updateHealths = ['on-track', 'at-risk', 'off-track'];

/// True for a note tagged [updateTag].
bool isUpdate(Note n) => n.categories.contains(updateTag);

/// Canonical health word for [s] (`on-track`, `at-risk`, `off-track`), or
/// null when unknown. Case-insensitive; space, underscore or no separator
/// are accepted (`On track`, `ontrack`, `at_risk`). Text after the word
/// (`at-risk (scope)`) is ignored.
String? parseHealth(String? s) {
  if (s == null) return null;
  final word = s.trim().toLowerCase().split(RegExp(r'[(;,]')).first;
  final key = word.replaceAll(RegExp(r'[\s_-]+'), '');
  return switch (key) {
    'ontrack' => 'on-track',
    'atrisk' => 'at-risk',
    'offtrack' => 'off-track',
    _ => null,
  };
}

/// The health of update [n] from its `health:` header, or null when missing
/// or unknown.
String? healthOf(Note n) => parseHealth(PlanItem.fromNote(n).fields['health']);

/// Description for a new update: `health:` header, blank line, [text].
String formatUpdateBody(String health, String text) {
  final h = parseHealth(health);
  if (h == null) throw FormatException(invalidHealthMessage(health));
  return text.trim().isEmpty ? 'health: $h' : 'health: $h\n\n$text';
}

/// Error text for an unknown health value.
String invalidHealthMessage(String? v) =>
    'unknown health "${v ?? ''}": use ${updateHealths.join(', ')}';

DateTime _when(Note n) => n.created ?? n.dtstamp;

/// The updates of [projectUid] (notes tagged [updateTag] whose parent it is),
/// newest first by created (dtstamp when missing).
List<Note> updatesOf(String projectUid, Iterable<Note> notes) => [
      for (final n in notes)
        if (isUpdate(n) && n.parentUid == projectUid) n,
    ]..sort((a, b) {
        final c = _when(b).compareTo(_when(a));
        return c != 0 ? c : a.uid.compareTo(b.uid);
      });

/// The newest update of [projectUid], or null.
Note? latestUpdate(String projectUid, Iterable<Note> notes) {
  final all = updatesOf(projectUid, notes);
  return all.isEmpty ? null : all.first;
}

/// True when a project with open work has no update within [after] of [now]:
/// [latest] is null or older. [hasOpenWork] false (nothing to report) is
/// never missing. Pure.
bool updateMissing(
  Note? latest,
  DateTime now, {
  Duration after = const Duration(days: 14),
  bool hasOpenWork = true,
}) {
  if (!hasOpenWork) return false;
  if (latest == null) return true;
  return now.difference(_when(latest)) > after;
}
