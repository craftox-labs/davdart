import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../data/agents_api.dart';
import '../state/agents_roster.dart';
import '../state/app_state.dart';
import 'agent_dialogs.dart';
import 'connect_flow.dart' show showAddAgentDialog;
import 'chips.dart';
import 'empty_state.dart';
import 'inbox_card.dart' show relativeAgo;
import 'note_menu.dart';
import 'option_keys.dart';
import 'overflow_tip.dart';
import 'parts.dart';
import 'surface.dart';
import 'theme.dart';

/// Settings > Agents: who may work on the board, with their role and webhook.
/// Reached from Settings and the palette ("Open Agents"). [AppState.agents]
/// is the data; a server without the agents API gets an explanation instead
/// of a list.
Future<void> showAgentsDialog(BuildContext context, AppState state) {
  state.agents.refresh();
  return showAppDialog(
    context,
    title: 'Agents',
    width: tokensOf(context).sizes.dialogXl,
    content: AgentsPanel(state: state),
    actions: [
      ListenableBuilder(
        listenable: state.agents,
        builder: (ctx, _) => ActionButton(
          'Add agent',
          key: const Key('agents-add'),
          onPress: state.agents.available
              ? (_) => showAddAgentDialog(context, state)
              : (_) {},
        ),
      ),
    ],
  );
}

/// The roster as a list, or why there is none.
class AgentsPanel extends StatelessWidget {
  const AgentsPanel({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state.agents,
    builder: (ctx, _) {
      final r = state.agents;
      final t = tokensOf(ctx);
      switch (r.status) {
        case RosterStatus.idle:
        case RosterStatus.loading:
          if (r.agents.isEmpty) {
            return const EmptyState(
              'Loading agents…',
              key: Key('agents-loading'),
              centered: true,
            );
          }
        case RosterStatus.unavailable:
          return const EmptyState(
            'Agents are managed on the web app, served by your davdart '
            'server. This app is not connected to a server that offers it.',
            key: Key('agents-unavailable'),
            centered: true,
          );
        case RosterStatus.failed:
          return Column(
            key: const Key('agents-failed'),
            mainAxisSize: MainAxisSize.min,
            children: [
              EmptyState(
                r.message ?? 'Could not load agents.',
                centered: true,
                error: true,
              ),
              ActionButton(
                'Retry',
                key: const Key('agents-retry'),
                onPress: (_) => r.refresh(),
              ),
            ],
          );
        case RosterStatus.ready:
          break;
      }
      if (r.agents.isEmpty) {
        return const EmptyState(
          'No agents yet. Add one to let an AI agent read or work on your '
          'boards.',
          key: Key('agents-empty'),
          centered: true,
        );
      }
      return Column(
        key: const Key('agents-list'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: t.space.rowGap,
        children: [
          for (final a in r.agents) AgentRow(state: state, agent: a),
        ],
      );
    },
  );
}

/// The menu of one agent, built once for the ⋯ button and the right-click.
List<List<NoteMenuItem>> agentMenuGroups(
  BuildContext context,
  AppState state,
  Agent a,
) => [
  [
    NoteMenuItem(
      'Change role…',
      FLucideIcons.shieldCheck,
      () => showAgentRoleDialog(context, state, a),
      key: Key('agent-menu-role-${a.name}'),
    ),
    NoteMenuItem(
      a.hasWebhook ? 'Edit webhook…' : 'Set webhook…',
      FLucideIcons.webhook,
      () => showAgentWebhookDialog(context, state, a),
      key: Key('agent-menu-webhook-${a.name}'),
    ),
    if (a.wakesAutomatically)
      NoteMenuItem(
        'Send test wake',
        FLucideIcons.send,
        () => sendTestWake(context, state, a),
        key: Key('agent-menu-testwake-${a.name}'),
      ),
    if (a.hasWebhook)
      NoteMenuItem(
        'Send test webhook',
        FLucideIcons.send,
        () => sendTestWebhook(context, state, a),
        key: Key('agent-menu-test-${a.name}'),
      ),
    NoteMenuItem(
      'Rotate token…',
      FLucideIcons.refreshCw,
      () => rotateAgentToken(context, state, a),
      key: Key('agent-menu-rotate-${a.name}'),
    ),
  ],
  [
    NoteMenuItem(
      'Revoke…',
      FLucideIcons.trash2,
      () => showRevokeAgentDialog(context, state, a),
      key: Key('agent-menu-revoke-${a.name}'),
    ),
  ],
];

/// One agent: name, role chip, age and webhook state, with the ⋯ menu (also on
/// right-click and long press).
class AgentRow extends StatelessWidget {
  const AgentRow({super.key, required this.state, required this.agent});
  final AppState state;
  final Agent agent;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final a = agent;
    final ago = relativeAgo(a.created, DateTime.now());
    final groups = agentMenuGroups(context, state, a);
    return ActionContextMenu(
      groups: groups,
      child: ConstrainedBox(
        key: Key('agent-row-${a.name}'),
        constraints: BoxConstraints(minHeight: t.sizes.touchTarget),
        child: Surface(
          padding: EdgeInsets.symmetric(
            horizontal: t.space.cardPadding,
            vertical: t.space.rowGap,
          ),
          child: Row(
            spacing: t.space.inlineGap,
            children: [
              Icon(FLucideIcons.bot, size: t.icons.md, color: t.muted),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    OverflowTip(a.name, textKey: Key('agent-name-${a.name}')),
                    Text(
                      [
                        if (ago.isNotEmpty) 'Added $ago',
                        a.wakesAutomatically
                            ? 'Wakes automatically'
                            : a.hasWebhook
                            ? 'Webhook on'
                            : 'No webhook',
                        if (a.lastSeen != null)
                          'last seen ${relativeAgo(a.lastSeen, DateTime.now())}'
                      ].join(' · '),
                      key: Key('agent-meta-${a.name}'),
                      style: t.type.captionStyle.copyWith(color: t.muted),
                    ),
                  ],
                ),
              ),
              KeyedSubtree(
                key: Key('agent-role-${a.name}'),
                child: TagChip(a.role.label),
              ),
              KeyPopoverMenu(
                menuAnchor: Alignment.topRight,
                childAnchor: Alignment.bottomRight,
                menuBuilder: (ctx, controller, _) => [
                  for (final g in groups)
                    if (g.isNotEmpty)
                      FItemGroup(children: menuRows(ctx, controller, g)),
                ],
                builder: (ctx, controller, _) => IconAction(
                  key: Key('agent-more-${a.name}'),
                  compact: true,
                  tooltip: 'Agent actions',
                  icon: FLucideIcons.ellipsis,
                  onPress: controller.toggle,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
