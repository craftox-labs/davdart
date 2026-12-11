import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/widgets.dart';

import '../data/agents_api.dart';
import '../state/app_state.dart';
import 'agent_dialogs.dart';
import 'parts.dart';
import 'space_access.dart';
import 'theme.dart';
import 'wake_choice.dart';

/// The state of one Edit dialog: the role, the Spaces and the wake-up of an existing
/// agent, saved together by [save].
class AgentEditFlow extends ChangeNotifier {
  AgentEditFlow(this.state, this.agent)
    : role = agent.role,
      _savedRole = agent.role,
      _savedSpaces = agent.spaces == null ? null : [...agent.spaces!],
      access = SpaceAccess.of(agent) {
    access.addListener(() {
      error = null;
      _redraw();
    });
    session = WakeSession(
      state: state,
      name: agent.name,
      busy: busy,
      changed: _redraw,
      setError: (m) {
        error = m;
        _redraw();
      },
      wake: wakeOf(agent),
      savedAuto: agent.wakesAutomatically,
      savedWebhook: agent.webhookUrl,
    );
  }

  final AppState state;
  final Agent agent;
  final busy = ValueNotifier(false);
  late final WakeSession session;

  /// The Spaces the agent may use.
  final SpaceAccess access;

  /// What the server holds for the Spaces (null: all), updated after each
  /// successful save so a later Save compares against it.
  List<String>? _savedSpaces;

  AgentRole role;
  AgentRole _savedRole;
  String? error;
  bool _disposed = false;

  void _redraw() {
    if (!_disposed) notifyListeners();
  }

  void pickRole(AgentRole r) {
    role = r;
    error = null;
    _redraw();
  }

  /// Applies the role, then the wake-up, through the same API calls the rest
  /// of the app uses. True when everything is saved (the dialog may close);
  /// otherwise [error] says what failed and what was saved stays saved.
  Future<bool> save() async {
    if (busy.value) return false;
    error = null;
    if (role != _savedRole) {
      busy.value = true;
      try {
        await state.agents.change((a) => a.setRole(agent.name, role));
        _savedRole = role;
      } on AgentsApiException catch (e) {
        error = e.message;
        _redraw();
        return false;
      } finally {
        if (!_disposed) busy.value = false;
      }
    }
    if (!_sameSpaces(access.spaces, _savedSpaces)) {
      busy.value = true;
      try {
        final sp = access.spaces;
        await state.agents.change((a) => a.setSpaces(agent.name, sp));
        _savedSpaces = sp;
      } on AgentsApiException catch (e) {
        error = e.message;
        _redraw();
        return false;
      } finally {
        if (!_disposed) busy.value = false;
      }
    }
    final ok = await session.apply();
    _redraw();
    return ok;
  }

  static bool _sameSpaces(List<String>? a, List<String>? b) =>
      a == null || b == null ? a == b : setEquals(a.toSet(), b.toSet());

  void close() {
    _disposed = true;
    session.close();
  }
}

/// Edit: one dialog for an agent's settings, the role and the wake-up, with
/// one Save.
Future<void> showEditAgentDialog(
  BuildContext context,
  AppState state,
  Agent agent,
) {
  final flow = AgentEditFlow(state, agent);
  return showAppDialog<void>(
    context,
    title: 'Edit ${agent.name}',
    width: tokensOf(context).sizes.dialogWide,
    busy: flow.busy,
    content: ListenableBuilder(
      listenable: Listenable.merge([flow, state.agents]),
      builder: (ctx, _) {
        final t = tokensOf(ctx);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: t.space.sectionGap,
          children: [
            AgentRolePicker(value: flow.role, onChanged: flow.pickRole),
            SpaceAccessPicker(
              access: flow.access,
              choices: spaceChoices(state),
            ),
            WakeChoice(session: flow.session),
            if (flow.error != null)
              Text(
                flow.error!,
                key: const Key('agent-error'),
                style: t.type.bodyStyle.copyWith(color: t.error),
              ),
          ],
        );
      },
    ),
    actions: [
      ActionButton(
        'Save',
        key: const Key('agent-edit-save'),
        onPress: (ctx) async {
          if (await flow.save() && ctx.mounted) Navigator.of(ctx).pop();
        },
      ),
    ],
  ).whenComplete(flow.close);
}
