import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class SavedServer {
  const SavedServer({
    required this.token,
    required this.deviceId,
    required this.bluetoothAddress,
    this.name,
    this.bluetoothChannel = 10,
  });

  final String token;
  final String deviceId;
  final String bluetoothAddress;
  final String? name;
  final int bluetoothChannel;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'token': token,
        'device_id': deviceId,
        'bluetooth_address': bluetoothAddress,
        'bluetooth_channel': bluetoothChannel,
        if (name != null) 'name': name,
      };

  /// Reads existing pairings, ignoring obsolete Wi-Fi address fields.
  factory SavedServer.fromJson(Map<String, dynamic> json) {
    final token = _nonEmptyString(json['token']);
    final deviceId = _nonEmptyString(json['device_id']);
    if (token == null || deviceId == null) {
      throw const FormatException('保存的配对信息缺少设备 ID 或配对 Token');
    }
    final bluetoothAddress = _nonEmptyString(json['bluetooth_address']);
    if (bluetoothAddress == null) {
      throw const FormatException('旧配对缺少蓝牙地址，请重新扫描电脑端二维码');
    }
    if (!_validBluetoothAddress(bluetoothAddress)) {
      throw const FormatException('保存的配对信息中蓝牙地址无效');
    }
    return SavedServer(
      token: token,
      deviceId: deviceId,
      bluetoothAddress: bluetoothAddress.toUpperCase(),
      name: _nonEmptyString(json['name']),
      bluetoothChannel: _parseChannel(json['bluetooth_channel'] ?? 10),
    );
  }

  /// Accepts Bluetooth-only codes and older codes that also contain Wi-Fi IPs.
  factory SavedServer.fromQrPayload(Map<String, dynamic> payload) {
    final payloadType = payload['type'];
    if (payloadType != null &&
        payloadType != 'just_say_it' &&
        payloadType != 'voicing') {
      throw const FormatException('二维码不是 JustSayIt 配对码');
    }
    final payloadVersion = payload['v'];
    if (payloadVersion != null && payloadVersion != 1) {
      throw const FormatException('二维码协议版本不受支持');
    }
    final token = _nonEmptyString(payload['token'] ?? payload['pairing_token']);
    final deviceId = _nonEmptyString(payload['device_id'] ?? payload['id']);
    if (token == null || deviceId == null) {
      throw const FormatException('二维码缺少设备 ID 或配对 Token');
    }
    final bluetoothAddress =
        _nonEmptyString(payload['bluetooth_address'] ?? payload['bt_address']);
    if (bluetoothAddress == null) {
      throw const FormatException('二维码缺少蓝牙地址，请在新版电脑端重新扫码');
    }
    if (!_validBluetoothAddress(bluetoothAddress)) {
      throw const FormatException('二维码中的蓝牙地址无效');
    }
    return SavedServer(
      token: token,
      deviceId: deviceId,
      bluetoothAddress: bluetoothAddress.toUpperCase(),
      name: _nonEmptyString(payload['name']),
      bluetoothChannel:
          _parseChannel(payload['bluetooth_channel'] ?? payload['bt_channel']),
    );
  }

  SavedServer withBluetoothAddress(String value) {
    final nextAddress = value.trim();
    if (!_validBluetoothAddress(nextAddress)) {
      throw const FormatException('蓝牙地址无效');
    }
    return SavedServer(
      token: token,
      deviceId: deviceId,
      bluetoothAddress: nextAddress.toUpperCase(),
      name: name,
      bluetoothChannel: bluetoothChannel,
    );
  }

  static String? _nonEmptyString(Object? value) {
    if (value is! String || value.trim().isEmpty) return null;
    return value.trim();
  }

  static bool _validBluetoothAddress(String value) =>
      RegExp(r'^(?:[0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}$').hasMatch(value);

  static int _parseChannel(Object? value) {
    if (value is! num ||
        !value.isFinite ||
        value < 1 ||
        value > 30 ||
        value != value.toInt()) {
      throw const FormatException('蓝牙通道无效，必须为 1–30 的整数');
    }
    return value.toInt();
  }
}

class SavedServerStore {
  static const _key = 'just_say_it.saved_server';
  static const _autoEnterKey = 'just_say_it.auto_enter';
  static const _keyboardSendKey = 'just_say_it.keyboard_send';

  Future<bool> loadAutoEnter() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getBool(_autoEnterKey) ?? true;
  }

  Future<void> saveAutoEnter(bool enabled) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_autoEnterKey, enabled);
  }

  Future<bool> loadKeyboardSend() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getBool(_keyboardSendKey) ?? false;
  }

  Future<void> saveKeyboardSend(bool enabled) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_keyboardSendKey, enabled);
  }

  Future<SavedServer?> load() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_key);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final server = SavedServer.fromJson(Map<String, dynamic>.from(decoded));
      final migrated = jsonEncode(server.toJson());
      if (migrated != raw) await preferences.setString(_key, migrated);
      return server;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<void> save(SavedServer server) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(_key, jsonEncode(server.toJson()));
  }

  Future<void> clear() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_key);
  }
}
