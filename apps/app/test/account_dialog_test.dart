import 'dart:async' show unawaited;

import 'package:davdart_app/data/key_value_storage.dart';
import 'package:davdart_app/state/app_state.dart';
import 'package:davdart_app/ui/account_dialog.dart';
import 'package:davdart_app/ui/app.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'catalog_helper.dart';

void main() {
  testWidgets('an empty password is not submitted', (t) async {
    final calls = <http.BaseRequest>[];
    final storage = MemoryStorage();
    final c = catalogWithPlanning(
      storage,
      davBase: Uri.parse('http://dav.test/dav/'),
      httpClient: MockClient((r) async {
        calls.add(r);
        return http.Response('', 401);
      }),
    );
    final s = AppState(c.sourceFor(c.current!), prefs: storage, catalog: c);
    await t.pumpWidget(DavdartApp(state: s));
    await t.pumpAndSettle();

    unawaited(showAccountDialog(t.element(find.byType(Navigator).first), s));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('account-user')), 'bot');
    await t.tap(find.byKey(const Key('account-go')));
    await t.pumpAndSettle();

    // The dialog stays open with a hint, and nothing goes to the server.
    expect(find.byKey(const Key('account-password')), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);
    expect(s.syncMessage, isNull);
    expect(calls, isEmpty);
  });
}
