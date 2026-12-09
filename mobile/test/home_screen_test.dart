import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:just_say_it_mobile/connection_controller.dart';
import 'package:just_say_it_mobile/main.dart';
import 'package:just_say_it_mobile/saved_server.dart';

class _FakeConnectionController extends ConnectionController {
  _FakeConnectionController({this.paired = true})
      : super(bluetoothStateChanges: const Stream<bool>.empty());

  final bool paired;
  final sentTexts = <String>[];
  String? _ackId;
  String? _ackContent;
  bool _sending = false;
  int reconnects = 0;

  @override
  ConnectionStatus get status =>
      paired ? ConnectionStatus.connected : ConnectionStatus.disconnected;

  @override
  bool get isConnected => paired;

  @override
  SavedServer? get server => paired
      ? const SavedServer(
          token: 'test-token',
          deviceId: 'test-pc',
          name: '我的电脑',
          bluetoothAddress: '00:11:22:33:44:55',
        )
      : null;

  @override
  bool get isSending => _sending;

  @override
  String? get lastAckedMessageId => _ackId;

  @override
  String? get lastAckedContent => _ackContent;

  @override
  bool sendText(String content) {
    if (_sending) return false;
    sentTexts.add(content);
    _sending = true;
    notifyListeners();
    return true;
  }

  void acknowledge(String text) {
    _ackId = 'ack-${sentTexts.length}';
    _ackContent = text;
    _sending = false;
    notifyListeners();
  }

  void failSending() {
    _sending = false;
    notifyListeners();
  }

  @override
  Future<void> connect() async {
    reconnects++;
  }
}

Finder get _sendButton => find.byKey(const ValueKey('send-to-computer'));

Finder get _restoreButton => find.widgetWithText(OutlinedButton, '撤回上次输入');

String _editorText(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField)).controller!.text;

Future<void> _showHome(
    WidgetTester tester, _FakeConnectionController controller,
    {double width = 360, double height = 900}) async {
  tester.view.physicalSize = Size(width * 3, height * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(JustSayItApp(controller: controller));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('keyboard sending is explicit, guarded, and independent of Enter',
      (tester) async {
    final controller = _FakeConnectionController();
    await _showHome(tester, controller);
    controller.setKeyboardSend(true);
    controller.setAutoEnter(false);
    await tester.pump();
    await tester.enterText(find.byType(TextField), '键盘发送');
    await tester.pump(const Duration(seconds: 5));
    expect(controller.sentTexts, isEmpty);
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(controller.sentTexts, <String>['键盘发送']);
    expect(controller.autoEnter, isFalse);
    expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isTrue);
    controller.acknowledge('键盘发送');
    await tester.pump();
    expect(_editorText(tester), isEmpty);
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    expect(controller.sentTexts.length, 1);
    controller.setKeyboardSend(false);
    await tester.pump();
    await tester.enterText(find.byType(TextField), '保留\n换行');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(controller.sentTexts.length, 1);
    expect(_editorText(tester), '保留\n换行');
  });

  testWidgets('native keyboard submissions use the same guarded send path',
      (tester) async {
    const channel = MethodChannel('justsayit/keyboard_send');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final enabled = <bool>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      enabled.add(call.arguments as bool);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> submit() async {
      await messenger.handlePlatformMessage(channel.name,
          channel.codec.encodeMethodCall(const MethodCall('submit')), (_) {});
      await tester.pump();
    }

    final controller = _FakeConnectionController();
    await _showHome(tester, controller);
    controller.setKeyboardSend(true);
    await tester.pump();
    await tester.enterText(find.byType(TextField), '原生确认');
    await tester.pump();
    expect(enabled.last, isTrue);
    await submit();
    await submit();
    expect(controller.sentTexts, <String>['原生确认']);
    controller.acknowledge('原生确认');
    await tester.pump();
    await tester.enterText(find.byType(TextField), '仍在编辑');
    controller.setKeyboardSend(false);
    await tester.pump();
    expect(enabled.last, isFalse);
    await submit();
    expect(controller.sentTexts.length, 1);
    expect(_editorText(tester), '仍在编辑');
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('keyboard action does not send while disconnected',
      (tester) async {
    final controller = _FakeConnectionController(paired: false);
    await _showHome(tester, controller);
    controller.setKeyboardSend(true);
    await tester.pump();
    await tester.enterText(find.byType(TextField), '离线草稿');
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    expect(controller.sentTexts, isEmpty);
    expect(_editorText(tester), '离线草稿');
  });

  for (final (width, height, keyboardHeight) in <(double, double, double)>[
    (320, 640, 360),
    (360, 800, 440),
    (412, 900, 510),
  ]) {
    testWidgets('send stays beside long input above keyboard at $width',
        (tester) async {
      final controller = _FakeConnectionController();
      await _showHome(tester, controller, width: width, height: height);
      final initialButtonSize = tester.getSize(_sendButton);
      await tester.enterText(find.byType(TextField), '短文');
      tester.view.viewInsets = FakeViewPadding(bottom: keyboardHeight * 3);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      final shortEditorHeight = tester.getSize(find.byType(TextField)).height;
      final longText = List.filled(80, '这是一段较长的语音输入内容。').join('\n');
      await tester.enterText(find.byType(TextField), longText);
      await tester.pumpAndSettle();
      final button = tester.getRect(_sendButton);
      final editor = tester.getRect(find.byType(TextField));
      expect(button.size, initialButtonSize);
      expect(editor.height, greaterThan(shortEditorHeight));
      expect(button.left, greaterThan(editor.right));
      expect(button.top, closeTo(editor.top, 1));
      expect(button.top, greaterThanOrEqualTo(52));
      expect(button.bottom, lessThanOrEqualTo(height - keyboardHeight));
      expect(_sendButton.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(_sendButton);
      await tester.pump();
      expect(controller.sentTexts, <String>[longText]);
      expect(
          tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
          isTrue);
    });
  }

  for (final scale in <double>[1.0, 1.5, 2.0]) {
    testWidgets(
        'large text and very high keyboard keep send reachable at $scale',
        (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final controller = _FakeConnectionController();
      await _showHome(tester, controller, width: 320, height: 640);
      await tester.enterText(find.byType(TextField), '短文');
      tester.view.viewInsets = const FakeViewPadding(bottom: 1284);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byType(TextField), List.filled(100, '较长的内容').join('\n'));
      await tester.pumpAndSettle();
      final button = tester.getRect(_sendButton);
      expect(button.size, const Size(64, 112));
      expect(button.bottom, lessThanOrEqualTo(212));
      expect(_sendButton.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.drag(find.byKey(const ValueKey('send-preferences')),
          const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(tester.getRect(_sendButton), button);
      expect(_sendButton.hitTestable(), findsOneWidget);
    });
  }

  testWidgets(
      'clears only after ACK and restores original text without sending',
      (tester) async {
    final controller = _FakeConnectionController();
    await _showHome(tester, controller);
    const text = '  保留原始文本\n以及换行  ';

    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
    await tester.ensureVisible(_sendButton);
    await tester.tap(_sendButton);
    await tester.pump();
    expect(_editorText(tester), text);
    expect(controller.sentTexts, <String>[text]);
    expect(find.text('发送中'), findsOneWidget);

    controller.acknowledge(text);
    await tester.pump();
    expect(_editorText(tester), isEmpty);
    expect(tester.widget<OutlinedButton>(_restoreButton).onPressed, isNotNull);

    await tester.ensureVisible(_restoreButton);
    await tester.tap(_restoreButton);
    await tester.pump();
    expect(_editorText(tester), text);
    expect(controller.sentTexts, <String>[text]);
    expect(tester.widget<OutlinedButton>(_restoreButton).onPressed, isNull);
  });

  testWidgets('ACK does not clear or replace a newer draft', (tester) async {
    final controller = _FakeConnectionController();
    await _showHome(tester, controller);
    await tester.enterText(find.byType(TextField), '上次发送');
    await tester.pump();
    await tester.ensureVisible(_sendButton);
    await tester.tap(_sendButton);
    await tester.enterText(find.byType(TextField), '新的草稿');
    await tester.pump();

    controller.acknowledge('上次发送');
    await tester.pump();
    expect(_editorText(tester), '新的草稿');
    expect(tester.widget<OutlinedButton>(_restoreButton).onPressed, isNull);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(tester.widget<OutlinedButton>(_restoreButton).onPressed, isNull);
  });

  testWidgets('protects a new draft and enables undo when it becomes empty',
      (tester) async {
    final controller = _FakeConnectionController();
    await _showHome(tester, controller);
    await tester.enterText(find.byType(TextField), '已发送');
    await tester.pump();
    await tester.ensureVisible(_sendButton);
    await tester.tap(_sendButton);
    controller.acknowledge('已发送');
    await tester.pump();
    await tester.enterText(find.byType(TextField), '正在写');
    await tester.pump();
    expect(tester.widget<OutlinedButton>(_restoreButton).onPressed, isNull);

    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(tester.widget<OutlinedButton>(_restoreButton).onPressed, isNotNull);
    await tester.ensureVisible(_restoreButton);
    await tester.tap(_restoreButton);
    await tester.pump();
    expect(_editorText(tester), '已发送');
  });

  testWidgets('keeps the latest cleared submission and consumes undo',
      (tester) async {
    final controller = _FakeConnectionController();
    await _showHome(tester, controller);
    for (final text in <String>['第一条', '第二条']) {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
      await tester.ensureVisible(_sendButton);
      await tester.tap(_sendButton);
      controller.acknowledge(text);
      await tester.pump();
    }
    await tester.ensureVisible(_restoreButton);
    await tester.tap(_restoreButton);
    await tester.pump();
    expect(_editorText(tester), '第二条');
    expect(controller.sentTexts.length, 2);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(tester.widget<OutlinedButton>(_restoreButton).onPressed, isNull);
  });

  testWidgets('failed sends keep text and do not enable undo', (tester) async {
    final controller = _FakeConnectionController();
    await _showHome(tester, controller);
    await tester.enterText(find.byType(TextField), '发送失败的草稿');
    await tester.pump();
    await tester.ensureVisible(_sendButton);
    await tester.tap(_sendButton);
    controller.failSending();
    await tester.pump();
    expect(_editorText(tester), '发送失败的草稿');
    expect(tester.widget<OutlinedButton>(_restoreButton).onPressed, isNull);
  });

  testWidgets('shows two independent send switches and pairing in settings',
      (tester) async {
    final controller = _FakeConnectionController();
    await _showHome(tester, controller);
    expect(find.byType(Switch), findsNWidgets(2));
    expect(find.text('键盘确认即发送'), findsOneWidget);
    expect(find.text('发送后自动回车'), findsOneWidget);
    expect(find.text('自动发送'), findsNothing);
    expect(find.byIcon(Icons.qr_code_scanner_rounded), findsNothing);
    await tester.tap(find.byTooltip('连接设置'));
    await tester.pumpAndSettle();
    expect(find.text('重新扫码配对'), findsOneWidget);
    expect(find.text('手动连接'), findsNothing);
    expect(find.textContaining('192.0.'), findsNothing);
    await tester.tap(find.text('重新连接'));
    await tester.pumpAndSettle();
    expect(controller.reconnects, 1);
  });

  testWidgets('offers first pairing and fits a narrow screen', (tester) async {
    await _showHome(tester, _FakeConnectionController(paired: false),
        width: 320);
    expect(find.text('连接电脑'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('连接电脑'));
    await tester.pumpAndSettle();
    expect(find.text('扫描电脑二维码'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
