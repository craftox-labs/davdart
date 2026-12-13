import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'comments_section.dart' show MentionSuggestions, mentionAt;
import 'parts.dart';
import 'theme.dart';

List<String> _none() => const [];

/// The one text-entry-plus-send box of the app (the comment composer, the
/// comment editor, the Inbox capture box and the capture dialog). A field that
/// starts [minLines] tall and grows to [maxLines], then scrolls; the button
/// sits on the field's row at the right, centred on it as the field grows. Typing `@` offers [mentionNames]. Ctrl/Cmd+Enter sends; with
/// [enterSends] a plain Enter does too (Shift+Enter breaks the line). Nothing
/// is sent while the text is blank; the field clears once [onSubmit] answers
/// true (not when [clearOnSend] is off, the editor of an existing comment).
///
/// The caller owns [controller] when it passes one. Without [submitLabel]
/// there is no button (a dialog's own actions send).
class Composer extends StatefulWidget {
  const Composer({
    super.key,
    required this.fieldKey,
    required this.hint,
    required this.onSubmit,
    this.submitLabel,
    this.sendKey,
    this.controller,
    this.initialText = '',
    this.onChanged,
    this.minLines = 1,
    this.maxLines = 6,
    this.enterSends = false,
    this.clearOnSend = true,
    this.autofocus = false,
    this.mentionNames = _none,
    this.mentionLeadingOnly = false,
    this.mentionKeyPrefix = 'mention',
    this.onCancel,
    this.cancelKey,
  });

  /// The key of the text field itself.
  final Key fieldKey;
  final String hint;

  /// Sends the trimmed text; true when it was saved.
  final Future<bool> Function(String text) onSubmit;
  final String? submitLabel;
  final Key? sendKey;
  final TextEditingController? controller;
  final String initialText;

  /// Called with the text after every change (a draft keeper).
  final ValueChanged<String>? onChanged;
  final int minLines;
  final int maxLines;
  final bool enterSends;
  final bool clearOnSend;
  final bool autofocus;

  /// The names `@` completes to, read only once an `@` is typed (the roster
  /// loads on first read); [mentionLeadingOnly] limits it to a leading
  /// `@name` (the capture box addresses a whole item to one recipient).
  final List<String> Function() mentionNames;
  final bool mentionLeadingOnly;
  final String mentionKeyPrefix;

  /// Shows a Cancel button before the send button.
  final VoidCallback? onCancel;
  final Key? cancelKey;

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  late final TextEditingController _controller =
      widget.controller ?? TextEditingController(text: widget.initialText);
  final _focus = FocusNode();
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_changed);
  }

  @override
  void dispose() {
    _controller.removeListener(_changed);
    if (widget.controller == null) _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _changed() {
    widget.onChanged?.call(_controller.text);
    setState(() {});
  }

  ({int start, String prefix})? get _mention {
    final m = mentionAt(_controller.text, _controller.selection.baseOffset);
    if (m == null || (widget.mentionLeadingOnly && m.start != 0)) return null;
    return m;
  }

  List<String> get _suggestions {
    final m = _mention;
    if (m == null) return const [];
    return [
      for (final n in widget.mentionNames())
        if (n.startsWith(m.prefix) && n != m.prefix) n,
    ].take(5).toList();
  }

  void _pick(String name) {
    final m = _mention;
    if (m == null) return;
    final text = _controller.text;
    final cursor = _controller.selection.baseOffset;
    final end = cursor < 0 || cursor > text.length ? text.length : cursor;
    final next = '${text.substring(0, m.start)}@$name ${text.substring(end)}';
    _controller.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: m.start + name.length + 2),
    );
    _focus.requestFocus();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _busy) return;
    _busy = true;
    final ok = await widget.onSubmit(text);
    _busy = false;
    // Cleared only when written and not typed over meanwhile: a failed
    // request keeps its text.
    if (ok &&
        mounted &&
        widget.clearOnSend &&
        _controller.text.trim() == text) {
      _controller.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final names = _suggestions;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          spacing: t.space.inlineGap,
          children: [
            Expanded(
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(
                    LogicalKeyboardKey.enter,
                    control: true,
                  ): _send,
                  const SingleActivator(LogicalKeyboardKey.enter, meta: true):
                      _send,
                  if (widget.enterSends)
                    const SingleActivator(LogicalKeyboardKey.enter): _send,
                },
                child: field(
                  key: widget.fieldKey,
                  controller: _controller,
                  focusNode: _focus,
                  autofocus: widget.autofocus,
                  hint: widget.hint,
                  minLines: widget.minLines,
                  maxLines: widget.maxLines,
                  // The soft keyboard's action: send for a capture box, a new
                  // line for a comment.
                  textInputAction: widget.enterSends
                      ? TextInputAction.done
                      : TextInputAction.newline,
                  onSubmit: widget.enterSends ? (_) => _send() : null,
                ),
              ),
            ),
            if (widget.onCancel != null)
              FButton(
                key: widget.cancelKey,
                variant: FButtonVariant.outline,
                mainAxisSize: MainAxisSize.min,
                onPress: widget.onCancel,
                child: const Text('Cancel'),
              ),
            if (widget.submitLabel != null)
              ActionButton(
                widget.submitLabel!,
                key: widget.sendKey,
                onPress: (_) => _send(),
              ),
          ],
        ),
        if (names.isNotEmpty)
          MentionSuggestions(
            names: names,
            onPick: _pick,
            keyPrefix: widget.mentionKeyPrefix,
          ),
      ],
    );
  }
}
