import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../data/agents_api.dart';
import '../state/app_state.dart';
import 'agent_dialogs.dart';
import 'parts.dart';
import 'theme.dart';

/// How the server gets the agent's attention.
enum Wake { auto, poll, webhook, none }

/// What an agent's saved state says its wake-up is (Poll when it has neither
/// automatic wake nor a webhook: the server cannot tell Poll from None).
Wake wakeOf(Agent a) => a.wakesAutomatically
    ? Wake.auto
    : a.hasWebhook
    ? Wake.webhook
    : Wake.poll;

/// The wake-up state of one agent while a dialog edits it, shared by the
/// Connect flow and the Edit dialog: the chosen [wake], what the server
/// already has ([savedAuto], [savedWebhook]), the once-shown secret and the
/// test result. Every server change goes through [apply], [saveWebhook] and
/// [sendWakeTest]; errors are handed to [setError], redraws to [changed].
class WakeSession {
  WakeSession({
    required this.state,
    required this.name,
    required this.busy,
    required this.changed,
    required this.setError,
    this.wake = Wake.poll,
    this.savedAuto = false,
    this.savedWebhook,
  }) {
    webhookUrl.text = savedWebhook ?? '';
  }

  final AppState state;
  final String name;
  final ValueNotifier<bool> busy;
  final VoidCallback changed;
  final void Function(String?) setError;

  final webhookUrl = TextEditingController();
  final testing = ValueNotifier(false);

  Wake wake;

  /// Whether the server has the agent on automatic wake.
  bool savedAuto;

  /// The webhook address the server has, and its once-shown secret.
  String? savedWebhook;
  String? webhookSecret;
  String? testResult;

  bool touched = false;
  bool _disposed = false;

  /// Whether the server offers automatic wake.
  bool get autoAvailable => state.agents.wakeExec;

  Agent? get agent {
    for (final a in state.agents.agents) {
      if (a.name == name) return a;
    }
    return null;
  }

  void close() => _disposed = true;

  /// The user picked a wake-up themselves.
  void pick(Wake w) {
    wake = w;
    touched = true;
    setError(null);
    changed();
  }

  /// Turns automatic wake on at the server (once). False when it failed.
  Future<bool> saveAuto() async {
    if (savedAuto) return true;
    busy.value = true;
    try {
      await state.agents.change((a) => a.setWake(name, true));
      if (_disposed) return false;
      savedAuto = true;
      savedWebhook = null; // automatic wake replaces a webhook
      return true;
    } on AgentsApiException catch (e) {
      setError(e.message);
      return false;
    } finally {
      if (!_disposed) busy.value = false;
    }
  }

  /// Send test for automatic wake. The server only tests an agent that has it
  /// on, so it is turned on first; when the test does not succeed it is turned
  /// off again (unless it was already saved), so a failed test never leaves
  /// automatic wake enabled behind the user's back.
  Future<void> sendWakeTest() async {
    if (testing.value || busy.value) return;
    final was = savedAuto;
    if (!await saveAuto()) return;
    testing.value = true;
    testResult = null;
    changed();
    var ok = false;
    String text;
    try {
      final r = await state.agents.change((x) => x.testWake(name));
      ok = r.ok;
      text = r.message;
    } on AgentsApiException catch (e) {
      text = e.message;
    }
    if (!ok && !was) {
      try {
        await state.agents.change((x) => x.setWake(name, false));
        savedAuto = false;
      } on AgentsApiException {
        // Still on at the server: savedAuto stays true so the state is honest.
      }
    }
    if (_disposed) return;
    testing.value = false;
    testResult = text;
    changed();
  }

  /// Saves the webhook address now (the secret is shown once).
  Future<void> saveWebhook() async {
    if (busy.value) return;
    final u = webhookUrl.text.trim();
    if (!isWebhookUrl(u)) {
      setError('Enter a full http or https address');
      return;
    }
    busy.value = true;
    try {
      final r = await state.agents.change((a) => a.setWebhook(name, u));
      if (_disposed) return;
      savedAuto = false; // a webhook replaces automatic wake
      savedWebhook = u;
      webhookSecret = r.webhookSecret ?? webhookSecret;
      testResult = null;
      setError(null);
      changed();
    } on AgentsApiException catch (e) {
      setError(e.message);
    } finally {
      if (!_disposed) busy.value = false;
    }
  }

  Future<void> sendWebhookTest() async {
    if (testing.value || savedWebhook == null) return;
    testing.value = true;
    testResult = null;
    changed();
    final text = await _webhookTest();
    // The dialog may have been closed while the test ran.
    if (_disposed) return;
    testing.value = false;
    testResult = text;
    changed();
  }

  Future<String> _webhookTest() async {
    try {
      return (await state.agents.change((a) => a.testWebhook(name))).message;
    } on AgentsApiException catch (e) {
      return e.message;
    }
  }

  /// Makes the server match the choice: automatic wake is turned on, a webhook
  /// must already be saved at the address shown, and Poll or None removes
  /// whatever was saved before. False (with the error set) when it could not.
  Future<bool> apply() async {
    if (wake == Wake.auto) {
      if (!await saveAuto()) return false;
      webhookSecret = null;
      return true;
    }
    if (savedAuto) {
      busy.value = true;
      try {
        await state.agents.change((a) => a.setWake(name, false));
        if (_disposed) return false;
        savedAuto = false;
        testResult = null;
      } on AgentsApiException catch (e) {
        setError(e.message);
        return false;
      } finally {
        if (!_disposed) busy.value = false;
      }
    }
    if (wake == Wake.webhook) {
      if (savedWebhook == null || savedWebhook != webhookUrl.text.trim()) {
        setError('Save the webhook first, or choose another option.');
        return false;
      }
    } else if (savedWebhook != null) {
      busy.value = true;
      try {
        await state.agents.change((a) => a.setWebhook(name, null));
        if (_disposed) return false;
        savedWebhook = null;
        webhookSecret = null;
        testResult = null;
      } on AgentsApiException catch (e) {
        setError(e.message);
        return false;
      } finally {
        if (!_disposed) busy.value = false;
      }
    }
    return true;
  }
}

/// The wake-up choice and the panel of the chosen option, one definition for
/// the Connect flow and the Edit dialog. [recommendAuto] adds the Maus note.
class WakeChoice extends StatelessWidget {
  const WakeChoice({
    super.key,
    required this.session,
    this.recommendAuto = false,
  });
  final WakeSession session;
  final bool recommendAuto;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.sectionGap,
      children: [
        MeaningPicker<Wake>(
          value: session.wake,
          onChanged: session.pick,
          pickKey: 'connect-wake',
          meaningKey: 'connect-wake-meaning',
          choices: [
            if (session.autoAvailable)
              Meaning(
                Wake.auto,
                'Wake automatically',
                'Wake automatically: the server starts your agent for you '
                    'when work arrives. Nothing to set up.'
                    '${recommendAuto ? ' Recommended for Maus.' : ''}',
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
        if (session.wake == Wake.auto) AutoWakePanel(session),
        if (session.wake == Wake.webhook) WebhookPanel(session),
      ],
    );
  }
}

class AutoWakePanel extends StatelessWidget {
  const AutoWakePanel(this.session, {super.key});
  final WakeSession session;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final result = session.testResult;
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
              listenable: session.testing,
              builder: (ctx, _) => FButton(
                key: const Key('connect-wake-test'),
                variant: FButtonVariant.outline,
                mainAxisSize: MainAxisSize.min,
                onPress: session.testing.value ? null : session.sendWakeTest,
                child: Text(session.testing.value ? 'Sending…' : 'Send test'),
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

class WebhookPanel extends StatelessWidget {
  const WebhookPanel(this.session, {super.key});
  final WakeSession session;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final saved = session.savedWebhook;
    final secret = session.webhookSecret;
    final result = session.testResult;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: t.space.cardGap,
      children: [
        field(
          key: const Key('agent-webhook-url'),
          controller: session.webhookUrl,
          label: 'URL',
          hint: 'https://example.com/hooks/davdart',
          onChange: (_) {
            session.setError(null);
            session.changed();
          },
          onSubmit: (_) => session.saveWebhook(),
        ),
        Row(
          spacing: t.space.inlineGap,
          children: [
            FButton(
              key: const Key('connect-webhook-save'),
              mainAxisSize: MainAxisSize.min,
              onPress: session.saveWebhook,
              child: const Text('Save webhook'),
            ),
            ListenableBuilder(
              listenable: session.testing,
              builder: (ctx, _) => FButton(
                key: const Key('connect-webhook-test'),
                variant: FButtonVariant.outline,
                mainAxisSize: MainAxisSize.min,
                onPress:
                    saved != null &&
                        saved == session.webhookUrl.text.trim() &&
                        !session.testing.value
                    ? session.sendWebhookTest
                    : null,
                child: Text(session.testing.value ? 'Sending…' : 'Send test'),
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
