import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:just_say_it_mobile/auto_send_text_field.dart';

void main() {
  for (final action in <TextInputAction>[
    TextInputAction.send,
    TextInputAction.done,
  ]) {
    testWidgets('submits $action only when enabled and keeps focus',
        (tester) async {
      final controller = TextEditingController();
      final focusNode = FocusNode();
      var sends = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AutoSendTextField(
            controller: controller,
            focusNode: focusNode,
            keyboardSend: true,
            onSend: () => sends++,
          ),
        ),
      ));
      expect(tester.widget<TextField>(find.byType(TextField)).textInputAction,
          TextInputAction.send);
      await tester.enterText(find.byType(TextField), '第一行\n第二行');
      await tester.pump(const Duration(seconds: 5));
      expect(sends, 0);
      tester.testTextInput.updateEditingValue(const TextEditingValue(
        text: '第一行\n第二行',
        selection: TextSelection.collapsed(offset: 7),
        composing: TextRange(start: 4, end: 7),
      ));
      await tester.pump();
      tester.testTextInput.updateEditingValue(const TextEditingValue(
        text: '第一行\n第二行',
        selection: TextSelection.collapsed(offset: 7),
      ));
      await tester.pump(const Duration(seconds: 5));
      expect(sends, 0);
      await tester.testTextInput.receiveAction(action);
      await tester.pump();
      expect(sends, 1);
      expect(focusNode.hasFocus, isTrue);
      expect(controller.text, '第一行\n第二行');
      await tester.pumpWidget(const SizedBox());
      controller.dispose();
      focusNode.dispose();
    });
  }

  testWidgets('keeps multiline input without keyboard-triggered sending',
      (tester) async {
    final controller = TextEditingController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AutoSendTextField(controller: controller),
        ),
      ),
    );

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.textInputAction, TextInputAction.newline);
    expect(field.keyboardType, TextInputType.multiline);
    expect(field.onSubmitted, isNull);
    await tester.enterText(find.byType(TextField), '第一行\n第二行');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(controller.text, '第一行\n第二行');

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}
