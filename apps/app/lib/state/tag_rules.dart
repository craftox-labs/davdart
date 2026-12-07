/// The one reading of an item's user-facing tags: the categories it carries,
/// trimmed, without the `status-`/`kind-` markers the app writes for its own
/// machinery (a board status, a folder or container kind). Order is kept and
/// repeats are not dropped: a caller that wants a set sorts and dedupes.
List<String> plainTags(Iterable<String> categories) => [
  for (final c in categories)
    if (c.trim().isNotEmpty &&
        !c.startsWith('status-') &&
        !c.startsWith('kind-'))
      c.trim(),
];

/// The tag choices of a Filter menu over [items]: every tag in use, once,
/// sorted, so the menu reads the same whatever order the items come in.
List<String> tagChoices(Iterable<Iterable<String>> items) =>
    {for (final tags in items) ...tags}.toList()..sort();

/// Whether a tag filter [selected] keeps an item carrying [tags]: an empty
/// selection keeps everything, otherwise any selected tag does (an exact
/// match, as the tag filters before the personal pages had it).
bool keepsTags(Set<String> selected, Iterable<String> tags) =>
    selected.isEmpty || tags.any(selected.contains);
