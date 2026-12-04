import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../data/space_catalog.dart' show SpaceCatalog, SpaceInfo;
import '../state/app_state.dart';
import 'empty_state.dart';
import 'parts.dart';
import 'theme.dart';

/// Names a new local Space and opens it.
Future<void> showNewSpaceDialog(BuildContext context, AppState state) {
  final name = TextEditingController();
  var onServer = state.accountUser != null;
  var calendarOnly = false;
  void submit(BuildContext ctx) {
    if (name.text.trim().isEmpty) return;
    Navigator.of(ctx).pop();
    state.createSpace(
      name.text,
      onServer: onServer,
      notes: !(onServer && calendarOnly),
    );
  }

  return showAppDialog(
    context,
    title: 'New Workspace',
    content: StatefulBuilder(
      builder: (ctx, setLocal) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: tokensOf(ctx).space.cardGap,
        children: [
          field(
            key: const Key('space-name'),
            controller: name,
            autofocus: true,
            hint: 'Name, for example Inbox',
            onSubmit: (_) => submit(ctx),
          ),
          if (state.accountUser != null)
            FCheckbox(
              key: const Key('space-on-server'),
              value: onServer,
              onChange: (v) => setLocal(() => onServer = v),
              label: const Text('Create on the server and sync'),
            ),
          if (state.accountUser != null && onServer)
            FCheckbox(
              key: const Key('space-calendar-only'),
              value: calendarOnly,
              onChange: (v) => setLocal(() => calendarOnly = v),
              label: const Text(
                'Calendar apps can read it (tasks and events, no notes)',
              ),
              description: const Text(
                'Apps such as Vivaldi cannot read a collection that holds notes.',
              ),
            ),
        ],
      ),
    ),
    actions: [
      const CancelButton(),
      ActionButton('Create', key: const Key('space-create'), onPress: submit),
    ],
  );
}

/// Renames Space [id] (default: the open one) in place, never switching.
Future<void> showRenameSpaceDialog(
  BuildContext context,
  AppState state, {
  String? id,
  String? currentName,
}) {
  final name = TextEditingController(
    text: id == null ? state.currentSpaceName ?? '' : currentName ?? '',
  );
  String? error;
  void Function(void Function())? setError;
  Future<void> submit(BuildContext ctx) async {
    final err = await state.renameSpace(name.text, id: id);
    if (!ctx.mounted) return;
    if (err == null) {
      Navigator.of(ctx).pop();
    } else {
      setError?.call(() => error = err);
    }
  }

  return showAppDialog(
    context,
    title: 'Rename Workspace',
    content: StatefulBuilder(
      builder: (ctx, setState) {
        setError = setState;
        return field(
          key: const Key('space-rename-name'),
          controller: name,
          autofocus: true,
          error: error,
          onSubmit: (_) => submit(ctx),
        );
      },
    ),
    actions: [
      const CancelButton(),
      ActionButton('Rename', key: const Key('space-rename'), onPress: submit),
    ],
  );
}

/// Confirms deleting the open Space from this device. Says plainly that
/// server notes are never deleted, and warns about changes not synced yet.
Future<void> showDeleteSpaceDialog(BuildContext context, AppState state) async {
  final name = state.currentSpaceName ?? 'this workspace';
  final unsynced = await state.unsyncedInCurrent();
  if (!context.mounted) return;
  final base = state.currentOnServer
      ? 'This removes only this device\'s copy of the workspace. Notes on the '
            'server are never deleted, and Refresh Workspaces brings the workspace '
            'back.'
      : 'This removes only this device\'s copy: its notes and saved views '
            'are deleted from this device. Notes on a server, if it was '
            'connected to one, are never deleted.';
  final warn = unsynced == 0
      ? ''
      : state.currentOnServer
      ? ' Warning: $unsynced note${unsynced == 1 ? ' has' : 's have'} changes '
            'that are not saved or not synced to the server yet; they will '
            'be lost.'
      : ' Warning: $unsynced note${unsynced == 1 ? ' has' : 's have'} '
            'unsaved edits that will be lost.';
  return showAppDialog(
    context,
    title: 'Delete $name?',
    content: Text('$base$warn', key: const Key('space-delete-text')),
    actions: [
      const CancelButton(),
      ActionButton(
        'Delete',
        key: const Key('space-delete'),
        onPress: (ctx) {
          Navigator.of(ctx).pop();
          state.deleteSpace();
        },
      ),
    ],
  );
}

/// Confirms removing Space [sp] from this device. Local only: nothing is
/// sent to the server, and a Space still on the server keeps its data there.
/// Warns when the Space holds changes that were never synced.
Future<void> showRemoveSpaceDialog(
  BuildContext context,
  AppState state,
  SpaceInfo sp,
) async {
  final gone = state.catalog?.gone.contains(sp.id) ?? false;
  if (gone && state.catalog?.account != null) {
    // A flag is only a hint: the server is asked again before deleting.
    final still = await state.confirmGone();
    if (!context.mounted) return;
    if (still == null || !still.any((s) => s.id == sp.id)) {
      showFToast(
        context: context,
        title: Text(
          still == null
              ? 'Could not check the server; nothing was removed.'
              : '${sp.name} is on the server; nothing was removed.',
        ),
      );
      return;
    }
  }
  final unsynced = await state.unsyncedIn(sp.id);
  final total = gone ? await state.localItemsIn(sp.id) : 0;
  if (!context.mounted) return;
  final warn = unsynced == 0
      ? ''
      : ' Warning: $unsynced note${unsynced == 1 ? ' has' : 's have'} '
            'changes that are not synced and will be lost.';
  final suspect = state.goneSuspect;
  final body = gone
      ? 'This workspace is not on the server any more. This removes only this '
            'device\'s copy ($total item${total == 1 ? '' : 's'}); nothing on '
            'the server is touched. If the server lost its data, this copy '
            'may be the last one.${suspect ? ' The server lists none of your other workspaces either: check the server before removing anything.' : ''}'
      : 'This removes only this device\'s copy: its notes and saved views are '
            'deleted here. The workspace and its data stay on the server.';
  return showAppDialog(
    context,
    title: 'Remove ${sp.name} from this device?',
    content: Text('$body$warn', key: const Key('space-remove-text')),
    actions: [
      const CancelButton(),
      ActionButton(
        'Remove',
        key: const Key('space-remove-confirm'),
        onPress: (ctx) async {
          Navigator.of(ctx).pop();
          // A flag cleared since the dialog opened (a sync saw the
          // collection) cancels the removal.
          if (gone && !(state.catalog?.gone.contains(sp.id) ?? false)) return;
          // The open workspace is left first, for the user space.
          final own = state.catalog?.userSpaceId;
          if (sp.id == state.currentSpaceId && own != null && own != sp.id) {
            if (!await state.switchSpace(own)) return;
          }
          await state.removeSpace(sp.id);
        },
      ),
    ],
  );
}

/// Deletes account Space [sp]'s collections from the server for everyone
/// (the open Space when [sp] is null). Needs the exact server name typed,
/// shows the item count and offers a backup (an ICS snapshot: saved on a
/// device, a download on the web).
Future<void> showDeleteFromServerDialog(
  BuildContext context,
  AppState state, {
  SpaceInfo? sp,
}) async {
  final c = state.catalog;
  final id = sp?.id ?? c?.current;
  if (c == null || id == null) return;
  final ({String name, int items}) info;
  try {
    info = await c.serverCollection(id);
  } catch (e) {
    if (!context.mounted) return;
    return showAppDialog(
      context,
      title: 'Cannot delete from server',
      content: Text('$e', key: const Key('server-delete-error')),
      actions: [const CancelButton(label: 'Close')],
    );
  }
  if (!context.mounted) return;
  final typed = TextEditingController();
  var backup = true;
  var busy = false;
  String? error;
  return showAppDialog(
    context,
    title: 'Delete "${info.name}" from the server?',
    content: StatefulBuilder(
      builder: (ctx, setLocal) {
        final match = typed.text == info.name;
        Future<void> submit() async {
          if (!match || busy) return;
          setLocal(() {
            busy = true;
            error = null;
          });
          final err = await c.deleteOnServer(
            id,
            confirmName: typed.text,
            keepBackup: backup,
          );
          if (!ctx.mounted) return;
          if (err == null) {
            Navigator.of(ctx).pop();
            await state.removeSpace(id, discardDrafts: true);
          } else {
            setLocal(() {
              busy = false;
              error = err;
            });
          }
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: tokensOf(ctx).space.cardGap,
          children: [
            Text(
              'This permanently deletes the workspace\'s collections and '
              'their items from the server for everyone who uses it, '
              'with ${info.items} item${info.items == 1 ? '' : 's'}. '
              'It cannot be undone.',
              key: const Key('server-delete-text'),
            ),
            if (info.items > 0)
              FCheckbox(
                key: const Key('server-delete-backup'),
                value: backup,
                onChange: (v) => setLocal(() => backup = v),
                label: Text(
                  'Save a backup first (${SpaceCatalog.backupWhere})',
                ),
              ),
            if (info.items > 0 && backup && SpaceCatalog.backupNote.isNotEmpty)
              Text(
                SpaceCatalog.backupNote,
                key: const Key('server-delete-backup-note'),
                style: tokensOf(ctx).type.captionStyle,
              ),
            if (info.items > 0 && !backup)
              Text(
                'Warning: without a backup the items are gone for good.',
                key: const Key('server-delete-nobackup'),
                style: tokensOf(ctx).type.captionStyle,
              ),
            field(
              key: const Key('server-delete-name'),
              controller: typed,
              autofocus: true,
              label: 'Type "${info.name}" to confirm',
              error: error,
              onChange: (_) => setLocal(() {}),
              onSubmit: (_) => submit(),
            ),
            // Enabled only once the typed name matches exactly.
            FButton(
              key: const Key('server-delete-go'),
              mainAxisSize: MainAxisSize.min,
              onPress: match && !busy ? submit : null,
              child: Text(busy ? 'Deleting…' : 'Delete from server'),
            ),
          ],
        );
      },
    ),
    actions: [const CancelButton()],
  );
}

/// Confirms removing the workspaces that are not on the server from this
/// device. The server is asked again first: only workspaces missing from a
/// successful, complete listing are offered, each with its count of changes
/// never synced, and exactly those listed are removed.
Future<void> showRemoveGoneDialog(BuildContext context, AppState state) async {
  final list = await state.confirmGone();
  if (!context.mounted) return;
  if (list == null || list.isEmpty) {
    showFToast(
      context: context,
      title: Text(
        list == null
            ? 'Could not check the server; nothing was removed.'
            : 'Nothing to remove: the server lists every workspace.',
      ),
    );
    return;
  }
  if (state.goneSuspect) {
    // The listing lacks every server-backed workspace: the server may have
    // lost its data (or been wiped), and these copies may be the only ones.
    return showAppDialog(
      context,
      title: 'The server lists none of your other workspaces',
      content: const EmptyState(
        'Nothing was removed. The server may have lost its data, and the '
        'copies on this device may be the last ones. Check the server first. '
        'If you are sure, remove a single workspace from its own row.',
        key: Key('remove-gone-suspect'),
        error: true,
      ),
      actions: [const CancelButton()],
    );
  }
  final counts = {for (final sp in list) sp.id: await state.unsyncedIn(sp.id)};
  final totals = {
    for (final sp in list) sp.id: await state.localItemsIn(sp.id),
  };
  if (!context.mounted) return;
  final unsynced = counts.values.fold<int>(0, (a, b) => a + b);
  final names = list
      .map(
        (sp) =>
            '${sp.name} (${totals[sp.id]} item${totals[sp.id] == 1 ? '' : 's'}'
            '${counts[sp.id] == 0 ? '' : ', ${counts[sp.id]} not synced'})',
      )
      .join(', ');
  final ids = [for (final sp in list) sp.id];
  return showAppDialog(
    context,
    title: 'Remove ${list.length} from this device?',
    content: Text(
      'Not on the server any more: $names. The local copies on this device '
      'are deleted; if the server lost its data they may be the last '
      'copies. Nothing on the server is touched.'
      '${unsynced == 0 ? '' : ' Warning: $unsynced item${unsynced == 1 ? ' has' : 's have'} changes that were never synced and will be lost.'}',
      key: const Key('remove-gone-text'),
    ),
    actions: [
      const CancelButton(),
      ActionButton(
        'Remove ${list.length}',
        key: const Key('remove-gone-confirm'),
        onPress: (ctx) async {
          Navigator.of(ctx).pop();
          await state.removeGoneSpaces(ids);
        },
      ),
    ],
  );
}
