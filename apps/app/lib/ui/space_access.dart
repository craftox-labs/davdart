import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../data/agents_api.dart';
import '../state/app_state.dart';
import 'theme.dart';

/// One Space an agent can be given: its server href and the name shown.
class SpaceChoice {
  const SpaceChoice(this.href, this.name);
  final String href;
  final String name;
}

/// The href the agent registry stores for a catalog Space's [collection]
/// (`user/space/` becomes `/user/space/`).
String spaceHref(String collection) {
  final c = collection.replaceFirst(RegExp(r'^/+'), '');
  return '/${c.endsWith('/') ? c : '$c/'}';
}

/// The Spaces of the server the app knows, by name. A Space that lives only on
/// this device has no collection on the server, so it cannot be granted.
List<SpaceChoice> spaceChoices(AppState state) => [
  for (final s in state.spaces)
    if (s.collection != null && (!s.hidden || s.id == state.currentSpaceId))
      SpaceChoice(spaceHref(s.collection!), s.name),
];

/// What the access section edits: every Space, or the ticked ones.
class SpaceAccess extends ChangeNotifier {
  SpaceAccess({this.all = false, Iterable<String> hrefs = const []})
    : hrefs = {...hrefs};

  /// A new agent: nothing ticked except the Space open now.
  factory SpaceAccess.forNewAgent(AppState state) {
    final id = state.currentSpaceId;
    final cur = [
      for (final s in state.spaces)
        if (s.id == id && s.collection != null) spaceHref(s.collection!),
    ];
    return SpaceAccess(hrefs: cur);
  }

  /// An existing agent's current access.
  factory SpaceAccess.of(Agent a) =>
      SpaceAccess(all: a.hasAllSpaces, hrefs: a.spaces ?? const []);

  bool all;
  final Set<String> hrefs;

  /// What the server stores: null for every Space, else the sorted hrefs.
  List<String>? get spaces => all ? null : (hrefs.toList()..sort());

  bool sameAs(Agent a) => all
      ? a.hasAllSpaces
      : !a.hasAllSpaces && setEquals(hrefs, a.spaces!.toSet());

  void setAll(bool v) {
    all = v;
    notifyListeners();
  }

  void toggle(String href, bool v) {
    v ? hrefs.add(href) : hrefs.remove(href);
    notifyListeners();
  }
}

/// The Access section shared by Add agent and Edit: an All Spaces switch and
/// one checkbox per Space. Keys: `agent-spaces-all`, `agent-space-<href>`,
/// `agent-spaces-note`.
class SpaceAccessPicker extends StatelessWidget {
  const SpaceAccessPicker({
    super.key,
    required this.access,
    required this.choices,
  });
  final SpaceAccess access;
  final List<SpaceChoice> choices;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: access,
    builder: (ctx, _) {
      final t = tokensOf(ctx);
      // A Space the agent already has that this app does not list stays
      // visible (by its href), so saving does not drop it silently.
      final known = {for (final c in choices) c.href};
      final all = [
        ...choices,
        for (final h in access.hrefs)
          if (!known.contains(h)) SpaceChoice(h, h),
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: t.space.cardGap,
        children: [
          Text('ACCESS', style: t.type.labelStyle.copyWith(color: t.muted)),
          FCheckbox(
            key: const Key('agent-spaces-all'),
            value: access.all,
            onChange: access.setAll,
            label: const Text('All Spaces'),
          ),
          Text(
            access.all
                ? 'This agent can see every Space, including ones you add '
                      'later.'
                : 'This agent can only see the Spaces you tick.',
            key: const Key('agent-spaces-note'),
            style: t.type.bodyStyle.copyWith(color: t.muted),
          ),
          if (!access.all)
            for (final c in all)
              FCheckbox(
                key: Key('agent-space-${c.href}'),
                value: access.hrefs.contains(c.href),
                onChange: (v) => access.toggle(c.href, v),
                label: Text(c.name, overflow: TextOverflow.ellipsis),
              ),
          if (!access.all && access.hrefs.isEmpty)
            Text(
              all.isEmpty
                  ? 'No Spaces are on the server yet, so this agent will see '
                        'nothing.'
                  : 'Nothing ticked: this agent will see nothing.',
              key: const Key('agent-spaces-empty'),
              style: t.type.captionStyle.copyWith(color: t.warning),
            ),
        ],
      );
    },
  );
}
