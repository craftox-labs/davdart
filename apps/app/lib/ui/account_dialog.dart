import 'package:flutter/widgets.dart';

import '../state/app_state.dart';
import 'parts.dart';
import 'theme.dart';

/// Signs in to the server once. Every collection the user has appears as a
/// Space; new Spaces can then be created on the server from the app.
Future<void> showAccountDialog(BuildContext context, AppState state) {
  final user = TextEditingController();
  final password = TextEditingController();
  // A sign-in with no password only earns a refusal from the server: say so
  // here instead of sending it.
  String? passwordError;
  void Function(void Function())? setError;
  void submit(BuildContext ctx) {
    if (user.text.trim().isEmpty) return;
    if (password.text.isEmpty) {
      setError?.call(() => passwordError = 'Enter your password');
      return;
    }
    Navigator.of(ctx).pop();
    state.signIn(user.text, password.text);
  }

  return showAppDialog(
    context,
    title: 'Sign in',
    width: tokensOf(context).sizes.dialogMd,
    content: StatefulBuilder(
      builder: (ctx, setState) {
        setError = setState;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: tokensOf(ctx).space.cardGap,
          children: [
            field(
              key: const Key('account-user'),
              controller: user,
              autofocus: true,
              label: 'User',
            ),
            field(
              key: const Key('account-password'),
              controller: password,
              obscure: true,
              label: 'Password',
              error: passwordError,
              onChange: (_) {
                if (passwordError != null) setState(() => passwordError = null);
              },
              onSubmit: (_) => submit(ctx),
            ),
            Text(
              'The workspaces of your account sync here. The login is kept in '
              'this browser.',
              style: tokensOf(ctx).type.captionStyle,
            ),
          ],
        );
      },
    ),
    actions: [
      const CancelButton(),
      ActionButton('Sign in', key: const Key('account-go'), onPress: submit),
    ],
  );
}
