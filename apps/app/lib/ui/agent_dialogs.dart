import 'package:davdart/davdart.dart' show validAssignee;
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

/// The dialogs of the Agents screen: add, change role, webhook, revoke, and the
/// one-time "Connect this agent" and webhook-secret dialogs.

/// A one-line explanation of every role, the selected one in the body colour.
class _RoleMeanings extends StatelessWidget {
  const _RoleMeanings(this.value);
  final AgentRole value;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: t.space.rowGap,
      children: [
        for (final r in AgentRole.values)
          Text(
            '${r.label}: ${r.meaning}',
            key: Key('agent-role-meaning-${r.wire}'),
            style: t.type.captionStyle.copyWith(
              color: r == value ? t.fg : t.muted,
            ),
          ),
      ],
    );
  }
}

/// The role selector shared by Add agent and Change role.
class _RolePicker extends StatelessWidget {
  const _RolePicker({required this.value, required this.onChanged});
  final AgentRole value;
  final ValueChanged<AgentRole> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: tokensOf(context).space.cardGap,
    children: [
      Segmented<AgentRole>(
        fullWidth: true,
        value: value,
        onChanged: onChanged,
        segments: [
          for (final r in AgentRole.values)
            Segment(r, r.label, 'agent-role-pick-${r.wire}'),
        ],
      ),
      _RoleMeanings(value),
    ],
  );
}

/// Runs the server's webhook test and says how it went, one sentence.
Future<String> _webhookTestMessage(AppState state, Agent agent) async {
  try {
    final r = await state.agents.change((a) => a.testWebhook(agent.name));
    return r.message;
  } on AgentsApiException catch (e) {
    return e.message;
  }
}

/// The row action: send a test request to the saved webhook, answer in a toast.
Future<void> sendTestWebhook(
  BuildContext context,
  AppState state,
  Agent agent,
) async {
  final text = await _webhookTestMessage(state, agent);
  if (context.mounted) _toast(context, text);
}

void _toast(BuildContext context, String text) {
  if (!context.mounted) return;
  showFToast(context: context, title: Text(text));
}

/// Add agent: a name and a role; on success the one-time connect dialog.
Future<void> showAddAgentDialog(BuildContext context, AppState state) {
  final name = TextEditingController();
  final busy = ValueNotifier(false);
  var role = AgentRole.contributor;
  String? error;
  void Function(void Function())? redraw;

  Future<void> submit(BuildContext ctx) async {
    if (busy.value) return;
    String? n;
    try {
      n = validAssignee(name.text);
    } on FormatException catch (e) {
      redraw?.call(() => error = e.message);
      return;
    }
    if (n == null) {
      redraw?.call(() => error = 'Enter a name');
      return;
    }
    busy.value = true;
    try {
      final grant = await state.agents.change((a) => a.create(n!, role));
      if (ctx.mounted) Navigator.of(ctx).pop();
      if (context.mounted) await showConnectAgentDialog(context, state, grant);
    } on AgentsApiException catch (e) {
      busy.value = false;
      redraw?.call(() => error = e.message);
    }
  }

  return showAppDialog(
    context,
    title: 'Add agent',
    width: tokensOf(context).sizes.dialogLg,
    busy: busy,
    content: StatefulBuilder(
      builder: (ctx, setState) {
        redraw = setState;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: tokensOf(ctx).space.sectionGap,
          children: [
            field(
              key: const Key('agent-name'),
              controller: name,
              autofocus: true,
              label: 'Name',
              hint: 'claude-code',
              error: error,
              onChange: (_) {
                if (error != null) setState(() => error = null);
              },
              onSubmit: (_) => submit(ctx),
            ),
            _RolePicker(value: role, onChanged: (r) => setState(() => role = r)),
          ],
        );
      },
    ),
    actions: [
      ActionButton('Add', key: const Key('agent-create'), onPress: submit),
    ],
  );
}

/// Change role: the same picker, saved at once.
Future<void> showAgentRoleDialog(
  BuildContext context,
  AppState state,
  Agent agent,
) {
  var role = agent.role;
  final busy = ValueNotifier(false);
  String? error;
  void Function(void Function())? redraw;

  Future<void> submit(BuildContext ctx) async {
    if (busy.value) return;
    if (role == agent.role) {
      Navigator.of(ctx).pop();
      return;
    }
    busy.value = true;
    try {
      await state.agents.change((a) => a.setRole(agent.name, role));
      if (ctx.mounted) Navigator.of(ctx).pop();
    } on AgentsApiException catch (e) {
      busy.value = false;
      redraw?.call(() => error = e.message);
    }
  }

  return showAppDialog(
    context,
    title: 'Change role of ${agent.name}',
    width: tokensOf(context).sizes.dialogLg,
    busy: busy,
    content: StatefulBuilder(
      builder: (ctx, setState) {
        redraw = setState;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: tokensOf(ctx).space.sectionGap,
          children: [
            _RolePicker(value: role, onChanged: (r) => setState(() => role = r)),
            if (error != null)
              Text(
                error!,
                key: const Key('agent-error'),
                style: tokensOf(ctx).type.captionStyle.copyWith(
                  color: tokensOf(ctx).error,
                ),
              ),
          ],
        );
      },
    ),
    actions: [
      ActionButton('Save', key: const Key('agent-role-save'), onPress: submit),
    ],
  );
}

/// Webhook: where the server delivers events for this agent. Saving shows the
/// signing secret once; Remove clears the webhook.
Future<void> showAgentWebhookDialog(
  BuildContext context,
  AppState state,
  Agent agent,
) {
  final url = TextEditingController(text: agent.webhookUrl ?? '');
  final busy = ValueNotifier(false);
  String? error;
  String? testResult;
  final testing = ValueNotifier(false);
  void Function(void Function())? redraw;

  Future<void> test(BuildContext ctx) async {
    if (busy.value || testing.value) return;
    testing.value = true;
    redraw?.call(() => testResult = null);
    final text = await _webhookTestMessage(state, agent);
    testing.value = false;
    if (!ctx.mounted) return;
    redraw?.call(() => testResult = text);
  }

  Future<void> run(
    BuildContext ctx,
    Future<AgentUpdate> Function(AgentsApi) call,
  ) async {
    if (busy.value) return;
    busy.value = true;
    try {
      final r = await state.agents.change(call);
      if (ctx.mounted) Navigator.of(ctx).pop();
      final secret = r.webhookSecret;
      if (secret != null && context.mounted) {
        await showWebhookSecretDialog(context, agent.name, secret);
      }
    } on AgentsApiException catch (e) {
      busy.value = false;
      redraw?.call(() => error = e.message);
    }
  }

  void save(BuildContext ctx) {
    final u = Uri.tryParse(url.text.trim());
    if (u == null || !(u.scheme == 'https' || u.scheme == 'http') || u.host.isEmpty) {
      redraw?.call(() => error = 'Enter a full http or https address');
      return;
    }
    run(ctx, (a) => a.setWebhook(agent.name, url.text.trim()));
  }

  return showAppDialog(
    context,
    title: 'Webhook for ${agent.name}',
    width: tokensOf(context).sizes.dialogLg,
    busy: busy,
    content: StatefulBuilder(
      builder: (ctx, setState) {
        redraw = setState;
        final t = tokensOf(ctx);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: t.space.sectionGap,
          children: [
            field(
              key: const Key('agent-webhook-url'),
              controller: url,
              autofocus: true,
              label: 'URL',
              hint: 'https://example.com/hooks/davdart',
              error: error,
              onChange: (_) {
                if (error != null) setState(() => error = null);
              },
              onSubmit: (_) => save(ctx),
            ),
            Text(
              'When this agent is assigned something, mentioned or sent an '
              'inbox item, the server posts the event here as JSON. Each '
              'delivery is signed with a secret, shown once after you save.',
              style: t.type.captionStyle.copyWith(color: t.muted),
            ),
            Text(
              'This server sends the request, so the agent URL must be '
              'reachable from the machine running the app.',
              key: const Key('agent-webhook-reach'),
              style: t.type.captionStyle.copyWith(color: t.muted),
            ),
            Text(
              'Send test posts a signed ping to the saved address. Save a '
              'changed URL first.',
              key: const Key('agent-webhook-test-hint'),
              style: t.type.captionStyle.copyWith(color: t.muted),
            ),
            if (testResult != null)
              Text(
                testResult!,
                key: const Key('agent-webhook-test-result'),
                style: t.type.captionStyle.copyWith(
                  color: testResult!.startsWith('Delivered') ? t.fg : t.error,
                ),
              ),
          ],
        );
      },
    ),
    actions: [
      if (agent.hasWebhook)
        ListenableBuilder(
          listenable: Listenable.merge([url, testing]),
          builder: (ctx, _) => FButton(
            key: const Key('agent-webhook-test'),
            variant: FButtonVariant.outline,
            mainAxisSize: MainAxisSize.min,
            onPress: url.text.trim() == agent.webhookUrl && !testing.value
                ? () => test(ctx)
                : null,
            child: Text(testing.value ? 'Sending…' : 'Send test'),
          ),
        ),
      if (agent.hasWebhook)
        FButton(
          key: const Key('agent-webhook-remove'),
          variant: FButtonVariant.outline,
          mainAxisSize: MainAxisSize.min,
          onPress: () => run(context, (a) => a.setWebhook(agent.name, null)),
          child: const Text('Remove webhook'),
        ),
      ActionButton('Save', key: const Key('agent-webhook-save'), onPress: save),
    ],
  );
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
  width: tokensOf(context).sizes.dialogMd,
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
    width: t.sizes.dialogXl,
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
              style: t.type.captionStyle.copyWith(color: t.muted),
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

/// The webhook's signing secret, shown once.
Future<void> showWebhookSecretDialog(
  BuildContext context,
  String name,
  String secret,
) => showAppDialog(
  context,
  title: 'Webhook secret for $name',
  width: tokensOf(context).sizes.dialogLg,
  content: Builder(
    builder: (ctx) {
      final t = tokensOf(ctx);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: t.space.cardGap,
        children: [
          Text(
            'Deliveries are signed with this secret. Copy it now: it is shown '
            'only once.',
            key: const Key('webhook-secret-warning'),
            style: t.type.bodyStyle.copyWith(color: t.warning),
          ),
          CopyBlock(label: 'SECRET', text: secret, id: 'secret'),
        ],
      );
    },
  ),
  actions: [
    ActionButton(
      'Done',
      key: const Key('webhook-secret-done'),
      onPress: (ctx) => Navigator.of(ctx).pop(),
    ),
  ],
);
