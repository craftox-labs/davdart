import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import 'destination_row.dart';
import 'parts.dart';
import 'theme.dart';

/// Names a new folder. Its text is optional: notes about the folder, or
/// instructions for whoever (or whatever agent) works inside it. With
/// [scopeFallback] off, [under] is the whole answer: a null [under] makes the
/// folder at the top level, never in the app's open scope.
Future<void> showNewFolderDialog(
  BuildContext context,
  AppState state, {
  Note? under,
  bool scopeFallback = true,
  bool personal = false,
}) {
  final inside = scopeFallback ? under ?? state.scope : under;
  final title = TextEditingController();
  final text = TextEditingController();
  var underScope = inside != null;
  final narrow = state.narrow;
  var dest = Destination(inside?.uid, personal: personal && inside == null);
  Future<void> submit(BuildContext ctx) async {
    if (title.text.trim().isEmpty) return;
    Navigator.of(ctx).pop();
    var parent = narrow ? dest.uid : (underScope ? inside?.uid : null);
    if (narrow && dest.personal && parent == null) {
      parent = await state.ensurePersonalContainer();
    }
    await state.addFolder(title.text, parentUid: parent, text: text.text);
  }

  return showAppDialog(
    context,
    title: 'New folder',
    width: tokensOf(context).sizes.dialogStandard,
    content: StatefulBuilder(
      builder: (ctx, setLocal) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: tokensOf(ctx).space.cardGap,
        children: [
          field(
            key: const Key('new-folder-title'),
            controller: title,
            autofocus: true,
            hint: 'Name, for example Deployment',
            onSubmit: (_) => submit(ctx),
          ),
          field(
            key: const Key('new-folder-text'),
            controller: text,
            minLines: 3,
            maxLines: 8,
            label: 'Text (optional)',
            hint: 'About this folder, or instructions for agents',
          ),
          if (narrow)
            DestinationRow(
              state: state,
              value: dest,
              onChanged: (d) => setLocal(() => dest = d),
            )
          else if (inside != null)
            FCheckbox(
              key: const Key('new-folder-inside'),
              value: underScope,
              onChange: (v) => setLocal(() => underScope = v),
              label: Text(
                'Inside "${inside.summary}"',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    ),
    actions: [
      ActionButton('Create', key: const Key('new-folder-add'), onPress: submit),
    ],
  );
}
