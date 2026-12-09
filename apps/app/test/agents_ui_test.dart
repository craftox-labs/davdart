import 'dart:async' show Completer, unawaited;

import 'package:davdart_app/data/agents_api.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/agents_roster.dart';
import 'package:davdart_app/state/app_action.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/agents_dialog.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:davdart_app/ui/app_actions.dart';
import 'package:davdart_app/ui/connect_flow.dart';
import 'package:davdart_app/ui/property/assignee_property_picker.dart';
import 'package:davdart_app/ui/theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';

import 'agents_fake.dart';
import 'catalog_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

Agent _agent(String n, [AgentRole r = AgentRole.reader, String? hook]) => Agent(
  name: n,
  role: r,
  created: DateTime.now().subtract(const Duration(days: 3)),
  webhookUrl: hook,
  webhookHasSecret: hook != null,
);

Future<AppState> _pump(WidgetTester t, FakeAgentsApi api) async {
  t.view.physicalSize = const Size(1280, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final storage = MemoryStorage();
  final c = catalogWithPlanning(storage);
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

void main() {
  testWidgets('lists agents with role, age and webhook state', (t) async {
    final api = FakeAgentsApi([
      _agent('claude', AgentRole.lead, 'https://h.test/x'),
      _agent('bot'),
    ]);
    final s = await _pump(t, api);
    await _open(t, s);
    expect(_k('agent-row-claude'), findsOneWidget);
    expect(_k('agent-row-bot'), findsOneWidget);
    expect(
      find.descendant(of: _k('agent-role-claude'), matching: find.text('Lead')),
      findsOneWidget,
    );
    expect(t.widget<Text>(_k('agent-meta-claude')).data, contains('Webhook on'));
    expect(t.widget<Text>(_k('agent-meta-bot')).data, contains('No webhook'));
    expect(t.widget<Text>(_k('agent-meta-bot')).data, contains('Added 3d'));
  });

  testWidgets('a row shows when the agent was last seen, if known', (t) async {
    final api = FakeAgentsApi([
      Agent(
        name: 'uii',
        role: AgentRole.reader,
        lastSeen: DateTime.now().subtract(const Duration(minutes: 5)),
      ),
      _agent('bot'),
    ]);
    final s = await _pump(t, api);
    await _open(t, s);
    expect(t.widget<Text>(_k('agent-meta-uii')).data, contains('last seen 5m ago'));
    expect(t.widget<Text>(_k('agent-meta-bot')).data, isNot(contains('seen')));
  });

  testWidgets('empty roster says so', (t) async {
    final s = await _pump(t, FakeAgentsApi());
    await _open(t, s);
    expect(_k('agents-empty'), findsOneWidget);
  });

  testWidgets('an unavailable endpoint shows an explanation, no list', (t) async {
    final s = await _pump(t, FakeAgentsApi()..unavailable = true);
    await _open(t, s);
    expect(_k('agents-unavailable'), findsOneWidget);
    expect(s.agents.status, RosterStatus.unavailable);
    // Add agent does nothing here.
    await t.tap(_k('agents-add'));
    await t.pumpAndSettle();
    expect(_k('agent-name'), findsNothing);
  });

  testWidgets('a failed load shows the error and Retry reloads', (t) async {
    final api = FakeAgentsApi([_agent('bot')])
      ..failNext = AgentsApiException('The server login was refused.');
    final s = await _pump(t, api);
    await _open(t, s);
    expect(_k('agents-failed'), findsOneWidget);
    expect(find.text('The server login was refused.'), findsOneWidget);
    await t.tap(_k('agents-retry'));
    await t.pumpAndSettle();
    expect(_k('agent-row-bot'), findsOneWidget);
  });

  testWidgets('Add agent: name and role, harness, wake-up, done', (t) async {
    final api = FakeAgentsApi();
    final s = await _pump(t, api);
    await _open(t, s);
    await t.tap(_k('agents-add'));
    await t.pumpAndSettle();
    expect(t.widget<Text>(_k('connect-step')).data, startsWith('Step 1 of 4'));
    // Each role has its one-line meaning; the cleaned id is shown.
    for (final r in AgentRole.values) {
      expect(_k('agent-role-meaning-${r.wire}'), findsOneWidget);
    }
    await t.enterText(_k('agent-name'), '@Claude');
    await t.pumpAndSettle();
    expect(find.textContaining('"claude"'), findsOneWidget);
    await t.tap(_k('agent-role-pick-lead'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-create'));
    await t.pumpAndSettle();
    expect(api.calls, contains('create claude lead'));
    // Harness: Claude Code is the default; the token is shown once.
    expect(_k('connect-warning'), findsOneWidget);
    expect(t.widget<Text>(_k('copy-token')).data, 'tok-1');
    expect(
      t.widget<Text>(_k('copy-claude')).data,
      'claude mcp add --transport http davdart https://board.test/mcp '
      '--header "Authorization: Bearer tok-1"',
    );
    await t.tap(_k('connect-harness-other'));
    await t.pumpAndSettle();
    expect(t.widget<Text>(_k('copy-url')).data, 'https://board.test/mcp');
    expect(t.widget<Text>(_k('copy-header-name')).data, 'Authorization');
    expect(t.widget<Text>(_k('copy-header-value')).data, 'Bearer tok-1');
    // Same machine uses the local address when the server gave one.
    expect(_k('connect-where'), findsOneWidget);
    expect(t.widget<Text>(_k('copy-json')).data, contains('Bearer tok-1'));
    expect(find.textContaining('describe themselves'), findsOneWidget);
    await t.tap(_k('connect-harness-maus'));
    await t.pumpAndSettle();
    expect(find.textContaining('"claude" in the'), findsOneWidget);
    expect(_k('copy-claude'), findsNothing);
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    // Wake-up: poll by default, named after its branch.
    expect(find.textContaining('action "wait"'), findsOneWidget);
    expect(_k('agent-webhook-url'), findsNothing);
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    // Done: nothing has called yet.
    expect(t.widget<Text>(_k('connect-status')).data, contains('Waiting'));
    expect(find.textContaining('Poll'), findsWidgets);
    await t.tap(_k('connect-done'));
    await t.pumpAndSettle();
    expect(_k('agent-row-claude'), findsOneWidget);
    expect(s.agents.names, {'claude'});
  });

  testWidgets('Connect flow: webhook is saved, shows its secret, can be tested', (
    t,
  ) async {
    final api = FakeAgentsApi();
    final s = await _pump(t, api);
    await _open(t, s);
    await t.tap(_k('agents-add'));
    await t.pumpAndSettle();
    await t.enterText(_k('agent-name'), 'uii');
    await t.tap(_k('agent-create'));
    await t.pumpAndSettle();
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    await t.tap(_k('connect-wake-webhook'));
    await t.pumpAndSettle();
    // Next is refused until the webhook is saved.
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    expect(find.textContaining('Save the webhook first'), findsOneWidget);
    await t.enterText(_k('agent-webhook-url'), 'nope');
    await t.tap(_k('connect-webhook-save'));
    await t.pumpAndSettle();
    expect(find.textContaining('full http or https'), findsOneWidget);
    await t.enterText(_k('agent-webhook-url'), 'https://h.test/x');
    await t.tap(_k('connect-webhook-save'));
    await t.pumpAndSettle();
    expect(api.calls, contains('webhook uii https://h.test/x'));
    expect(t.widget<Text>(_k('copy-secret')).data, 'whsec-1');
    await t.tap(_k('connect-webhook-test'));
    await t.pumpAndSettle();
    expect(find.textContaining('Delivered'), findsOneWidget);
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    expect(
      t.widget<Text>(_k('connect-summary-wake')).textSpan!.toPlainText(),
      contains('https://h.test/x'),
    );
    await t.tap(_k('connect-done'));
    await t.pumpAndSettle();
  });

  testWidgets('Connect flow: Done screen turns Connected once lastSeen is set', (
    t,
  ) async {
    final api = FakeAgentsApi();
    final s = await _pump(t, api);
    await _open(t, s);
    unawaited(
      showAddAgentDialog(
        t.element(find.byType(Navigator).first),
        s,
        pollEvery: const Duration(seconds: 1),
      ),
    );
    await t.pumpAndSettle();
    await t.enterText(_k('agent-name'), 'uii');
    await t.tap(_k('agent-create'));
    await t.pumpAndSettle();
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    expect(t.widget<Text>(_k('connect-status')).data, contains('Waiting'));
    final i = api.agents.indexWhere((a) => a.name == 'uii');
    final a = api.agents[i];
    api.agents[i] = Agent(
      name: a.name,
      role: a.role,
      lastSeen: DateTime.now().subtract(const Duration(minutes: 2)),
    );
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    expect(
      t.widget<Text>(_k('connect-status')).data,
      'Connected · last seen 2m ago',
    );
    await t.tap(_k('connect-done'));
    await t.pumpAndSettle();
  });

  Future<void> toWake(WidgetTester t, FakeAgentsApi api) async {
    final s = await _pump(t, api);
    await _open(t, s);
    await t.tap(_k('agents-add'));
    await t.pumpAndSettle();
    await t.enterText(_k('agent-name'), 'uii');
    await t.tap(_k('agent-create'));
    await t.pumpAndSettle();
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    await t.tap(_k('connect-wake-webhook'));
    await t.pumpAndSettle();
  }

  Future<void> saveHook(WidgetTester t, String url) async {
    await t.enterText(_k('agent-webhook-url'), url);
    await t.tap(_k('connect-webhook-save'));
    await t.pumpAndSettle();
  }

  testWidgets('Connect flow: closing the dialog mid webhook test is safe', (
    t,
  ) async {
    final api = FakeAgentsApi()..testGate = Completer<void>();
    await toWake(t, api);
    await saveHook(t, 'https://h.test/x');
    await t.tap(_k('connect-webhook-test'));
    await t.pump();
    await t.tap(_k('dialog-close').last);
    await t.pumpAndSettle();
    api.testGate!.complete();
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(_k('connect-next'), findsNothing);
  });

  testWidgets('Connect flow: Back then Poll removes the saved webhook', (
    t,
  ) async {
    final api = FakeAgentsApi();
    await toWake(t, api);
    await saveHook(t, 'https://h.test/x');
    await t.tap(_k('connect-back'));
    await t.pumpAndSettle();
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    await t.tap(_k('connect-wake-poll'));
    await t.pumpAndSettle();
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    expect(api.calls, contains('webhook uii null'));
    expect(api.agents.single.webhookUrl, isNull);
    expect(
      t.widget<Text>(_k('connect-summary-wake')).textSpan!.toPlainText(),
      contains('Poll'),
    );
    await t.tap(_k('connect-done'));
    await t.pumpAndSettle();
  });

  testWidgets('Connect flow: an edited webhook address must be saved again', (
    t,
  ) async {
    final api = FakeAgentsApi();
    await toWake(t, api);
    await saveHook(t, 'https://h.test/x');
    await t.enterText(_k('agent-webhook-url'), 'https://h.test/y');
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    expect(find.textContaining('Save the webhook first'), findsOneWidget);
    await t.tap(_k('connect-webhook-save'));
    await t.pumpAndSettle();
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    expect(
      t.widget<Text>(_k('connect-summary-wake')).textSpan!.toPlainText(),
      contains('https://h.test/y'),
    );
    expect(api.agents.single.webhookUrl, 'https://h.test/y');
    await t.tap(_k('connect-done'));
    await t.pumpAndSettle();
  });

  testWidgets('Connect flow: a failed create stays on step 1 with the error', (
    t,
  ) async {
    final api = FakeAgentsApi();
    final s = await _pump(t, api);
    await _open(t, s);
    await t.tap(_k('agents-add'));
    await t.pumpAndSettle();
    await t.enterText(_k('agent-name'), 'uii');
    api.failNext = AgentsApiException('Server said no.');
    await t.tap(_k('agent-create'));
    await t.pumpAndSettle();
    expect(find.text('Server said no.'), findsOneWidget);
    expect(t.widget<Text>(_k('connect-step')).data, startsWith('Step 1 of 4'));
    expect(_k('copy-token'), findsNothing);
    expect(api.agents, isEmpty);
    await t.tap(_k('dialog-close').last);
    await t.pumpAndSettle();
  });

  testWidgets('Connect flow: the token never reaches the roster', (t) async {
    final api = FakeAgentsApi();
    final s = await _pump(t, api);
    await _open(t, s);
    await t.tap(_k('agents-add'));
    await t.pumpAndSettle();
    await t.enterText(_k('agent-name'), 'uii');
    await t.tap(_k('agent-create'));
    await t.pumpAndSettle();
    expect(find.text('tok-1'), findsOneWidget);
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    await t.tap(_k('connect-done'));
    await t.pumpAndSettle();
    expect(find.textContaining('tok-1'), findsNothing);
    expect(s.agents.agents.single.toString(), isNot(contains('tok-1')));
    expect(t.widget<Text>(_k('agent-meta-uii')).data, isNot(contains('tok-1')));
  });

  testWidgets('Add agent: a taken name and a bad name stay in the dialog', (
    t,
  ) async {
    final api = FakeAgentsApi([_agent('bot')]);
    final s = await _pump(t, api);
    await _open(t, s);
    await t.tap(_k('agents-add'));
    await t.pumpAndSettle();
    await t.enterText(_k('agent-name'), 'bad name!');
    await t.tap(_k('agent-create'));
    await t.pumpAndSettle();
    expect(find.textContaining('letters, digits'), findsOneWidget);
    expect(api.calls.where((c) => c.startsWith('create')), isEmpty);
    await t.enterText(_k('agent-name'), 'bot');
    await t.tap(_k('agent-create'));
    await t.pumpAndSettle();
    expect(find.text('That name is already taken.'), findsOneWidget);
    expect(_k('connect-warning'), findsNothing);
  });

  testWidgets('row menu: change role', (t) async {
    final api = FakeAgentsApi([_agent('bot')]);
    final s = await _pump(t, api);
    await _open(t, s);
    await t.tap(_k('agent-more-bot'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-menu-role-bot'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-role-pick-contributor'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-role-save'));
    await t.pumpAndSettle();
    expect(api.calls, contains('role bot contributor'));
    expect(
      find.descendant(
        of: _k('agent-role-bot'),
        matching: find.text('Contributor'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('row menu: webhook shows its secret once, then removes it', (
    t,
  ) async {
    final api = FakeAgentsApi([_agent('bot')]);
    final s = await _pump(t, api);
    await _open(t, s);
    await t.tap(_k('agent-more-bot'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-menu-webhook-bot'));
    await t.pumpAndSettle();
    await t.enterText(_k('agent-webhook-url'), 'nonsense');
    await t.tap(_k('agent-webhook-save'));
    await t.pumpAndSettle();
    expect(find.textContaining('http or https'), findsOneWidget);
    await t.enterText(_k('agent-webhook-url'), 'https://h.test/hook');
    await t.tap(_k('agent-webhook-save'));
    await t.pumpAndSettle();
    expect(api.calls, contains('webhook bot https://h.test/hook'));
    expect(_k('webhook-secret-warning'), findsOneWidget);
    expect(t.widget<Text>(_k('copy-secret')).data, 'whsec-1');
    await t.tap(_k('webhook-secret-done'));
    await t.pumpAndSettle();
    expect(t.widget<Text>(_k('agent-meta-bot')).data, contains('Webhook on'));
    // Remove it again.
    await t.tap(_k('agent-more-bot'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-menu-webhook-bot'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-webhook-remove'));
    await t.pumpAndSettle();
    expect(api.calls, contains('webhook bot null'));
    expect(t.widget<Text>(_k('agent-meta-bot')).data, contains('No webhook'));
  });

  testWidgets('row menu: rotate shows the new token once', (t) async {
    final api = FakeAgentsApi([_agent('bot')]);
    final s = await _pump(t, api);
    await _open(t, s);
    await t.tap(_k('agent-more-bot'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-menu-rotate-bot'));
    await t.pumpAndSettle();
    expect(api.calls, contains('rotate bot'));
    expect(t.widget<Text>(_k('copy-token')).data, 'tok-1');
    // The rotate answer has no URL: a placeholder, not a crash.
    expect(t.widget<Text>(_k('copy-url')).data, '<MCP URL>');
  });

  testWidgets('Revoke asks first, then removes the agent', (t) async {
    final api = FakeAgentsApi([_agent('bot'), _agent('other')]);
    final s = await _pump(t, api);
    await _open(t, s);
    await t.tap(_k('agent-more-bot'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-menu-revoke-bot'));
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('revoke')), isEmpty);
    // Cancel keeps it.
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(_k('agent-row-bot'), findsOneWidget);
    await t.tap(_k('agent-more-bot'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-menu-revoke-bot'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-revoke-confirm'));
    await t.pumpAndSettle();
    expect(api.calls, contains('revoke bot'));
    expect(_k('agent-row-bot'), findsNothing);
    expect(_k('agent-row-other'), findsOneWidget);
  });

  testWidgets('a failed revoke leaves the row and says why', (t) async {
    final api = FakeAgentsApi([_agent('bot')]);
    final s = await _pump(t, api);
    await _open(t, s);
    await t.tap(_k('agent-more-bot'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-menu-revoke-bot'));
    await t.pumpAndSettle();
    api.failNext = AgentsApiException('This login may not manage agents.');
    await t.tap(_k('agent-revoke-confirm'));
    await t.pumpAndSettle();
    expect(find.text('This login may not manage agents.'), findsOneWidget);
    expect(_k('agent-row-bot'), findsOneWidget);
  });

  testWidgets('Settings lists Agents; the palette has Open and Add', (t) async {
    final api = FakeAgentsApi([_agent('bot')]);
    final s = await _pump(t, api);
    final ids = buildActions(s).map((a) => a.id);
    expect(ids, containsAll(['agents.open', 'agents.add']));
    expect(
      buildActions(s).firstWhere((a) => a.id == 'agents.add').title,
      'Add agent',
    );
    s.setSection(Section.settings);
    await t.pumpAndSettle();
    await t.tap(_k('settings-agents'));
    await t.pumpAndSettle();
    expect(_k('agent-row-bot'), findsOneWidget);
  });

  testWidgets('the Add agent action opens the form, or the explanation', (
    t,
  ) async {
    final api = FakeAgentsApi();
    final s = await _pump(t, api);
    final ctx = t.element(find.byType(Navigator).first);
    final add = buildActions(s).firstWhere((a) => a.id == 'agents.add');
    unawaited(Future.sync(() => add.run(ActionContext(s, ctx))));
    await t.pumpAndSettle();
    expect(_k('agent-name'), findsOneWidget);
  });

  group('roster in the Assignee picker', () {
    Future<void> pump(WidgetTester t, Widget child) async {
      t.view.physicalSize = const Size(800, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        FTheme(
          data: buildTheme(Brightness.light, touch: false),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: MediaQuery(
              data: const MediaQueryData(size: Size(800, 800)),
              child: Navigator(
                onGenerateRoute: (_) => PageRouteBuilder<void>(
                  pageBuilder: (_, _, _) => Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(width: 400, child: child),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    testWidgets('agents sit with the names, marked, free text still works', (
      t,
    ) async {
      final picked = <String?>[];
      await pump(
        t,
        AssigneePropertyPicker(
          id: 'x',
          me: 'tm',
          names: const ['tm', 'ann'],
          agents: const {'claude', 'ann'},
          onPick: (v) async {
            picked.add(v);
            return true;
          },
        ),
      );
      expect(_k('property-option-x-claude'), findsOneWidget);
      expect(_k('property-option-x-ann'), findsOneWidget);
      expect(_k('property-option-x-tm'), findsOneWidget);
      // Agents carry the bot icon and an Agent hint; people do not.
      expect(
        find.descendant(
          of: _k('property-option-x-claude'),
          matching: find.byIcon(FLucideIcons.bot),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _k('property-option-x-tm'),
          matching: find.byIcon(FLucideIcons.bot),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: _k('property-option-x-claude'),
          matching: find.text('Agent'),
        ),
        findsOneWidget,
      );
      await t.tap(_k('property-option-x-claude'));
      await t.pumpAndSettle();
      expect(picked, ['claude']);
      await t.enterText(_k('property-assignee-x-field'), 'stranger');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(picked, ['claude', 'stranger']);
    });

    testWidgets('AppState.agentNames loads once and caches', (t) async {
      final api = FakeAgentsApi([_agent('claude'), _agent('bot')]);
      final s = await _pump(t, api);
      expect(s.agentNames, isEmpty);
      await t.pumpAndSettle();
      expect(s.agentNames, {'claude', 'bot'});
      s.agentNames;
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c == 'list'), hasLength(1));
      // A change refreshes the cache.
      await t.runAsync(() => s.agents.change((a) => a.revoke('bot')));
      await t.runAsync(() => Future<void>.delayed(Duration.zero));
      await t.pumpAndSettle();
      expect(s.agentNames, {'claude'});
    });

    testWidgets('an unavailable roster adds nobody', (t) async {
      final s = await _pump(t, FakeAgentsApi()..unavailable = true);
      s.agentNames;
      await t.pumpAndSettle();
      expect(s.agentNames, isEmpty);
      expect(s.agents.status, RosterStatus.unavailable);
    });
  });

  testWidgets('send test: no menu action without a webhook', (t) async {
    final api = FakeAgentsApi([_agent('bot')]);
    final s = await _pump(t, api);
    await _open(t, s);
    await t.tap(_k('agent-more-bot'));
    await t.pumpAndSettle();
    expect(_k('agent-menu-test-bot'), findsNothing);
  });

  testWidgets('send test: the row action answers in a toast', (t) async {
    final api = FakeAgentsApi([
      _agent('hooked', AgentRole.reader, 'https://h.test/x'),
    ]);
    final s = await _pump(t, api);
    await _open(t, s);
    await t.tap(_k('agent-more-hooked'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-menu-test-hooked'));
    await t.pumpAndSettle();
    expect(api.calls, contains('test hooked'));
    expect(find.textContaining('Delivered'), findsOneWidget);
  });

  testWidgets('send test: dialog button needs the saved URL, shows each result', (
    t,
  ) async {
    final api = FakeAgentsApi([
      _agent('hooked', AgentRole.reader, 'https://h.test/x'),
    ]);
    final s = await _pump(t, api);
    await _open(t, s);
    await t.tap(_k('agent-more-hooked'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-menu-webhook-hooked'));
    await t.pumpAndSettle();
    expect(find.textContaining('must be reachable'), findsOneWidget);
    FButton btn() => t.widget<FButton>(_k('agent-webhook-test'));
    expect(btn().onPress, isNotNull);
    await t.enterText(_k('agent-webhook-url'), 'https://h.test/y');
    await t.pump();
    expect(btn().onPress, isNull);
    await t.enterText(_k('agent-webhook-url'), 'https://h.test/x');
    await t.pump();
    final cases = {
      const WebhookTest(ok: false, status: 500, error: 'http'): 'HTTP 500',
      const WebhookTest(ok: false, error: 'timeout'): 'timed out',
      const WebhookTest(ok: false, error: 'blocked'): 'not allowed',
      const WebhookTest(ok: false, error: 'unreachable'): 'Could not connect',
    };
    for (final e in cases.entries) {
      api.testResult = e.key;
      await t.tap(_k('agent-webhook-test'));
      await t.pumpAndSettle();
      expect(
        t.widget<Text>(_k('agent-webhook-test-result')).data,
        contains(e.value),
      );
    }
    api.failNext = AgentsApiException('x', status: 429);
    await t.tap(_k('agent-webhook-test'));
    await t.pumpAndSettle();
    expect(t.widget<Text>(_k('agent-webhook-test-result')).data, 'x');
  });

  testWidgets('webhook dialog shows Send test disabled without a saved webhook', (
    t,
  ) async {
    final s = await _pump(t, FakeAgentsApi([_agent('bot')]));
    await _open(t, s);
    await t.tap(_k('agent-more-bot'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-menu-webhook-bot'));
    await t.pumpAndSettle();
    expect(_k('agent-webhook-test'), findsOneWidget);
    expect(
      t.widget<FButton>(_k('agent-webhook-test')).onPress,
      isNull,
    );
  });
}
