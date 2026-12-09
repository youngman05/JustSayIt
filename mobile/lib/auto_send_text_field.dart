import 'package:flutter/material.dart';

/// Multiline editor with optional explicit keyboard submission.
class AutoSendTextField extends StatelessWidget {
  const AutoSendTextField({
    required this.controller,
    this.keyboardSend = false,
    this.onSend,
    this.focusNode,
    this.minLines = 5,
    this.maxLines = 10,
    super.key,
  });

  final TextEditingController controller;
  final bool keyboardSend;
  final VoidCallback? onSend;
  final FocusNode? focusNode;
  final int minLines;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      focusNode: focusNode,
      minLines: minLines,
      maxLines: maxLines,
      keyboardType: TextInputType.multiline,
      textInputAction:
          keyboardSend ? TextInputAction.send : TextInputAction.newline,
      // Override the default completion behavior so repeated submissions keep
      // the editor focused and the keyboard available.
      onEditingComplete: keyboardSend ? () {} : null,
      onSubmitted: keyboardSend ? (_) => onSend?.call() : null,
      style:
          const TextStyle(fontSize: 17, height: 1.55, color: Color(0xff202d29)),
      decoration: const InputDecoration(
        border: InputBorder.none,
        hintText: '想说的话，\n从这里开始…',
        hintStyle: TextStyle(color: Color(0xffa0aaa2)),
        contentPadding: EdgeInsets.zero,
      ),
    );
  }
}
