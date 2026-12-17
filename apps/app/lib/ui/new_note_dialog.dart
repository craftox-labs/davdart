import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import 'destination_row.dart';
import 'parts.dart';
import 'theme.dart';

/// True when "New ..." from a global entry (phone +, palette, tab strip)
/// makes a top-level item: no project or folder is open. With one open, the
/// item is created inside it (the dialogs fall back to the scope).
bool createsTopLevel(AppState state) {
  final scope = state.scope;
  return scope == null || isProjectsContainer(scope);
}

/// Asks for a title and adds the note (or, with [card], a card on the Board,
/// in [status] or backlog), under the selected note if chosen.
/// With [scopeFallback] off, [under] is the whole answer: a null [under] puts
/// the note at the top level, never under the app's peeked note or scope.
Future<void> showNewNoteDialog(
  BuildContext context,
  AppState state, {
  bool inTab = false,
  Note? under,
  String? status,
  bool card = false,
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
  // Phone: a tappable "In:" row replaces the checkbox.
  final narrow = state.narrow;
  var dest = Destination(parent?.uid, personal: personal);
  void submit(BuildContext ctx) {
    final text = title.text;
    if (text.trim().isEmpty) return;
    Navigator.of(ctx).pop();
    state.addNote(
      text,
      parentUid: narrow ? dest.uid : (underParent ? parent?.uid : null),
      status: status,
      card: card,
      inTab: inTab,
      personal: narrow ? dest.personal : personal,
    );
  }

  return showAppDialog(
    context,
    title: card ? 'New card' : 'New note',
    width: tokensOf(context).sizes.dialogStandard,
    content: StatefulBuilder(
      builder: (ctx, setLocal) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: tokensOf(ctx).space.cardGap,
          children: [
            field(
              key: Key(card ? 'new-card-title' : 'new-note-title'),
              controller: title,
              autofocus: true,
              hint: 'Title',
              onSubmit: (_) => submit(ctx),
            ),
            if (narrow)
              DestinationRow(
                state: state,
                value: dest,
                onChanged: (d) => setLocal(() => dest = d),
              )
            else if (parent != null)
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
      ActionButton(
        'Add',
        key: Key(card ? 'new-card-add' : 'new-note-add'),
        onPress: submit,
      ),
    ],
  );
}
