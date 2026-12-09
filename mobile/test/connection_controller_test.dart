import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:just_say_it_mobile/bluetooth_transport.dart';
import 'package:just_say_it_mobile/connection_controller.dart';
import 'package:just_say_it_mobile/saved_server.dart';

const _server = SavedServer(
  token: 'test-pairing-token',
  deviceId: 'test-desktop',
  bluetoothAddress: '02:AA:BB:CC:DD:01',
  bluetoothChannel: 12,
  name: '我的电脑',
);

class _FakeStore extends SavedServerStore {
  SavedServer? savedServer = _server;
  bool autoEnter = true;
  bool keyboardSend = false;

  @override
  Future<SavedServer?> load() async => savedServer;

  @override
  Future<void> save(SavedServer server) async => savedServer = server;

  @override
  Future<void> clear() async => savedServer = null;

  @override
  Future<bool> loadAutoEnter() async => autoEnter;

  @override
  Future<void> saveAutoEnter(bool enabled) async => autoEnter = enabled;

  @override
  Future<bool> loadKeyboardSend() async => keyboardSend;

  @override
  Future<void> saveKeyboardSend(bool enabled) async => keyboardSend = enabled;
}

class _FakeBluetoothTransport extends BluetoothTransport {
  final sent = <Map<String, dynamic>>[];
  int permissionRequests = 0;
  int closeCalls = 0;
  String? connectedAddress;
  int? connectedChannel;
  bool connected = false;
  Object? sendError;
  void Function(Object? value)? _onData;
  void Function(Object error)? _onError;
  void Function()? _onDone;

  @override
  bool get isConnected => connected;

  @override
  Future<void> requestPermissions() async => permissionRequests++;

  @override
  Future<void> connect({
    required String address,
    required int channel,
    required void Function(Object? value) onData,
    required void Function(Object error) onError,
    required void Function() onDone,
  }) async {
    connectedAddress = address;
    connectedChannel = channel;
    _onData = onData;
    _onError = onError;
    _onDone = onDone;
    connected = true;
  }

  @override
  Future<void> send(Map<String, dynamic> message) async {
    if (sendError != null) throw sendError!;
    sent.add(Map<String, dynamic>.from(message));
  }

  @override
  Future<void> close() async {
    closeCalls++;
    connected = false;
    // Keep callbacks to simulate events already queued by a retired transport.
  }

  void receive(Map<String, dynamic> message) => _onData?.call(message);

  void fail(Object error) => _onError?.call(error);

  void end() {
    connected = false;
    _onDone?.call();
  }

  List<Map<String, dynamic>> get textMessages =>
      sent.where((message) => message['type'] == 'text').toList();
}

class _Harness {
  _Harness() {
    controller = ConnectionController(
      store: store,
      bluetoothStateChanges: bluetoothStates.stream,
      transportFactory: () {
        final transport = _FakeBluetoothTransport();
        transports.add(transport);
        return transport;
      },
    );
  }

  final store = _FakeStore();
  final bluetoothStates = StreamController<bool>.broadcast(sync: true);
  final transports = <_FakeBluetoothTransport>[];
  late final ConnectionController controller;

  _FakeBluetoothTransport get active => transports.last;

  Future<void> initialize(WidgetTester tester) async {
    addTearDown(bluetoothStates.close);
    await tester.pumpWidget(_ControllerLifetime(controller: controller));
    await controller.initialize();
    await tester.pump();
  }

  Future<void> connect(WidgetTester tester) async {
    await initialize(tester);
    active.receive(<String, dynamic>{
      'type': 'connected',
      'sync_enabled': true,
    });
    await tester.pump();
  }

  void acknowledge(String messageId, {bool ok = true}) {
    active.receive(<String, dynamic>{
      'type': 'ack',
      'message_id': messageId,
      'ok': ok,
      'clear_input': true,
    });
  }
}

class _ControllerLifetime extends StatefulWidget {
  const _ControllerLifetime({required this.controller});

  final ConnectionController controller;

  @override
  State<_ControllerLifetime> createState() => _ControllerLifetimeState();
}

class _ControllerLifetimeState extends State<_ControllerLifetime> {
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();

  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
  }
}

void main() {
  testWidgets('initialize connects directly to saved Bluetooth and sends hello',
      (tester) async {
    final harness = _Harness();
    await harness.initialize(tester);

    expect(harness.transports, hasLength(1));
    expect(harness.active.permissionRequests, 1);
    expect(harness.active.connectedAddress, _server.bluetoothAddress);
    expect(harness.active.connectedChannel, _server.bluetoothChannel);
    expect(harness.active.sent, <Map<String, dynamic>>[
      <String, dynamic>{
        'type': 'hello',
        'protocol': 1,
        'device_id': _server.deviceId,
        'token': _server.token,
      },
    ]);
    expect(harness.controller.status, ConnectionStatus.connecting);
    expect(harness.controller.isConnected, isFalse);

    harness.active.receive(<String, dynamic>{
      'type': 'connected',
      'sync_enabled': true,
    });
    await tester.pump();

    expect(harness.controller.isConnected, isTrue);
    expect(harness.controller.syncEnabled, isTrue);
    expect(harness.controller.error, isNull);
  });

  testWidgets('send waits for matching ACK and retains original untrimmed text',
      (tester) async {
    final harness = _Harness();
    await harness.connect(tester);
    const original = '  这是一段原文\n保留首尾空格  ';

    expect(harness.controller.sendText(' \n '), isFalse);
    expect(harness.controller.sendText(original), isTrue);
    await tester.pump();
    final message = harness.active.textMessages.single;
    final id = message['message_id'] as String;

    expect(message['content'], original.trim());
    expect(message['auto_enter'], isTrue);
    expect(message['send_mode'], 'submit');
    expect(harness.controller.isSending, isTrue);
    expect(harness.controller.lastAckedContent, isNull);
    expect(harness.controller.sendText('重复点击'), isFalse);
    expect(harness.active.textMessages, hasLength(1));

    harness.acknowledge('different-message-id');
    expect(harness.controller.isSending, isTrue);
    expect(harness.controller.lastAckedMessageId, isNull);
    expect(harness.controller.lastAckedContent, isNull);

    harness.acknowledge(id);
    expect(harness.controller.isSending, isFalse);
    expect(harness.controller.lastAckedMessageId, id);
    expect(harness.controller.lastAckedContent, original);
    expect(harness.controller.error, isNull);
  });

  testWidgets('ACK without message ID cannot clear the pending draft',
      (tester) async {
    final harness = _Harness();
    await harness.connect(tester);
    harness.controller.sendText('尚未确认的草稿');
    await tester.pump();

    harness.active.receive(<String, dynamic>{
      'type': 'ack',
      'ok': true,
      'clear_input': true,
    });

    expect(harness.controller.isSending, isTrue);
    expect(harness.controller.lastAckedMessageId, isNull);
    expect(harness.controller.lastAckedContent, isNull);
  });

  testWidgets('negative ACK preserves the previous successful submission',
      (tester) async {
    final harness = _Harness();
    await harness.connect(tester);
    harness.controller.sendText('上次成功');
    await tester.pump();
    final previousId =
        harness.active.textMessages.single['message_id'] as String;
    harness.acknowledge(previousId);

    harness.controller.sendText('这次失败');
    await tester.pump();
    final failedId = harness.active.textMessages.last['message_id'] as String;
    harness.acknowledge(failedId, ok: false);

    expect(harness.controller.isSending, isFalse);
    expect(harness.controller.lastAckedMessageId, previousId);
    expect(harness.controller.lastAckedContent, '上次成功');
    expect(harness.controller.error, contains('草稿已保留'));
  });

  testWidgets('auto-enter setting is loaded and updated for the next send',
      (tester) async {
    final harness = _Harness();
    harness.store.autoEnter = false;
    await harness.connect(tester);

    expect(harness.controller.autoEnter, isFalse);
    harness.controller.sendText('仅输入');
    await tester.pump();
    final first = harness.active.textMessages.single;
    expect(first['auto_enter'], isFalse);
    harness.acknowledge(first['message_id'] as String);

    harness.controller.setAutoEnter(true);
    await tester.pump();
    expect(harness.store.autoEnter, isTrue);
    harness.controller.sendText('输入后回车');
    await tester.pump();
    expect(harness.active.textMessages.last['auto_enter'], isTrue);
  });

  testWidgets('keyboard-send loads and persists without changing auto-enter',
      (tester) async {
    final harness = _Harness();
    expect(harness.controller.keyboardSend, isFalse);
    harness.store.keyboardSend = true;
    harness.store.autoEnter = false;
    await harness.connect(tester);

    expect(harness.controller.keyboardSend, isTrue);
    expect(harness.controller.autoEnter, isFalse);
    var notifications = 0;
    harness.controller.addListener(() => notifications++);
    harness.controller.setKeyboardSend(true);
    expect(notifications, 0);
    harness.controller.setKeyboardSend(false);
    await tester.pump();
    expect(notifications, 1);
    expect(harness.controller.keyboardSend, isFalse);
    expect(harness.store.keyboardSend, isFalse);
    expect(harness.controller.autoEnter, isFalse);
    expect(harness.active.textMessages, isEmpty);

    harness.controller.setKeyboardSend(true);
    harness.controller.setAutoEnter(true);
    await tester.pump();
    expect(harness.controller.keyboardSend, isTrue);
    expect(harness.store.keyboardSend, isTrue);
    harness.controller.sendText('两个设置相互独立');
    await tester.pump();
    expect(harness.active.textMessages.single['auto_enter'], isTrue);
  });

  testWidgets('send failure leaves no successful ACK and never auto-resends',
      (tester) async {
    final harness = _Harness();
    await harness.connect(tester);
    harness.active.sendError = StateError('write failed');

    expect(harness.controller.sendText('发送失败的草稿'), isTrue);
    await tester.pump();

    expect(harness.controller.isSending, isFalse);
    expect(harness.controller.lastAckedMessageId, isNull);
    expect(harness.controller.lastAckedContent, isNull);
    expect(harness.controller.status, ConnectionStatus.reconnecting);
    expect(harness.controller.error, contains('蓝牙发送失败'));
    await tester.pump(const Duration(seconds: 3));
    expect(harness.transports, hasLength(2));
    expect(harness.active.textMessages, isEmpty);
    expect(harness.active.sent.single['type'], 'hello');
  });

  testWidgets('disconnect before ACK does not acknowledge or clear a draft',
      (tester) async {
    final harness = _Harness();
    await harness.connect(tester);
    harness.controller.sendText('断开时仍未确认');
    await tester.pump();
    final oldTransport = harness.active;
    final messageId = oldTransport.textMessages.single['message_id'] as String;

    await harness.controller.disconnect();
    oldTransport.receive(<String, dynamic>{
      'type': 'ack',
      'message_id': messageId,
      'ok': true,
      'clear_input': true,
    });
    await tester.pump();

    expect(harness.controller.status, ConnectionStatus.disconnected);
    expect(harness.controller.isSending, isFalse);
    expect(harness.controller.lastAckedMessageId, isNull);
    expect(harness.controller.lastAckedContent, isNull);
  });

  testWidgets('ACK timeout retains draft and late ACK cannot clear it',
      (tester) async {
    final harness = _Harness();
    await harness.connect(tester);
    harness.controller.sendText('超时草稿');
    await tester.pump();
    final id = harness.active.textMessages.single['message_id'] as String;

    await tester.pump(const Duration(seconds: 14));
    expect(harness.controller.isSending, isTrue);
    await tester.pump(const Duration(seconds: 1));

    expect(harness.controller.isSending, isFalse);
    expect(harness.controller.error, contains('未收到电脑回执'));
    expect(harness.controller.lastAckedContent, isNull);
    harness.acknowledge(id);
    expect(harness.controller.lastAckedContent, isNull);
    expect(harness.active.textMessages, hasLength(1));
  });

  testWidgets('turning Bluetooth back on reconnects and cancels queued retry',
      (tester) async {
    final harness = _Harness();
    await harness.connect(tester);
    harness.bluetoothStates.add(true);
    harness.bluetoothStates.add(false);
    await tester.pump();

    expect(harness.controller.status, ConnectionStatus.reconnecting);
    expect(harness.controller.error, contains('手机蓝牙已关闭'));
    await tester.pump(const Duration(milliseconds: 2999));
    expect(harness.transports, hasLength(1));

    harness.bluetoothStates.add(true);
    await tester.pump();
    expect(harness.transports, hasLength(2));
    harness.active.receive(<String, dynamic>{'type': 'connected'});
    await tester.pump(const Duration(seconds: 3));

    expect(harness.controller.isConnected, isTrue);
    expect(harness.transports, hasLength(2));
  });

  testWidgets('manual disconnect suppresses Bluetooth state reconnects',
      (tester) async {
    final harness = _Harness();
    await harness.connect(tester);
    harness.bluetoothStates.add(true);
    await harness.controller.disconnect();

    harness.bluetoothStates.add(false);
    harness.bluetoothStates.add(true);
    await tester.pump(const Duration(seconds: 20));

    expect(harness.controller.status, ConnectionStatus.disconnected);
    expect(harness.transports, hasLength(1));
    expect(harness.controller.error, isNull);
  });

  testWidgets('retired transport callbacks cannot affect a new connection',
      (tester) async {
    final harness = _Harness();
    await harness.connect(tester);
    final retired = harness.active;
    retired.end();
    await tester.pump(const Duration(seconds: 3));
    expect(harness.transports, hasLength(2));
    harness.active.receive(<String, dynamic>{'type': 'connected'});
    harness.controller.sendText('新连接的草稿');
    await tester.pump();
    final messageId =
        harness.active.textMessages.single['message_id'] as String;

    retired.receive(<String, dynamic>{
      'type': 'connected',
      'sync_enabled': false,
    });
    retired.receive(<String, dynamic>{
      'type': 'ack',
      'message_id': messageId,
      'ok': true,
      'clear_input': true,
    });
    retired.receive(<String, dynamic>{
      'type': 'error',
      'message': 'invalid_token',
    });
    retired.fail(StateError('late transport error'));
    retired.end();
    await tester.pump();

    expect(harness.controller.isConnected, isTrue);
    expect(harness.controller.syncEnabled, isTrue);
    expect(harness.controller.isSending, isTrue);
    expect(harness.controller.lastAckedContent, isNull);
    expect(harness.controller.error, isNull);
    harness.acknowledge(messageId);
    expect(harness.controller.lastAckedContent, '新连接的草稿');
  });
}
