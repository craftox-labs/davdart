import 'package:davdart/davdart.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../state/app_state.dart';
import 'parts.dart';
import 'theme.dart';

/// Moves a note to Personal, a project or a folder of this Space. Folders
/// the note cannot go into (itself and what is under it) are left out.
Future<void> showMoveFolderDialog(
  BuildContext context,
  AppState state,
  Note note,
) {
  final parentUid = state.tree.find(note.uid)?.parent?.note.uid;
  final personal = state.personalContainer;
  // No container yet: an editable Space creates one on the move; a
  // read-only Space's Personal is the top level.
  final canCreatePersonal = personal == null && state.editable;
  Future<void> move(String? target) async {
    final ok = await state.moveNote(note.uid, target);
    if (!ok && context.mounted) {
      showFToast(
        context: context,
        title: Text('Could not move "${note.summary}" there'),
      );
    }
  }

  final atPersonal = personal != null
      ? parentUid == personal.uid
      : (!canCreatePersonal && parentUid == null);
  return _showFolderTargets(
    context,
    state,
    title: 'Move "${note.summary}" to…',
    parentUid: parentUid,
    canInto: (uid) => state.tree.canMove(note.uid, uid),
    // A project moved into Personal stops being a project: not offered.
    personalEnabled: !atPersonal && !state.projectIndex.isProject(note.uid),
    onFolder: move,
    onPersonal: () async {
      await move(personal?.uid ?? await state.ensurePersonalContainer());
    },
  );
}

/// Picks the folder a new item is created under, with the Move dialog's list
/// (Personal, projects, folders) and a "New folder here" row that makes a
/// folder under [current] and picks it. [onPick] gets the folder uid, or
/// null with `personal` true for Personal's top.
Future<void> showFolderDestinationPicker(
  BuildContext context,
  AppState state, {
  required String? current,
  required void Function(String? uid, {required bool personal}) onPick,
}) {
  final personal = state.personalContainer;
  return _showFolderTargets(
    context,
    state,
    title: 'Create in…',
    parentUid: null,
    canInto: (_) => true,
    personalEnabled: true,
    onFolder: (uid) async => onPick(uid, personal: false),
    onPersonal: () async => onPick(personal?.uid, personal: true),
    onNewFolder: state.editable
        ? () async {
            final name = await _askFolderName(context);
            if (name == null) return;
            final uid = await state.addFolder(
              name,
              // No folder chosen means Personal's top: its container.
              parentUid: current ?? await state.ensurePersonalContainer(),
              open: false,
            );
            if (uid != null) {
              onPick(uid, personal: false);
            }
          }
        : null,
  );
}

Future<String?> _askFolderName(BuildContext context) {
  final name = TextEditingController();
  return showAppDialog<String>(
    context,
    title: 'New folder',
    width: tokensOf(context).sizes.dialogStandard,
    content: Builder(
      builder: (ctx) => field(
        key: const Key('dest-folder-name'),
        controller: name,
        autofocus: true,
        hint: 'Name',
        onSubmit: (_) {
          if (name.text.trim().isNotEmpty) {
            Navigator.of(ctx).pop(name.text.trim());
          }
        },
      ),
    ),
    actions: [
      ActionButton(
        'Create',
        key: const Key('dest-folder-add'),
        onPress: (ctx) {
          if (name.text.trim().isNotEmpty) {
            Navigator.of(ctx).pop(name.text.trim());
          }
        },
      ),
    ],
  );
}

Future<void> _showFolderTargets(
  BuildContext context,
  AppState state, {
  required String title,
  required String? parentUid,
  required bool Function(String uid) canInto,
  required bool personalEnabled,
  required Future<void> Function(String? uid) onFolder,
  required Future<void> Function() onPersonal,
  Future<void> Function()? onNewFolder,
}) {
  final personal = state.personalContainer;
  final projects = state.projectsByRecent.where((p) => canInto(p.uid)).toList();
  final projectUids = {for (final p in state.projectsByRecent) p.uid};
  final targets = <(String?, String, int)>[];
  void collect(List<NoteNode> nodes, int depth) {
    for (final n in nodes) {
      if (!isPersonalContainer(n.note) &&
          !isProjectsContainer(n.note) &&
          !projectUids.contains(n.note.uid) &&
          AppState.isFolder(n.note) &&
          canInto(n.note.uid)) {
        targets.add((n.note.uid, n.note.summary, depth));
      }
      collect(n.children, depth + 1);
    }
  }

  collect(state.tree.roots, 0);
  return showAppDialog(
    context,
    title: title,
    width: tokensOf(context).sizes.dialogCompact,
    content: Builder(
      builder: (ctx) {
        final t = tokensOf(ctx);
        Widget row(
          String? uid,
          String label,
          int depth,
          IconData icon, {
          String? keyName,
          bool? enabled,
          Future<void> Function()? onPress,
        }) => Padding(
          padding: EdgeInsets.only(left: depth * t.space.lg),
          child: FItem(
            key: Key('move-folder-${keyName ?? uid ?? 'top'}'),
            enabled: enabled ?? uid != parentUid,
            prefix: Icon(icon, size: t.icons.lg),
            title: Text(label, overflow: TextOverflow.ellipsis),
            onPress: () {
              Navigator.of(ctx).pop();
              if (onPress != null) {
                onPress();
              } else {
                onFolder(uid);
              }
            },
          ),
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (onNewFolder != null)
              row(
                null,
                'New folder here',
                0,
                FLucideIcons.folderPlus,
                keyName: 'new',
                enabled: true,
                onPress: onNewFolder,
              ),
            // Personal is the real container (created on the move when it is
            // missing); its row stays hidden from folder/project targets.
            row(
              personal?.uid,
              'Personal',
              0,
              FLucideIcons.arrowUpToLine,
              keyName: 'personal',
              enabled: personalEnabled,
              onPress: onPersonal,
            ),
            for (final p in projects)
              row(
                p.uid,
                p.summary.isEmpty ? 'Untitled' : p.summary,
                0,
                FLucideIcons.folderKanban,
              ),
            for (final (uid, label, depth) in targets)
              row(uid, label, depth, FLucideIcons.folder),
          ],
        );
      },
    ),
    actions: const [],
  );
}
