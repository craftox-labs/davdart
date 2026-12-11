import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../data/agents_api.dart';
import '../state/agent_snippets.dart';
import '../state/app_state.dart';
import 'parts.dart';
import 'segmented.dart';
import 'surface.dart';
import 'theme.dart';

/// The dialogs of the Agents screen: rotate, revoke, and the one-time
/// "Connect this agent" dialog, plus the pickers the Connect flow and the Edit
/// dialog share. Editing an agent is in `agent_edit_dialog.dart`.

/// One choice of a [MeaningPicker]: the value, its short label, one line of
/// explanation, and the key stems of the segment and the line.
class Meaning<T> {
  const Meaning(this.value, this.label, this.meaning, this.id);
  final T value;
  final String label;
  final String meaning;
  final String id;
}

/// A segmented selector with a one-line explanation of every choice under it,
/// the selected one in the body colour. Keys: `<pickKey>-<id>` per segment and
/// `<meaningKey>-<id>` per line. The role, harness and wake-up pickers use it.
class MeaningPicker<T> extends StatelessWidget {
  const MeaningPicker({
    super.key,
    required this.choices,
    required this.value,
    required this.onChanged,
    required this.pickKey,
    required this.meaningKey,
  });
  final List<Meaning<T>> choices;
  final T value;
  final ValueChanged<T> onChanged;
  final String pickKey;
  final String meaningKey;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.cardGap,
      children: [
        Segmented<T>(
          fullWidth: true,
          value: value,
          onChanged: onChanged,
          segments: [
            for (final c in choices)
              Segment(c.value, c.label, '$pickKey-${c.id}'),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: t.space.rowGap,
          children: [
            for (final c in choices)
              Text(
                c.meaning,
                key: Key('$meaningKey-${c.id}'),
                style: t.type.bodyStyle.copyWith(
                  color: c.value == value ? t.fg : t.muted,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// The role selector shared by Add agent and Edit.
class AgentRolePicker extends StatelessWidget {
  const AgentRolePicker({
    super.key,
    required this.value,
    required this.onChanged,
  });
  final AgentRole value;
  final ValueChanged<AgentRole> onChanged;

  @override
  Widget build(BuildContext context) => MeaningPicker<AgentRole>(
    value: value,
    onChanged: onChanged,
    pickKey: 'agent-role-pick',
    meaningKey: 'agent-role-meaning',
    choices: [
      for (final r in AgentRole.values)
        Meaning(r, r.label, '${r.label}: ${r.meaning}', r.wire),
    ],
  );
}

/// Whether [text] is a full http or https address a webhook can use.
bool isWebhookUrl(String text) {
  final u = Uri.tryParse(text.trim());
  return u != null &&
      (u.scheme == 'https' || u.scheme == 'http') &&
      u.host.isNotEmpty;
}

/// Runs the server's wake test and says how it went, one sentence.
Future<String> wakeTestMessage(AppState state, Agent agent) async {
  try {
    final r = await state.agents.change((a) => a.testWake(agent.name));
    return r.message;
  } on AgentsApiException catch (e) {
    return e.message;
  }
}

/// The row action: run the wake program once as a test, answer in a toast.
Future<void> sendTestWake(
  BuildContext context,
  AppState state,
  Agent agent,
) async {
  final text = await wakeTestMessage(state, agent);
  if (context.mounted) _toast(context, text);
}

void _toast(BuildContext context, String text) {
  if (!context.mounted) return;
  showFToast(context: context, title: Text(text));
}

/// Rotate: issues a new token (the old one stops working) and shows it once.
Future<void> rotateAgentToken(
  BuildContext context,
  AppState state,
  Agent agent,
) async {
  try {
    final grant = await state.agents.change((a) => a.rotate(agent.name));
    if (context.mounted) await showConnectAgentDialog(context, state, grant);
  } on AgentsApiException catch (e) {
    if (context.mounted) _toast(context, e.message);
  }
}

/// Revoke: removes the agent and its token for good.
Future<void> showRevokeAgentDialog(
  BuildContext context,
  AppState state,
  Agent agent,
) => showAppDialog(
  context,
  destructive: true,
  title: 'Revoke ${agent.name}?',
  width: tokensOf(context).sizes.dialogCompact,
  content: const Text(
    'Its token stops working at once and it leaves the roster. Items already '
    'assigned to it keep the name.',
  ),
  actions: [
    const CancelButton(),
    ActionButton(
      'Revoke',
      key: const Key('agent-revoke-confirm'),
      onPress: (ctx) async {
        Navigator.of(ctx).pop();
        try {
          await state.agents.change((a) => a.revoke(agent.name));
        } on AgentsApiException catch (e) {
          if (context.mounted) _toast(context, e.message);
        }
      },
    ),
  ],
);

/// A labelled block of copyable text: a title, the text in the code style and a
/// copy button. One definition for the token, the URL and every snippet.
class CopyBlock extends StatelessWidget {
  const CopyBlock({
    super.key,
    required this.label,
    required this.text,
    required this.id,
  });
  final String label;
  final String text;

  /// Names the keys: `copy-<id>` (the text) and `copy-<id>-button`.
  final String id;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.rowGap,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: t.type.labelStyle.copyWith(color: t.muted),
              ),
            ),
            IconAction(
              key: Key('copy-$id-button'),
              compact: true,
              icon: FLucideIcons.copy,
              tooltip: 'Copy',
              onPress: () {
                Clipboard.setData(ClipboardData(text: text));
                _toast(context, 'Copied');
              },
            ),
          ],
        ),
        Surface(
          padding: EdgeInsets.all(t.space.inlineGap),
          child: Text(text, key: Key('copy-$id'), style: t.type.monoStyle),
        ),
      ],
    );
  }
}

/// The one-time "Connect this agent" dialog after a create or rotate: the
/// token (shown once), the MCP URL and ready-to-paste snippets.
Future<void> showConnectAgentDialog(
  BuildContext context,
  AppState state,
  AgentGrant grant,
) {
  final url = grant.mcpUrl ?? state.agents.mcpUrl ?? '<MCP URL>';
  final token = grant.token;
  final t = tokensOf(context);
  return showAppDialog(
    context,
    title: 'Connect ${grant.name}',
    width: t.sizes.dialogWide,
    content: Builder(
      builder: (ctx) {
        final t = tokensOf(ctx);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: t.space.cardGap,
          children: [
            Text(
              'Copy the token now. It is shown only once; rotate it later if '
              'it is lost.',
              key: const Key('connect-warning'),
              style: t.type.bodyStyle.copyWith(color: t.warning),
            ),
            CopyBlock(label: 'TOKEN', text: token, id: 'token'),
            CopyBlock(label: 'MCP URL', text: url, id: 'url'),
            CopyBlock(
              label: 'ANY MCP CLIENT (JSON)',
              text: mcpClientJson(url, token),
              id: 'json',
            ),
            CopyBlock(
              label: 'CLAUDE CODE',
              text: claudeCodeCommand(url, token),
              id: 'claude',
            ),
            CopyBlock(
              label: 'CHECK WITH CURL',
              text: curlCheck(url, token),
              id: 'curl',
            ),
            Text(
              'The agent needs no other setup: the server describes the board '
              'to it.',
              style: t.type.bodyStyle.copyWith(color: t.muted),
            ),
          ],
        );
      },
    ),
    actions: [
      ActionButton(
        'Done',
        key: const Key('connect-done'),
        onPress: (ctx) => Navigator.of(ctx).pop(),
      ),
    ],
  );
}
