import 'package:flutter/widgets.dart';

import '../state/entity_look.dart';
import 'colour_picker.dart';
import 'icon_picker.dart';
import 'parts.dart';
import 'section_label.dart';
import 'theme.dart';
import 'workspace_avatar.dart';

/// What [showEntityEditDialog] collects.
class EntityValues {
  const EntityValues({
    required this.name,
    required this.description,
    required this.icon,
    required this.colour,
  });

  /// Trimmed, never empty.
  final String name;

  /// Trimmed; empty when the dialog has no description field.
  final String description;

  /// The icon name, or null for none.
  final String? icon;

  /// The palette key, or null for the default colour of the entity's id.
  final String? colour;
}

/// The one create/edit dialog for a workspace or a project: an avatar preview
/// beside the name field, an optional Description, the icon grid
/// ([IconPicker]) beside the colour swatches ([ColourPicker]), and Cancel and
/// [submitLabel] buttons. [id] is the entity's stable id (its default colour);
/// [description] null leaves the field out. [extra] adds a part under the
/// pickers (a new workspace's server options); it gets a rebuild callback.
/// [onSubmit] returns an error text to show under the name, or null when done
/// (the dialog then closes); with [closeFirst] the dialog closes first and
/// the call runs unawaited (a create that takes a while).
Future<void> showEntityEditDialog(
  BuildContext context, {
  required String title,
  required String id,
  required Future<String?> Function(EntityValues values) onSubmit,
  String name = '',
  String? description,
  String? icon,
  String? colour,
  String submitLabel = 'Save changes',
  bool closeFirst = false,
  String namePlaceholder = 'Name',
  Key? nameKey,
  Key? descriptionKey,
  Key? submitKey,
  Widget Function(BuildContext context, VoidCallback rebuild)? extra,
}) {
  final nameCtl = TextEditingController(text: name);
  final descCtl = TextEditingController(text: description ?? '');
  var pickedIcon = icon;
  var pickedColour = colour;
  String? error;
  var busy = false;
  Future<void> Function()? submitNow;
  return showAppDialog(
    context,
    title: title,
    width: tokensOf(context).sizes.dialogLg,
    content: StatefulBuilder(
      builder: (ctx, setLocal) {
        final t = tokensOf(ctx);
        Future<void> submit() async {
          final n = nameCtl.text.trim();
          if (busy) return;
          if (n.isEmpty) {
            setLocal(() => error = 'Enter a name');
            return;
          }
          final values = EntityValues(
            name: n,
            description: descCtl.text.trim(),
            icon: pickedIcon,
            colour: pickedColour,
          );
          if (closeFirst) {
            // A second Enter or press while the dialog closes does nothing.
            busy = true;
            Navigator.of(ctx).pop();
            await onSubmit(values);
            return;
          }
          setLocal(() {
            busy = true;
            error = null;
          });
          final err = await onSubmit(values);
          if (!ctx.mounted) return;
          if (err == null) {
            Navigator.of(ctx).pop();
          } else {
            setLocal(() {
              busy = false;
              error = err;
            });
          }
        }

        submitNow = submit;
        final look = EntityLook(id, colour: pickedColour, icon: pickedIcon);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: t.space.cardGap,
          children: [
            ListenableBuilder(
              listenable: nameCtl,
              builder: (_, _) => AvatarTitle(
                nameCtl.text,
                look: look,
                avatarKey: const Key('entity-preview'),
                title: field(
                  key: nameKey ?? const Key('entity-name'),
                  controller: nameCtl,
                  autofocus: true,
                  hint: namePlaceholder,
                  error: error,
                  onChange: (_) {
                    if (error != null) setLocal(() => error = null);
                  },
                  onSubmit: (_) => submit(),
                ),
              ),
            ),
            if (description != null)
              field(
                key: descriptionKey ?? const Key('entity-description'),
                controller: descCtl,
                label: 'Description',
                minLines: 3,
                maxLines: 6,
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: t.space.cardGap,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: t.space.rowGap,
                    children: [
                      const SectionLabel('Icon'),
                      IconPicker(
                        selected: pickedIcon,
                        onChanged: (v) => setLocal(() => pickedIcon = v),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: t.space.rowGap,
                  children: [
                    const SectionLabel('Colour'),
                    ColourPicker(
                      selected: pickedColour,
                      id: id,
                      onChanged: (v) => setLocal(() => pickedColour = v),
                    ),
                  ],
                ),
              ],
            ),
            ?extra?.call(ctx, () => setLocal(() {})),
          ],
        );
      },
    ),
    actions: [
      const CancelButton(),
      ActionButton(
        submitLabel,
        key: submitKey ?? const Key('entity-save'),
        onPress: (_) => submitNow?.call(),
      ),
    ],
  );
}
