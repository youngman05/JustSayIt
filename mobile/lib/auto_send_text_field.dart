import 'package:flutter/material.dart';

/// Multiline phone editor. Sending is always an explicit app button action.
class AutoSendTextField extends StatelessWidget {
  const AutoSendTextField({required this.controller, super.key});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      minLines: 5,
      maxLines: 10,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.newline,
      style:
          const TextStyle(fontSize: 16, height: 1.6, color: Color(0xff173e3c)),
      decoration: const InputDecoration(
        border: InputBorder.none,
        hintText: '在这里输入，\n或使用键盘的语音输入…',
        hintStyle: TextStyle(color: Color(0xffa3ada5)),
        contentPadding: EdgeInsets.zero,
      ),
    );
  }
}
