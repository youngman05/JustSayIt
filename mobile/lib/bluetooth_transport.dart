import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

/// Android Bluetooth Classic RFCOMM transport.
///
/// The native side owns the blocking BluetoothSocket. Flutter receives one
/// newline-delimited JSON message at a time through the EventChannel.
class BluetoothTransport {
  static const MethodChannel _control = MethodChannel('justsayit/bluetooth');
  static const EventChannel _events =
      EventChannel('justsayit/bluetooth_events');

  StreamSubscription<dynamic>? _subscription;
  void Function(Object? value)? _onData;
  bool _connected = false;

  bool get isConnected => _connected;

  Future<void> connect({
    required String address,
    required int channel,
    required void Function(Object? value) onData,
    required void Function(Object error) onError,
    required void Function() onDone,
  }) async {
    await close();
    _onData = onData;
    final stream = _events.receiveBroadcastStream();
    _subscription = stream.listen(
      (dynamic event) {
        if (event is Map) {
          final type = event['event'];
          if (type == 'connected') {
            _connected = true;
            return;
          }
          if (type == 'closed') {
            _connected = false;
            onDone();
            return;
          }
          if (type == 'error') {
            _connected = false;
            onError(StateError('${event['message'] ?? '蓝牙连接错误'}'));
            return;
          }
          final payload = event['data'];
          if (payload is String) {
            _onData?.call(payload);
          }
          return;
        }
        _onData?.call(event);
      },
      onError: onError,
      onDone: onDone,
      cancelOnError: false,
    );
    try {
      await _control.invokeMethod<bool>('connect', <String, dynamic>{
        'address': address,
        'channel': channel,
      }).timeout(const Duration(seconds: 15));
      _connected = true;
    } on TimeoutException {
      await close();
      throw TimeoutException('蓝牙连接超时，请确认电脑正在监听并已完成配对');
    } on PlatformException catch (error) {
      await close();
      throw StateError(error.message ?? error.code);
    }
  }

  Future<void> send(Map<String, dynamic> message) async {
    if (!_connected) throw StateError('蓝牙尚未连接');
    await _control.invokeMethod<void>('send', jsonEncode(message));
  }

  Future<void> requestPermissions() async {
    final granted = await _control.invokeMethod<bool>('requestPermissions');
    if (granted != true) {
      throw StateError('请在系统设置中允许 Just Say It 使用附近设备');
    }
  }

  Future<List<Map<String, String>>> pairedDevices() async {
    final result = await _control.invokeMethod<List<dynamic>>('pairedDevices');
    return (result ?? const <dynamic>[])
        .whereType<Map>()
        .map(
          (value) => <String, String>{
            'name': '${value['name'] ?? ''}',
            'address': '${value['address'] ?? ''}',
          },
        )
        .toList();
  }

  Future<void> close() async {
    _connected = false;
    final subscription = _subscription;
    _subscription = null;
    _onData = null;
    await subscription?.cancel();
    try {
      await _control.invokeMethod<void>('close');
    } on MissingPluginException {
      // The transport is Android-only; this keeps widget tests runnable.
    }
  }
}
