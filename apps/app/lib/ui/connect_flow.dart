import 'dart:async';

import 'package:davdart/davdart.dart' show validAssignee;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../data/agents_api.dart';
import '../state/agent_snippets.dart';
import 'segmented.dart';
import '../state/app_state.dart';
import 'agent_dialogs.dart';
import 'inbox_card.dart' show relativeAgo;
import 'parts.dart';
import 'theme.dart';

/// How the server gets the agent's attention.
enum Wake { auto, poll, webhook, none }

/// How often the open dialog asks the server whether the agent has called:
/// 4 seconds (a quarter of a minute; polling, not motion).
final connectPollEvery = const Duration(minutes: 1) ~/ 15;

const _stepTitles = ['Name and role', 'Connect it', 'Wake-up', 'Done'];

/// The state of one run of the Connect flow. Steps: 0 name and role (the
/// agent is created when it ends), 1 harness and paste-in text, 2 wake-up,
/// 3 summary with the connection status.
class ConnectFlow extends ChangeNotifier {
  ConnectFlow(this.state, {Duration? pollEvery})
    : pollEvery = pollEvery ?? connectPollEvery;

  final AppState state;
  final Duration pollEvery;

  final name = TextEditingController();
  final webhookUrl = TextEditingController();
  final busy = ValueNotifier(false);
  final testing = ValueNotifier(false);

  int step = 0;
  bool _wakeTouched = false;
  AgentRole role = AgentRole.contributor;
  Harness harness = Harness.claudeCode;
  Where where = Where.sameMachine;
  Wake wake = Wake.poll;
  AgentGrant? grant;
  String? error;

  /// Whether the server has this agent on automatic wake.
  bool savedAuto = false;

  /// The saved webhook address and its once-shown secret.
  String? savedWebhook;
  String? webhookSecret;
  String? testResult;

  Timer? _timer;
  bool _disposed = false;

  /// The id the name cleans to, or null while it is empty or not allowed.
  String? get cleaned {
    try {
      return validAssignee(name.text);
    } on FormatException {
      return null;
    }
  }

  String get url {
    final tail = grant?.mcpUrl ?? state.agents.mcpUrl ?? '<MCP URL>';
    final local = grant?.mcpLocalUrl ?? state.agents.mcpLocalUrl;
    return where == Where.sameMachine && local != null ? local : tail;
  }

  /// Whether the server offers automatic wake.
  bool get autoAvailable => state.agents.wakeExec;

  /// The agent as the server last listed it.
  Agent? get agent {
    final n = grant?.name;
    for (final a in state.agents.agents) {
      if (a.name == n) return a;
    }
    return null;
  }

  void _set(void Function() f) {
    f();
    if (!_disposed) notifyListeners();
  }

  void edit(void Function() f) => _set(() {
    f();
    error = null;
  });

  /// Step 0 to 1: validates the name and creates the agent.
  Future<void> create() async {
    if (busy.value) return;
    String? n;
    try {
      n = validAssignee(name.text);
    } on FormatException catch (e) {
      _set(() => error = e.message);
      return;
    }
    if (n == null) {
      _set(() => error = 'Enter a name');
      return;
    }
    busy.value = true;
    try {
      final g = await state.agents.change((a) => a.create(n!, role));
      grant = g;
      _timer = Timer.periodic(pollEvery, (_) => state.agents.refresh());
      _set(() => step = 1);
    } on AgentsApiException catch (e) {
      _set(() => error = e.message);
    } finally {
      if (!_disposed) busy.value = false;
    }
  }

  /// Moves on. From the wake-up step the server must match the choice: a
  /// webhook is saved at the address shown, and Poll or None removes any
  /// webhook saved earlier.
  Future<void> next() async {
    if (busy.value) return;
    if (step == 1) {
      // The recommended wake-up for Maus, when the server can do it.
      if (autoAvailable && harness == Harness.maus && !_wakeTouched) {
        wake = Wake.auto;
      } else if (wake == Wake.auto && !autoAvailable) {
        wake = Wake.poll;
      }
    }
    if (step == 2) {
      if (wake == Wake.auto) {
        if (!await _saveAuto()) return;
        savedWebhook = null;
        webhookSecret = null;
      } else if (savedAuto) {
        busy.value = true;
        try {
          await state.agents.change((a) => a.setWake(grant!.name, false));
          if (_disposed) return;
          savedAuto = false;
          testResult = null;
        } on AgentsApiException catch (e) {
          _set(() => error = e.message);
          return;
        } finally {
          if (!_disposed) busy.value = false;
        }
      }
      if (wake == Wake.auto) {
        // Nothing more to check: the server wakes the agent.
      } else if (wake == Wake.webhook) {
        if (savedWebhook == null || savedWebhook != webhookUrl.text.trim()) {
          _set(
            () => error = 'Save the webhook first, or choose another option.',
          );
          return;
        }
      } else if (savedWebhook != null) {
        busy.value = true;
        try {
          await state.agents.change((a) => a.setWebhook(grant!.name, null));
          if (_disposed) return;
          savedWebhook = null;
          webhookSecret = null;
          testResult = null;
        } on AgentsApiException catch (e) {
          _set(() => error = e.message);
          return;
        } finally {
          if (!_disposed) busy.value = false;
        }
      }
    }
    _set(() {
      error = null;
      step++;
    });
  }

  /// Turns automatic wake on at the server (once). False when it failed.
  Future<bool> _saveAuto() async {
    if (savedAuto) return true;
    busy.value = true;
    try {
      await state.agents.change((a) => a.setWake(grant!.name, true));
      if (_disposed) return false;
      savedAuto = true;
      return true;
    } on AgentsApiException catch (e) {
      _set(() => error = e.message);
      return false;
    } finally {
      if (!_disposed) busy.value = false;
    }
  }

  void back() => _set(() {
    error = null;
    step--;
  });

  /// The user picked a wake-up themselves: do not preselect over it.
  void pickWake(Wake w) => edit(() {
    wake = w;
    _wakeTouched = true;
  });

  Future<void> saveWebhook() async {
    if (busy.value) return;
    final u = webhookUrl.text.trim();
    if (!isWebhookUrl(u)) {
      _set(() => error = 'Enter a full http or https address');
      return;
    }
    busy.value = true;
    try {
      final r = await state.agents.change((a) => a.setWebhook(grant!.name, u));
      _set(() {
        error = null;
        savedAuto = false; // a webhook replaces automatic wake
        savedWebhook = u;
        webhookSecret = r.webhookSecret ?? webhookSecret;
        testResult = null;
      });
    } on AgentsApiException catch (e) {
      _set(() => error = e.message);
    } finally {
      if (!_disposed) busy.value = false;
    }
  }

  Future<void> sendTest() async {
    final a = agent;
    if (testing.value || savedWebhook == null || a == null) return;
    testing.value = true;
    _set(() => testResult = null);
    final text = await webhookTestMessage(state, a);
    // The dialog may have been closed while the test ran.
    if (_disposed) return;
    testing.value = false;
    _set(() => testResult = text);
  }

  /// Send test for automatic wake. The server only tests an agent that has it
  /// on, so it is turned on first; when the test does not succeed it is turned
  /// off again (unless it was already saved), so a failed test never leaves
  /// automatic wake enabled behind the user's back.
  Future<void> sendWakeTest() async {
    final a = agent;
    if (testing.value || busy.value || a == null) return;
    final was = savedAuto;
    if (!await _saveAuto()) return;
    testing.value = true;
    _set(() => testResult = null);
    var ok = false;
    String text;
    try {
      final r = await state.agents.change((x) => x.testWake(a.name));
      ok = r.ok;
      text = r.message;
    } on AgentsApiException catch (e) {
      text = e.message;
    }
    if (!ok && !was) {
      try {
        await state.agents.change((x) => x.setWake(a.name, false));
        savedAuto = false;
      } on AgentsApiException {
        // Still on at the server: savedAuto stays true so Next stays honest.
      }
    }
    if (_disposed) return;
    testing.value = false;
    _set(() => testResult = text);
  }

  /// The dialog was dismissed: stop polling and ignore late answers. The
  /// controllers are not disposed here: the dialog's exit animation still
  /// draws them, and nothing else holds them.
  void close() {
    _disposed = true;
    _timer?.cancel();
  }
}

/// Add agent: the guided Connect flow. [pollEvery] is for tests.
Future<void> showAddAgentDialog(
  BuildContext context,
  AppState state, {
  Duration? pollEvery,
}) {
  final flow = ConnectFlow(state, pollEvery: pollEvery);
  final t = tokensOf(context);
  return showAppDialog<void>(
    context,
    title: 'Connect an agent',
    width: t.sizes.dialogXl,
    busy: flow.busy,
    content: ListenableBuilder(
      listenable: Listenable.merge([flow, state.agents]),
      builder: (ctx, _) => _FlowBody(flow),
    ),
    actions: [
      ListenableBuilder(
        listenable: flow,
        builder: (ctx, _) => flow.step == 2
            ? FButton(
                key: const Key('connect-back'),
                variant: FButtonVariant.outline,
                mainAxisSize: MainAxisSize.min,
                onPress: flow.back,
                child: const Text('Back'),
              )
            : const SizedBox.shrink(),
      ),
      ListenableBuilder(
        listenable: flow,
        builder: (ctx, _) => switch (flow.step) {
          0 => ActionButton(
            'Create agent',
            key: const Key('agent-create'),
            onPress: (_) => flow.create(),
          ),
          3 => ActionButton(
            'Done',
            key: const Key('connect-done'),
            onPress: (c) => Navigator.of(c).pop(),
          ),
          _ => ActionButton(
            'Next',
            key: const Key('connect-next'),
            onPress: (_) => flow.next(),
          ),
        },
      ),
    ],
  ).whenComplete(flow.close);
}

class _FlowBody extends StatelessWidget {
  const _FlowBody(this.flow);
  final ConnectFlow flow;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.sectionGap,
      children: [
        Text(
          'Step ${flow.step + 1} of ${_stepTitles.length}: '
          '${_stepTitles[flow.step]}',
          key: const Key('connect-step'),
          style: t.type.labelStyle.copyWith(color: t.muted),
        ),
        switch (flow.step) {
          0 => _NameStep(flow),
          1 => _HarnessStep(flow),
          2 => _WakeStep(flow),
          _ => _DoneStep(flow),
        },
        if (flow.error != null && flow.step != 0)
          Text(
            flow.error!,
            key: const Key('agent-error'),
            style: t.type.bodyStyle.copyWith(color: t.error),
          ),
      ],
    );
  }
}

class _NameStep extends StatelessWidget {
  const _NameStep(this.flow);
  final ConnectFlow flow;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final id = flow.cleaned;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.sectionGap,
      children: [
        field(
          key: const Key('agent-name'),
          controller: flow.name,
          autofocus: true,
          label: 'Name',
          hint: 'claude-code',
          error: flow.error,
          onChange: (_) => flow.edit(() {}),
          onSubmit: (_) => flow.create(),
        ),
        if (id != null)
          Text(
            'It will appear on the board as "$id".',
            key: const Key('connect-id'),
            style: t.type.bodyStyle.copyWith(color: t.muted),
          ),
        AgentRolePicker(
          value: flow.role,
          onChanged: (r) => flow.edit(() => flow.role = r),
        ),
      ],
    );
  }
}

class _HarnessStep extends StatelessWidget {
  const _HarnessStep(this.flow);
  final ConnectFlow flow;

  static const _what = {
    Harness.maus: 'A bot in Maus.',
    Harness.claudeCode: 'Claude Code in a terminal.',
    Harness.other: 'Any other app that supports MCP.',
  };

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final g = flow.grant!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.cardGap,
      children: [
        Text(
          'Copy these now. The token is shown only once; rotate it later if '
          'it is lost.',
          key: const Key('connect-warning'),
          style: t.type.bodyStyle.copyWith(color: t.warning),
        ),
        MeaningPicker<Harness>(
          value: flow.harness,
          onChanged: (h) => flow.edit(() => flow.harness = h),
          pickKey: 'connect-harness',
          meaningKey: 'connect-harness-meaning',
          choices: [
            for (final h in Harness.values)
              Meaning(h, h.label, '${h.label}: ${_what[h]}', h.name),
          ],
        ),
        Segmented<Where>(
          key: const Key('connect-where'),
          fullWidth: true,
          value: flow.where,
          onChanged: (w) => flow.edit(() => flow.where = w),
          segments: [
            for (final w in Where.values) Segment(w, w.label, w.name),
          ],
        ),
        Text(
          flow.where == Where.sameMachine
              ? 'The agent app runs on the same machine as this server '
                    '(for example Maus here): use the local address.'
              : 'The agent runs on another device on your tailnet: use the '
                    'tailnet address. It is plain http inside the tailnet.',
          key: const Key('connect-where-note'),
          style: t.type.bodyStyle,
        ),
        Text(
          harnessSteps(flow.harness, g.name),
          key: const Key('connect-steps'),
          style: t.type.bodyStyle,
        ),
        CopyBlock(label: 'TOKEN', text: g.token, id: 'token'),
        for (final s in harnessSnippets(flow.harness, flow.url, g.token))
          CopyBlock(label: s.label, text: s.text, id: s.id),
      ],
    );
  }
}

class _WakeStep extends StatelessWidget {
  const _WakeStep(this.flow);
  final ConnectFlow flow;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.sectionGap,
      children: [
        MeaningPicker<Wake>(
          value: flow.wake,
          onChanged: flow.pickWake,
          pickKey: 'connect-wake',
          meaningKey: 'connect-wake-meaning',
          choices: [
            if (flow.autoAvailable)
              Meaning(
                Wake.auto,
                'Wake automatically',
                'Wake automatically: the server starts your agent for you '
                    'when work arrives. Nothing to set up.'
                    '${flow.harness == Harness.maus ? ' Recommended for Maus.' : ''}',
                'auto',
              ),
            const Meaning(
              Wake.poll,
              'Poll',
              'Poll: an agent that keeps running asks the server for new '
                  'work in a loop, with the inbox action "wait". Nothing to '
                  'open or expose. Apps that are only started on demand '
                  '(such as Maus) need automatic wake or a webhook instead.',
              'poll',
            ),
            const Meaning(
              Wake.webhook,
              'Webhook',
              'Webhook: the server posts an event to an address you give when '
                  'the agent is assigned, mentioned or sent an inbox item. '
                  'The server must be able to reach that address.',
              'webhook',
            ),
            const Meaning(
              Wake.none,
              'None',
              'None: the agent only acts when you start it.',
              'none',
            ),
          ],
        ),
        if (flow.wake == Wake.auto) _AutoPanel(flow),
        if (flow.wake == Wake.webhook) _WebhookPanel(flow),
      ],
    );
  }
}

class _AutoPanel extends StatelessWidget {
  const _AutoPanel(this.flow);
  final ConnectFlow flow;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final result = flow.testResult;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.cardGap,
      children: [
        Text(
          'The server starts your agent for you when work arrives. Nothing '
          'to set up.',
          key: const Key('connect-auto-note'),
          style: t.type.bodyStyle,
        ),
        Row(
          children: [
            ListenableBuilder(
              listenable: flow.testing,
              builder: (ctx, _) => FButton(
                key: const Key('connect-wake-test'),
                variant: FButtonVariant.outline,
                mainAxisSize: MainAxisSize.min,
                onPress: flow.testing.value ? null : flow.sendWakeTest,
                child: Text(flow.testing.value ? 'Sending…' : 'Send test'),
              ),
            ),
          ],
        ),
        if (result != null)
          Text(
            result,
            key: const Key('agent-wake-test-result'),
            style: t.type.bodyStyle.copyWith(
              color: result.startsWith('The server ran') ? t.fg : t.error,
            ),
          ),
      ],
    );
  }
}

class _WebhookPanel extends StatelessWidget {
  const _WebhookPanel(this.flow);
  final ConnectFlow flow;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final saved = flow.savedWebhook;
    final secret = flow.webhookSecret;
    final result = flow.testResult;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.cardGap,
      children: [
        field(
          key: const Key('agent-webhook-url'),
          controller: flow.webhookUrl,
          label: 'URL',
          hint: 'https://example.com/hooks/davdart',
          onChange: (_) => flow.edit(() {}),
          onSubmit: (_) => flow.saveWebhook(),
        ),
        Row(
          spacing: t.space.inlineGap,
          children: [
            FButton(
              key: const Key('connect-webhook-save'),
              mainAxisSize: MainAxisSize.min,
              onPress: flow.saveWebhook,
              child: const Text('Save webhook'),
            ),
            ListenableBuilder(
              listenable: flow.testing,
              builder: (ctx, _) => FButton(
                key: const Key('connect-webhook-test'),
                variant: FButtonVariant.outline,
                mainAxisSize: MainAxisSize.min,
                onPress:
                    saved != null &&
                        saved == flow.webhookUrl.text.trim() &&
                        !flow.testing.value
                    ? flow.sendTest
                    : null,
                child: Text(flow.testing.value ? 'Sending…' : 'Send test'),
              ),
            ),
          ],
        ),
        if (secret != null) ...[
          Text(
            'Deliveries are signed with this secret. Copy it now: it is '
            'shown only once.',
            key: const Key('webhook-secret-warning'),
            style: t.type.bodyStyle.copyWith(color: t.warning),
          ),
          CopyBlock(label: 'SECRET', text: secret, id: 'secret'),
        ],
        if (result != null)
          Text(
            result,
            key: const Key('agent-webhook-test-result'),
            style: t.type.bodyStyle.copyWith(
              color: result.startsWith('Delivered') ? t.fg : t.error,
            ),
          ),
      ],
    );
  }
}

class _DoneStep extends StatelessWidget {
  const _DoneStep(this.flow);
  final ConnectFlow flow;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final seen = flow.agent?.lastSeen;
    final wake = switch (flow.wake) {
      Wake.auto => 'Automatic (the server starts the agent for you)',
      Wake.poll => 'Poll (the agent loops on the inbox action "wait")',
      Wake.webhook => flow.savedWebhook ?? 'Webhook',
      Wake.none => 'None',
    };
    Widget row(String k, String v, String id) => Text.rich(
      key: Key('connect-summary-$id'),
      TextSpan(
        children: [
          TextSpan(
            text: '$k  ',
            style: t.type.bodyStyle.copyWith(color: t.muted),
          ),
          TextSpan(text: v),
        ],
      ),
      style: t.type.bodyStyle,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.cardGap,
      children: [
        row('Name', flow.grant!.name, 'name'),
        row('Role', flow.role.label, 'role'),
        row('App', flow.harness.label, 'harness'),
        row('Wake-up', wake, 'wake'),
        Row(
          spacing: t.space.inlineGap,
          children: [
            Icon(
              seen == null ? FLucideIcons.loader : FLucideIcons.circleCheck,
              size: t.icons.md,
              color: seen == null ? t.muted : t.fg,
            ),
            Expanded(
              child: Text(
                seen == null
                    ? 'Waiting for first call…'
                    : 'Connected · last seen '
                          '${relativeAgo(seen, DateTime.now())}',
                key: const Key('connect-status'),
                style: t.type.bodyStyle,
              ),
            ),
          ],
        ),
        Text(
          'You can close this at any time. Change the role or wake-up later '
          'from the agent in Settings > Agents.',
          style: t.type.bodyStyle.copyWith(color: t.muted),
        ),
      ],
    );
  }
}
