import 'dart:async';

import 'package:davdart/davdart.dart' show validAssignee;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../data/agents_api.dart';
import '../state/agent_snippets.dart';
import 'segmented.dart';
import '../state/app_state.dart';
import 'agent_dialogs.dart';
import '../state/event_rules.dart' show relativeTime;
import 'parts.dart';
import 'theme.dart';
import 'space_access.dart';
import 'wake_choice.dart';

/// How often the open dialog asks the server whether the agent has called:
/// 4 seconds (a quarter of a minute; polling, not motion).
final connectPollEvery = const Duration(minutes: 1) ~/ 15;

const _stepTitles = ['Name and role', 'Connect it', 'Wake-up', 'Done'];

/// The state of one run of the Connect flow. Steps: 0 name and role (the
/// agent is created when it ends), 1 harness and paste-in text, 2 wake-up,
/// 3 summary with the connection status.
class ConnectFlow extends ChangeNotifier {
  ConnectFlow(this.state, {Duration? pollEvery})
    : pollEvery = pollEvery ?? connectPollEvery {
    _session = WakeSession(
      state: state,
      name: '',
      busy: busy,
      changed: () => _set(() {}),
      setError: (m) => _set(() => error = m),
    );
    access = SpaceAccess.forNewAgent(state)..addListener(_onAccess);
  }

  final AppState state;
  final Duration pollEvery;

  /// Which Spaces the new agent may use (step 1, Access).
  late final SpaceAccess access;
  void _onAccess() => _set(() => error = null);

  final name = TextEditingController();
  final busy = ValueNotifier(false);

  int step = 0;
  AgentRole role = AgentRole.contributor;
  Harness harness = Harness.claudeCode;
  Where where = Where.sameMachine;
  AgentGrant? grant;
  String? error;

  /// The wake-up choice of step 3, created with the agent (its name is known
  /// only then).
  WakeSession get wakeSession => _session;
  late WakeSession _session;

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
      final g = await state.agents.change((a) => a.create(n!, role, spaces: access.spaces));
      grant = g;
      final old = _session;
      _session = WakeSession(
        state: state,
        name: g.name,
        busy: busy,
        changed: () => _set(() {}),
        setError: (m) => _set(() => error = m),
        wake: old.wake,
      );
      old.close();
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
    final w = _session;
    if (step == 1) {
      // The recommended wake-up for Maus, when the server can do it.
      if (w.autoAvailable && harness == Harness.maus && !w.touched) {
        w.wake = Wake.auto;
      } else if (w.wake == Wake.auto && !w.autoAvailable) {
        w.wake = Wake.poll;
      }
    }
    if (step == 2 && !await w.apply()) return;
    _set(() {
      error = null;
      step++;
    });
  }

  void back() => _set(() {
    error = null;
    step--;
  });

  /// The dialog was dismissed: stop polling and ignore late answers. The
  /// controllers are not disposed here: the dialog's exit animation still
  /// draws them, and nothing else holds them.
  void close() {
    _disposed = true;
    access.removeListener(_onAccess);
    _session.close();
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
        SpaceAccessPicker(
          access: flow.access,
          choices: spaceChoices(flow.state),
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
  Widget build(BuildContext context) => WakeChoice(
    session: flow.wakeSession,
    recommendAuto: flow.harness == Harness.maus,
  );
}

class _DoneStep extends StatelessWidget {
  const _DoneStep(this.flow);
  final ConnectFlow flow;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final seen = flow.agent?.lastSeen;
    final w = flow.wakeSession;
    final wake = switch (w.wake) {
      Wake.auto => 'Automatic (the server starts the agent for you)',
      Wake.poll => 'Poll (the agent loops on the inbox action "wait")',
      Wake.webhook => w.savedWebhook ?? 'Webhook',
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
        row(
          'Access',
          flow.agent?.scopeLabel ??
              (flow.access.all
                  ? 'All Spaces'
                  : '${flow.access.hrefs.length} Spaces'),
          'access',
        ),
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
                          '${relativeTime(seen, DateTime.now())}',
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
