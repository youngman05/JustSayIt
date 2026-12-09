import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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

Finder get _restoreButton => find.widgetWithText(OutlinedButton, '撤回上次输入');

String _editorText(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField)).controller!.text;

Future<void> _showHome(
    WidgetTester tester, _FakeConnectionController controller,
    {double width = 360}) async {
  tester.view.physicalSize = Size(width * 3, 2700);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(JustSayItApp(controller: controller));
}

void main() {
  testWidgets(
      'clears only after ACK and restores original text without sending',
      (tester) async {
    final controller = _FakeConnectionController();
    await _showHome(tester, controller);
    const text = '  保留原始文本\n以及换行  ';

    await tester.enterText(find.byType(TextField), text);
    await tester.pump();
    await tester.ensureVisible(find.text('发送到电脑'));
    await tester.tap(find.text('发送到电脑'));
    await tester.pump();
    expect(_editorText(tester), text);
    expect(controller.sentTexts, <String>[text]);
    expect(find.text('正在发送…'), findsOneWidget);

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
    await tester.ensureVisible(find.text('发送到电脑'));
    await tester.tap(find.text('发送到电脑'));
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
    await tester.ensureVisible(find.text('发送到电脑'));
    await tester.tap(find.text('发送到电脑'));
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
      await tester.ensureVisible(find.text('发送到电脑'));
      await tester.tap(find.text('发送到电脑'));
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
    await tester.ensureVisible(find.text('发送到电脑'));
    await tester.tap(find.text('发送到电脑'));
    controller.failSending();
    await tester.pump();
    expect(_editorText(tester), '发送失败的草稿');
    expect(tester.widget<OutlinedButton>(_restoreButton).onPressed, isNull);
  });

  testWidgets('shows one return switch and pairing inside connection settings',
      (tester) async {
    final controller = _FakeConnectionController();
    await _showHome(tester, controller);
    expect(find.byType(Switch), findsOneWidget);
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
