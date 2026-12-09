import 'package:flutter_test/flutter_test.dart';

import 'package:just_say_it_mobile/saved_server.dart';

Map<String, dynamic> pairingPayload() => <String, dynamic>{
      'v': 1,
      'type': 'just_say_it',
      'token': 'pairing-token',
      'device_id': 'desktop-1',
      'name': 'My PC',
      'bluetooth_address': '02:AA:BB:CC:DD:01',
      'bluetooth_channel': 10,
    };

void main() {
  test('accepts Bluetooth-only QR with no IP or port', () {
    final server = SavedServer.fromQrPayload(pairingPayload());

    expect(server.token, 'pairing-token');
    expect(server.deviceId, 'desktop-1');
    expect(server.name, 'My PC');
    expect(server.bluetoothAddress, '02:AA:BB:CC:DD:01');
    expect(server.bluetoothChannel, 10);
  });

  test('ignores legacy QR Wi-Fi fields when Bluetooth pairing is complete', () {
    final payload = pairingPayload()
      ..addAll(<String, dynamic>{
        'ip': 'obsolete-address',
        'ips': <String>['192.168.1.2'],
        'port': 9527,
      });
    final server = SavedServer.fromQrPayload(payload);

    expect(server.toJson(), <String, dynamic>{
      'token': 'pairing-token',
      'device_id': 'desktop-1',
      'name': 'My PC',
      'bluetooth_address': '02:AA:BB:CC:DD:01',
      'bluetooth_channel': 10,
    });
  });

  test('supports legacy aliases and normalizes Bluetooth MAC', () {
    final server = SavedServer.fromQrPayload(<String, dynamic>{
      'type': 'voicing',
      'pairing_token': 'old-token',
      'id': 'old-desktop',
      'bt_address': ' 02:aa:bb:cc:dd:01 ',
      'bt_channel': 30,
    });

    expect(server.token, 'old-token');
    expect(server.deviceId, 'old-desktop');
    expect(server.bluetoothAddress, '02:AA:BB:CC:DD:01');
    expect(server.bluetoothChannel, 30);
  });

  test('Wi-Fi-only QR provides guidance to scan a newer desktop code', () {
    final payload = pairingPayload()..remove('bluetooth_address');
    payload['ip'] = '192.168.1.2';

    expect(
      () => SavedServer.fromQrPayload(payload),
      throwsA(isA<FormatException>().having(
        (error) => error.message,
        'message',
        contains('缺少蓝牙地址'),
      )),
    );
  });

  test('saved Wi-Fi-only pairing is rejected with a recoverable error', () {
    expect(
      () => SavedServer.fromJson(<String, dynamic>{
        'host': '192.168.1.2',
        'port': 9527,
        'token': 'pairing-token',
        'device_id': 'desktop-1',
      }),
      throwsA(isA<FormatException>().having(
        (error) => error.message,
        'message',
        contains('重新扫描'),
      )),
    );
  });

  for (final field in <String>['token', 'device_id']) {
    test('requires nonempty string $field', () {
      for (final value in <Object?>[null, '', ' ', 123]) {
        final payload = pairingPayload()..[field] = value;
        expect(() => SavedServer.fromQrPayload(payload), throwsFormatException);
      }
    });
  }

  test('rejects malformed Bluetooth MAC addresses', () {
    for (final address in <Object?>[
      null,
      '',
      '02:AA:BB:CC:DD',
      '02-AA-BB-CC-DD-01',
      'G2:AA:BB:CC:DD:01',
      '02:AA:BB:CC:DD:010',
      123,
    ]) {
      final payload = pairingPayload()..['bluetooth_address'] = address;
      expect(() => SavedServer.fromQrPayload(payload), throwsFormatException);
    }
  });

  test('requires an integer Bluetooth channel between 1 and 30', () {
    for (final channel in <Object?>[
      null,
      0,
      31,
      1.5,
      '10',
      true,
      double.nan,
      double.infinity,
    ]) {
      final payload = pairingPayload()..['bluetooth_channel'] = channel;
      expect(() => SavedServer.fromQrPayload(payload), throwsFormatException);
    }
    for (final channel in <int>[1, 30]) {
      final payload = pairingPayload()..['bluetooth_channel'] = channel;
      expect(SavedServer.fromQrPayload(payload).bluetoothChannel, channel);
    }
  });

  test('rejects unsupported QR type and version', () {
    expect(
      () => SavedServer.fromQrPayload(pairingPayload()..['type'] = 'other-app'),
      throwsFormatException,
    );
    expect(
      () => SavedServer.fromQrPayload(pairingPayload()..['v'] = 2),
      throwsFormatException,
    );
  });

  test('changing Bluetooth address preserves pairing identity and channel', () {
    final server = SavedServer.fromQrPayload(pairingPayload());
    final updated = server.withBluetoothAddress('aa:bb:cc:dd:ee:ff');

    expect(updated.bluetoothAddress, 'AA:BB:CC:DD:EE:FF');
    expect(updated.token, server.token);
    expect(updated.deviceId, server.deviceId);
    expect(updated.name, server.name);
    expect(updated.bluetoothChannel, server.bluetoothChannel);
    expect(() => server.withBluetoothAddress('invalid'), throwsFormatException);
  });
}
