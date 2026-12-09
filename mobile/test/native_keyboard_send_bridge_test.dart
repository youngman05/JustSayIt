import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:just_say_it_mobile/native_keyboard_send_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('justsayit/keyboard_send');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<void> notify([String method = 'submit']) async {
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(MethodCall(method)),
      (_) {},
    );
  }

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    channel.setMethodCallHandler(null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('only enabled explicit native submissions invoke the handler', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    var sends = 0;
    final bridge = NativeKeyboardSendBridge(onSend: () => sends++);

    await notify();
    expect(sends, 0);
    await bridge.setEnabled(true);
    await notify('textChanged');
    expect(sends, 0);
    await notify();
    expect(sends, 1);
    await bridge.setEnabled(false);
    await notify();
    expect(sends, 1);
    expect(calls.map((call) => call.method), everyElement('setEnabled'));
    expect(calls.map((call) => call.arguments), <bool>[true, false]);
    await bridge.dispose();
    expect(calls.last.arguments, isFalse);
  });

  test('rapid focus changes are serialized and immediately gate callbacks',
      () async {
    final pendingEnable = Completer<void>();
    final values = <bool>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      values.add(call.arguments as bool);
      if (call.arguments == true) await pendingEnable.future;
      return null;
    });
    var sends = 0;
    final bridge = NativeKeyboardSendBridge(onSend: () => sends++);
    final enable = bridge.setEnabled(true);
    final disable = bridge.setEnabled(false);
    await Future<void>.delayed(Duration.zero);
    expect(values, <bool>[true]);
    await notify();
    expect(sends, 0);
    pendingEnable.complete();
    await Future.wait(<Future<void>>[enable, disable]);
    expect(values, <bool>[true, false]);
    await bridge.dispose();
    await bridge.setEnabled(true);
    expect(values, <bool>[true, false, false]);
  });

  test('missing native plugin keeps the bridge safe to disable and dispose',
      () async {
    final bridge = NativeKeyboardSendBridge();
    await bridge.setEnabled(true);
    await bridge.setEnabled(false);
    await bridge.dispose();
  });

  test('other platforms do not install or call an Android handler', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    final bridge = NativeKeyboardSendBridge();
    expect(bridge.isSupported, isFalse);
    await bridge.setEnabled(true);
    await bridge.dispose();
    expect(calls, isEmpty);
  });
}
