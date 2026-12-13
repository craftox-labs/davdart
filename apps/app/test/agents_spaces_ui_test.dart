import 'dart:async' show unawaited;

import 'package:davdart_app/data/agents_api.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/agents_dialog.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'agents_fake.dart';
import 'catalog_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

const _work = '/tm/work/';
const _home = '/tm/home/';

/// A catalog with two Spaces on the server (Work is open) and one that only
/// lives on this device.
Future<AppState> _pump(WidgetTester t, FakeAgentsApi api) async {
  t.view.physicalSize = const Size(1280, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final storage = MemoryStorage();
  storage.write(
    'davdart.spaces.v1',
    '[{"id":"w","name":"Work","collection":"tm/work/"},'
        '{"id":"h","name":"Home","collection":"tm/home/"},'
        '{"id":"l","name":"Local only"}]',
  );
  final c = catalogWithPlanning(storage);
  c.current = 'w';
  final s = AppState(
    c.sourceFor(c.current!),
    prefs: storage,
    catalog: c,
    agentsApi: api,
  );
  await t.pumpWidget(DavdartApp(state: s));
  await t.pumpAndSettle();
  return s;
}

Future<void> _open(WidgetTester t, AppState s) async {
  unawaited(showAgentsDialog(t.element(find.byType(Navigator).first), s));
  await t.pumpAndSettle();
}

Future<void> _edit(WidgetTester t, String name) async {
  await t.tap(_k('agent-more-$name'));
  await t.pumpAndSettle();
  await t.tap(_k('agent-menu-edit-$name'));
  await t.pumpAndSettle();
}

Agent _agent(String n, [List<String>? spaces]) =>
    Agent(name: n, role: AgentRole.reader, spaces: spaces);

void main() {
  testWidgets('rows say what the agent can see', (t) async {
    final api = FakeAgentsApi([
      _agent('every'),
      _agent('two', [_work, _home]),
      _agent('one', [_work]),
      _agent('none', []),
    ]);
    final s = await _pump(t, api);
    await _open(t, s);
    String meta(String n) => t.widget<Text>(_k('agent-meta-$n')).data!;
    expect(meta('every'), contains('All Spaces'));
    expect(meta('two'), contains('2 Spaces'));
    expect(meta('one'), contains('1 Space'));
    expect(meta('none'), contains('No Spaces'));
  });

  bool ticked(WidgetTester t, String k) => t.widget<FCheckbox>(_k(k)).value;

  /// After a create: walk to the end of the flow and close it (it polls).
  Future<void> finish(WidgetTester t) async {
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    await t.tap(_k('connect-done'));
    await t.pumpAndSettle();
  }

  Future<void> openAdd(WidgetTester t, AppState s) async {
    await _open(t, s);
    await t.tap(_k('agents-add'));
    await t.pumpAndSettle();
  }

  testWidgets('Add: only the open Space is ticked; device-only Spaces are '
      'not offered', (t) async {
    final s = await _pump(t, FakeAgentsApi());
    await openAdd(t, s);
    expect(
      t.widget<Text>(_k('agent-spaces-note')).data,
      'This agent can only see the Spaces you tick.',
    );
    expect(ticked(t, 'agent-spaces-all'), isFalse);
    expect(ticked(t, 'agent-space-$_work'), isTrue);
    expect(ticked(t, 'agent-space-$_home'), isFalse);
    expect(find.text('Work'), findsWidgets);
    expect(find.text('Local only'), findsNothing);
  });

  testWidgets('Add: ticked Spaces are sent with the create', (t) async {
    final api = FakeAgentsApi();
    final s = await _pump(t, api);
    await openAdd(t, s);
    await t.enterText(_k('agent-name'), 'bot');
    await t.tap(_k('agent-space-$_home'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-create'));
    await t.pumpAndSettle();
    expect(api.calls, contains('create bot contributor spaces=$_home,$_work'));
    expect(api.agents.single.spaces, [_home, _work]);
    await finish(t);
  });

  testWidgets('Add: All Spaces hides the list and sends no list', (t) async {
    final api = FakeAgentsApi();
    final s = await _pump(t, api);
    await openAdd(t, s);
    await t.tap(_k('agent-spaces-all'));
    await t.pumpAndSettle();
    expect(_k('agent-space-$_work'), findsNothing);
    expect(
      t.widget<Text>(_k('agent-spaces-note')).data,
      contains('every Space'),
    );
    await t.enterText(_k('agent-name'), 'bot');
    await t.tap(_k('agent-create'));
    await t.pumpAndSettle();
    expect(api.calls, contains('create bot contributor'));
    expect(api.agents.single.spaces, isNull);
    await finish(t);
  });

  testWidgets('Add: nothing ticked warns and creates an agent with no Spaces', (
    t,
  ) async {
    final api = FakeAgentsApi();
    final s = await _pump(t, api);
    await openAdd(t, s);
    expect(_k('agent-spaces-empty'), findsNothing);
    await t.tap(_k('agent-space-$_work'));
    await t.pumpAndSettle();
    expect(_k('agent-spaces-empty'), findsOneWidget);
    await t.enterText(_k('agent-name'), 'bot');
    await t.tap(_k('agent-create'));
    await t.pumpAndSettle();
    expect(api.agents.single.spaces, isEmpty);
    expect(api.calls, contains('create bot contributor spaces='));
    await finish(t);
  });

  group('Edit dialog access', () {
    testWidgets('is prefilled from the agent', (t) async {
      final s = await _pump(
        t,
        FakeAgentsApi([
          _agent('bot', [_home]),
        ]),
      );
      await _open(t, s);
      await _edit(t, 'bot');
      expect(ticked(t, 'agent-spaces-all'), isFalse);
      expect(ticked(t, 'agent-space-$_home'), isTrue);
      expect(ticked(t, 'agent-space-$_work'), isFalse);
    });

    testWidgets('a legacy agent shows All Spaces', (t) async {
      final s = await _pump(t, FakeAgentsApi([_agent('bot')]));
      await _open(t, s);
      await _edit(t, 'bot');
      expect(ticked(t, 'agent-spaces-all'), isTrue);
      expect(_k('agent-space-$_work'), findsNothing);
    });

    testWidgets('ticking another Space saves the new list', (t) async {
      final api = FakeAgentsApi([
        _agent('bot', [_home]),
      ]);
      final s = await _pump(t, api);
      await _open(t, s);
      await _edit(t, 'bot');
      await t.tap(_k('agent-space-$_work'));
      await t.pumpAndSettle();
      await t.tap(_k('agent-edit-save'));
      await t.pumpAndSettle();
      expect(api.calls, contains('spaces bot $_home,$_work'));
      expect(api.agents.single.spaces, [_home, _work]);
      expect(_k('agent-edit-save'), findsNothing, reason: 'dialog closed');
      expect(t.widget<Text>(_k('agent-meta-bot')).data, contains('2 Spaces'));
    });

    testWidgets('switching to All Spaces saves null', (t) async {
      final api = FakeAgentsApi([
        _agent('bot', [_home]),
      ]);
      final s = await _pump(t, api);
      await _open(t, s);
      await _edit(t, 'bot');
      await t.tap(_k('agent-spaces-all'));
      await t.pumpAndSettle();
      await t.tap(_k('agent-edit-save'));
      await t.pumpAndSettle();
      expect(api.calls, contains('spaces bot all'));
      expect(api.agents.single.spaces, isNull);
    });

    testWidgets('no change, no spaces call; unknown Spaces are kept', (
      t,
    ) async {
      final api = FakeAgentsApi([
        _agent('bot', ['/tm/elsewhere/']),
      ]);
      final s = await _pump(t, api);
      await _open(t, s);
      await _edit(t, 'bot');
      expect(ticked(t, 'agent-space-/tm/elsewhere/'), isTrue);
      await t.tap(_k('agent-edit-save'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('spaces')), isEmpty);
      expect(api.agents.single.spaces, ['/tm/elsewhere/']);
    });

    testWidgets('an error stays in the dialog and a second Save goes through', (
      t,
    ) async {
      final api = FakeAgentsApi([
        _agent('bot', [_home]),
      ]);
      final s = await _pump(t, api);
      await _open(t, s);
      await _edit(t, 'bot');
      await t.tap(_k('agent-space-$_work'));
      await t.pumpAndSettle();
      // the next call is the save; the earlier list refresh already ran
      api.failNext = AgentsApiException('unknown Space "/tm/work/"');
      await t.tap(_k('agent-edit-save'));
      await t.pumpAndSettle();
      expect(find.textContaining('unknown Space'), findsOneWidget);
      expect(_k('agent-edit-save'), findsOneWidget);
      await t.tap(_k('agent-edit-save'));
      await t.pumpAndSettle();
      expect(api.agents.single.spaces, [_home, _work]);
    });

    testWidgets('a re-save after a failed wake uses the last saved Spaces', (
      t,
    ) async {
      final api = FakeAgentsApi([
        _agent('bot', [_home]),
      ]);
      final s = await _pump(t, api);
      await _open(t, s);
      await _edit(t, 'bot');
      await t.tap(_k('agent-space-$_work'));
      await t.pumpAndSettle();
      // a webhook with no saved address makes the wake step fail
      await t.tap(_k('connect-wake-webhook'));
      await t.pumpAndSettle();
      await t.tap(_k('agent-edit-save'));
      await t.pumpAndSettle();
      expect(api.agents.single.spaces, [_home, _work]);
      expect(_k('agent-edit-save'), findsOneWidget, reason: 'wake failed');
      // revert to the original list: it differs from what the server holds
      await t.tap(_k('agent-space-$_work'));
      await t.pumpAndSettle();
      await t.tap(_k('agent-edit-save'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c.startsWith('spaces')).toList(), [
        'spaces bot $_home,$_work',
        'spaces bot $_home',
      ]);
      expect(api.agents.single.spaces, [_home]);
    });
  });
}
