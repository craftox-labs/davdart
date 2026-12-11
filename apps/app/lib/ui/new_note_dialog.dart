import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import 'parts.dart';
import 'theme.dart';

/// True when "New ..." from a global entry (phone +, palette, tab strip)
/// makes a Personal item: no project or folder is open. With one open, the
/// item is created inside it (the dialogs fall back to the scope).
bool createsPersonal(AppState state) {
  final scope = state.scope;
  return scope == null || isProjectsContainer(scope);
}

/// Asks for a title and adds the note, under the selected note if chosen.
/// With [scopeFallback] off, [under] is the whole answer: a null [under] puts
/// the note at the top level, never under the app's peeked note or scope.
Future<void> showNewNoteDialog(
  BuildContext context,
  AppState state, {
  bool inTab = false,
  Note? under,
  String status = 'backlog',
  bool personal = false,
  bool scopeFallback = true,
}) {
  final parent = personal
      ? under
      : scopeFallback
      ? (under ?? state.peek ?? state.scope)
      : under;
  final title = TextEditingController();
  var underParent = parent != null;
  void submit(BuildContext ctx) {
    final text = title.text;
    if (text.trim().isEmpty) return;
    Navigator.of(ctx).pop();
    state.addNote(
      text,
      parentUid: underParent ? parent?.uid : null,
      status: status,
      inTab: inTab,
      personal: personal,
    );
  }

  return showAppDialog(
    context,
    title: 'New note',
    width: tokensOf(context).sizes.dialogStandard,
    content: StatefulBuilder(
      builder: (ctx, setLocal) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: tokensOf(ctx).space.cardGap,
          children: [
            field(
              key: const Key('new-note-title'),
              controller: title,
              autofocus: true,
              hint: 'Title',
              onSubmit: (_) => submit(ctx),
            ),
            if (parent != null)
              FCheckbox(
                key: const Key('new-note-under'),
                value: underParent,
                onChange: (v) => setLocal(() => underParent = v),
                label: Text(
                  'Under "${parent.summary}"',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        );
      },
    ),
    actions: [
      ActionButton('Add', key: const Key('new-note-add'), onPress: submit),
    ],
  );
}
