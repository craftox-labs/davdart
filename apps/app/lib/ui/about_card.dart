import 'package:flutter/widgets.dart';

import 'markdown_lite.dart';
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
    this.editable = true,
    this.keyPrefix = 'about',
    this.collapsible = false,
  });

  final String text;
  final Future<void> Function(String text) onSave;
  final bool editable;

  /// Prefix of the keys of the card's parts (`-text`, `-edit`, `-field`,
  /// `-save`, `-cancel`, `-placeholder`).
  final String keyPrefix;

  /// The card starts collapsed to its header and toggles (the phone).
  final bool collapsible;

  @override
  State<AboutCard> createState() => _AboutCardState();
}

class _AboutCardState extends State<AboutCard> {
  static const _placeholder = 'Add a description';

  final _controller = TextEditingController();
  late bool _shut = widget.collapsible;
  bool _editing = false;
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _start() {
    _controller.text = widget.text;
    setState(() {
      _editing = true;
      _shut = false;
    });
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
      title: 'About',
      collapsed: _shut,
      onToggle: widget.collapsible
          ? () => setState(() => _shut = !_shut)
          : null,
      action: widget.editable && !_editing && !_shut
          ? EditAction(key: Key('$p-edit'), onPress: _start)
          : null,
      children: [
        if (_editing) ...[
          field(
            key: Key('$p-field'),
            controller: _controller,
            autofocus: true,
            hint: '${_placeholder} (${'Markdown is supported'})',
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
            _placeholder,
            key: Key('$p-placeholder'),
            style: t.type.bodyStyle.copyWith(color: t.muted),
          )
        else
          KeyedSubtree(key: Key('$p-text'), child: MarkdownLite(text)),
      ],
    );
  }
}
