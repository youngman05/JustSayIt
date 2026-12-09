import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:just_say_it_mobile/auto_send_text_field.dart';

void main() {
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
