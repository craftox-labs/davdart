import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'parts.dart';
import 'section_card.dart';
import 'theme.dart';

/// The About card: a titled card with the description text and, when
/// [editable], an Edit button that turns the text into an inline multi-line
/// field with Save and Cancel. [onSave] gets the new text; the card shows the
/// saved text as soon as the caller's [text] changes. Shared by the pages that
/// describe themselves (the workspace Overview now, a project later).
class AboutCard extends StatefulWidget {
  const AboutCard({
    super.key,
    required this.text,
    required this.onSave,
    this.title = 'About',
    this.placeholder = 'Add a description',
    this.editable = true,
    this.keyPrefix = 'about',
  });

  final String text;
  final Future<void> Function(String text) onSave;
  final String title;
  final String placeholder;
  final bool editable;

  /// Prefix of the keys of the card's parts (`-text`, `-edit`, `-field`,
  /// `-save`, `-cancel`, `-placeholder`).
  final String keyPrefix;

  @override
  State<AboutCard> createState() => _AboutCardState();
}

class _AboutCardState extends State<AboutCard> {
  final _controller = TextEditingController();
  bool _editing = false;
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _start() {
    _controller.text = widget.text;
    setState(() => _editing = true);
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.onSave(_controller.text);
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _editing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final p = widget.keyPrefix;
    final text = widget.text.trim();
    return SectionCard(
      key: Key(p),
      title: widget.title,
      roomy: true,
      action: widget.editable && !_editing
          ? FButton(
              key: Key('$p-edit'),
              variant: FButtonVariant.ghost,
              size: FButtonSizeVariant.xs,
              mainAxisSize: MainAxisSize.min,
              prefix: const Icon(FLucideIcons.pencil),
              onPress: _start,
              child: const Text('Edit'),
            )
          : null,
      children: [
        if (_editing) ...[
          field(
            key: Key('$p-field'),
            controller: _controller,
            autofocus: true,
            hint: widget.placeholder,
            minLines: 3,
            maxLines: 8,
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: t.space.inlineGap,
            children: [
              CancelButton(
                key: Key('$p-cancel'),
                onPress: _saving
                    ? null
                    : () => setState(() => _editing = false),
              ),
              ActionButton(
                'Save',
                key: Key('$p-save'),
                onPress: (_) => _save(),
              ),
            ],
          ),
        ] else if (text.isEmpty)
          Text(
            widget.placeholder,
            key: Key('$p-placeholder'),
            style: t.type.bodyStyle.copyWith(color: t.muted),
          )
        else
          Text(text, key: Key('$p-text'), style: t.type.bodyStyle),
      ],
    );
  }
}
