import 'dart:async' show unawaited;

import 'package:davdart_app/data/agents_api.dart';
import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/agents_dialog.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'agents_fake.dart';
import 'catalog_helper.dart';

Finder _k(String k) => find.byKey(Key(k));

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

/// Opens Add agent, creates "uii", picks [harness] (a key suffix) and moves
/// to the wake-up step.
Future<AppState> _toWake(
  WidgetTester t,
  FakeAgentsApi api, {
  String harness = 'maus',
}) async {
  final s = await _pump(t, api);
  unawaited(showAgentsDialog(t.element(find.byType(Navigator).first), s));
  await t.pumpAndSettle();
  await t.tap(_k('agents-add'));
  await t.pumpAndSettle();
  await t.enterText(_k('agent-name'), 'uii');
  await t.tap(_k('agent-create'));
  await t.pumpAndSettle();
  await t.tap(_k('connect-harness-$harness'));
  await t.pumpAndSettle();
  await t.tap(_k('connect-next'));
  await t.pumpAndSettle();
  return s;
}

/// Next to the summary, then Done (closes the dialog and its poll timer).
Future<void> _finish(WidgetTester t) async {
  await t.tap(_k('connect-next'));
  await t.pumpAndSettle();
  await t.tap(_k('connect-done'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('no automatic choice when the server cannot wake', (t) async {
    await _toWake(t, FakeAgentsApi());
    expect(_k('connect-wake-auto'), findsNothing);
    expect(_k('connect-wake-poll'), findsOneWidget);
    await _finish(t);
  });

  testWidgets('Maus: automatic is offered, recommended and preselected', (
    t,
  ) async {
    final api = FakeAgentsApi()..wakeExec = true;
    await _toWake(t, api);
    expect(_k('connect-wake-auto'), findsOneWidget);
    expect(find.textContaining('Recommended for Maus'), findsOneWidget);
    expect(find.textContaining('Nothing to set up'), findsWidgets);
    expect(_k('connect-wake-test'), findsOneWidget);
    // Next saves it at the server and the summary says so.
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    expect(api.calls, contains('wake uii true'));
    expect(api.agents.single.wake, 'exec');
    expect(
      t.widget<Text>(_k('connect-summary-wake')).textSpan!.toPlainText(),
      contains('Automatic'),
    );
    await t.tap(_k('connect-done'));
    await t.pumpAndSettle();
    expect(
      t.widget<Text>(_k('agent-meta-uii')).data,
      contains('Wakes automatically'),
    );
  });

  testWidgets('other harnesses keep Poll preselected', (t) async {
    final api = FakeAgentsApi()..wakeExec = true;
    await _toWake(t, api, harness: 'other');
    expect(_k('connect-wake-auto'), findsOneWidget);
    expect(find.textContaining('Recommended for Maus'), findsNothing);
    expect(_k('connect-wake-test'), findsNothing);
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    expect(api.calls.where((c) => c.startsWith('wake ')), isEmpty);
    await t.tap(_k('connect-done'));
    await t.pumpAndSettle();
  });

  testWidgets(
    'Send test turns it on for the test and keeps it on if it works',
    (t) async {
      final api = FakeAgentsApi()..wakeExec = true;
      await _toWake(t, api);
      await t.tap(_k('connect-wake-test'));
      await t.pumpAndSettle();
      expect(api.calls, containsAllInOrder(['wake uii true', 'testwake uii']));
      expect(
        t.widget<Text>(_k('agent-wake-test-result')).data,
        contains('ran the wake program'),
      );
      expect(api.agents.single.wake, 'exec');
      expect(api.calls, isNot(contains('wake uii false')));
      await t.tap(_k('connect-wake-test'));
      await t.pumpAndSettle();
      expect(api.calls.where((c) => c == 'wake uii true'), hasLength(1));
      await _finish(t);
    },
  );

  testWidgets('a failed Send test turns automatic wake off again', (t) async {
    final api = FakeAgentsApi()..wakeExec = true;
    await _toWake(t, api);
    api.wakeTestResult = const WakeTest(ok: false, error: 'timeout');
    await t.tap(_k('connect-wake-test'));
    await t.pumpAndSettle();
    expect(
      t.widget<Text>(_k('agent-wake-test-result')).data,
      contains('too long'),
    );
    expect(
      api.calls,
      containsAllInOrder(['wake uii true', 'testwake uii', 'wake uii false']),
    );
    expect(api.agents.single.wake, isNull);
    api.wakeTestResult = const WakeTest(ok: false, error: 'failed');
    await t.tap(_k('connect-wake-test'));
    await t.pumpAndSettle();
    expect(
      t.widget<Text>(_k('agent-wake-test-result')).data,
      contains('failed'),
    );
    expect(api.agents.single.wake, isNull);
    // Next still saves it, since Wake automatically is the chosen option.
    await _finish(t);
    expect(api.agents.single.wake, 'exec');
  });

  testWidgets('choosing Poll after Send test turns automatic wake off', (
    t,
  ) async {
    final api = FakeAgentsApi()..wakeExec = true;
    await _toWake(t, api);
    await t.tap(_k('connect-wake-test'));
    await t.pumpAndSettle();
    await t.tap(_k('connect-wake-poll'));
    await t.pumpAndSettle();
    await t.tap(_k('connect-next'));
    await t.pumpAndSettle();
    expect(api.calls, contains('wake uii false'));
    expect(api.agents.single.wake, isNull);
    await t.tap(_k('connect-done'));
    await t.pumpAndSettle();
  });

  testWidgets('row menu: no Send test wake for a plain agent', (t) async {
    final api = FakeAgentsApi([
      const Agent(name: 'plain', role: AgentRole.reader),
    ])..wakeExec = true;
    final s = await _pump(t, api);
    unawaited(showAgentsDialog(t.element(find.byType(Navigator).first), s));
    await t.pumpAndSettle();
    await t.tap(_k('agent-more-plain'));
    await t.pumpAndSettle();
    expect(_k('agent-menu-testwake-plain'), findsNothing);
  });

  testWidgets('row menu: Send test wake answers in a toast', (t) async {
    final api = FakeAgentsApi([
      const Agent(name: 'auto', role: AgentRole.reader, wake: 'exec'),
    ])..wakeExec = true;
    final s = await _pump(t, api);
    unawaited(showAgentsDialog(t.element(find.byType(Navigator).first), s));
    await t.pumpAndSettle();
    expect(
      t.widget<Text>(_k('agent-meta-auto')).data,
      contains('Wakes automatically'),
    );
    await t.tap(_k('agent-more-auto'));
    await t.pumpAndSettle();
    await t.tap(_k('agent-menu-testwake-auto'));
    await t.pumpAndSettle();
    expect(api.calls, contains('testwake auto'));
    expect(find.textContaining('ran the wake program'), findsOneWidget);
  });
}
