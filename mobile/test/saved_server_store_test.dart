import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:just_say_it_mobile/saved_server.dart';

void main() {
  test('auto-enter defaults on and persists independently of old auto-send',
      () async {
    for (final oldAutoSend in <bool>[false, true]) {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'just_say_it.auto_send': oldAutoSend,
      });
      final store = SavedServerStore();

      expect(await store.loadAutoEnter(), isTrue);
      await store.saveAutoEnter(false);
      expect(await SavedServerStore().loadAutoEnter(), isFalse);
      await store.saveAutoEnter(true);
      expect(await SavedServerStore().loadAutoEnter(), isTrue);
    }
  });

  test('keyboard-send defaults off without inheriting the old auto-send',
      () async {
    for (final oldAutoSend in <bool>[false, true]) {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'just_say_it.auto_send': oldAutoSend,
      });

      expect(await SavedServerStore().loadKeyboardSend(), isFalse);
    }
  });

  test('keyboard-send persists independently of auto-enter and pairing',
      () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SavedServerStore();

    await store.saveKeyboardSend(true);
    expect(await SavedServerStore().loadKeyboardSend(), isTrue);
    expect(await store.loadAutoEnter(), isTrue);
    await store.saveAutoEnter(false);
    expect(await store.loadKeyboardSend(), isTrue);
    await store.clear();
    expect(await store.loadKeyboardSend(), isTrue);
    expect(await store.loadAutoEnter(), isFalse);
    await store.saveKeyboardSend(false);
    expect(await SavedServerStore().loadKeyboardSend(), isFalse);
    expect(await store.loadAutoEnter(), isFalse);

    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getBool('just_say_it.keyboard_send'), isFalse);
  });

  test('paired desktop persists only Bluetooth pairing fields', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final store = SavedServerStore();
    const server = SavedServer(
      token: 'pairing-token',
      deviceId: 'desktop-1',
      bluetoothAddress: '02:AA:BB:CC:DD:01',
      name: 'My PC',
      bluetoothChannel: 12,
    );

    await store.save(server);
    final restored = await store.load();

    expect(restored?.token, server.token);
    expect(restored?.deviceId, server.deviceId);
    expect(restored?.bluetoothAddress, server.bluetoothAddress);
    expect(restored?.bluetoothChannel, server.bluetoothChannel);
    expect(restored?.name, server.name);
    final preferences = await SharedPreferences.getInstance();
    final saved =
        jsonDecode(preferences.getString('just_say_it.saved_server')!);
    expect(saved, <String, Object>{
      'token': 'pairing-token',
      'device_id': 'desktop-1',
      'bluetooth_address': '02:AA:BB:CC:DD:01',
      'bluetooth_channel': 12,
      'name': 'My PC',
    });
  });

  test('migrates legacy Wi-Fi fields while retaining Bluetooth identity',
      () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'just_say_it.saved_server': jsonEncode(<String, Object>{
        'host': '192.168.1.2',
        'hosts': <String>['192.168.1.2', '10.0.0.2'],
        'port': 9527,
        'token': 'existing-token',
        'device_id': 'existing-desktop',
        'name': 'My PC',
        'bluetooth_address': '02:AA:BB:CC:DD:01',
        'bluetooth_channel': 12,
      }),
    });

    final server = await SavedServerStore().load();
    expect(server?.token, 'existing-token');
    expect(server?.deviceId, 'existing-desktop');
    expect(server?.name, 'My PC');
    expect(server?.bluetoothAddress, '02:AA:BB:CC:DD:01');
    expect(server?.bluetoothChannel, 12);
    final preferences = await SharedPreferences.getInstance();
    final saved = jsonDecode(preferences.getString('just_say_it.saved_server')!)
        as Map<String, dynamic>;
    expect(saved, server!.toJson());
    expect(saved.keys, isNot(contains('host')));
    expect(saved.keys, isNot(contains('hosts')));
    expect(saved.keys, isNot(contains('port')));
  });

  test('saved Bluetooth pairing without channel uses the old default',
      () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'just_say_it.saved_server': jsonEncode(<String, Object>{
        'token': 'existing-token',
        'device_id': 'existing-desktop',
        'bluetooth_address': '02:AA:BB:CC:DD:01',
      }),
    });

    final server = await SavedServerStore().load();

    expect(server?.bluetoothChannel, 10);
  });

  test('old Wi-Fi-only pairing is rejected without overwriting saved data',
      () async {
    final raw = jsonEncode(<String, Object>{
      'host': '192.168.1.2',
      'port': 9527,
      'token': 'existing-token',
      'device_id': 'existing-desktop',
    });
    SharedPreferences.setMockInitialValues(<String, Object>{
      'just_say_it.saved_server': raw,
    });

    expect(await SavedServerStore().load(), isNull);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('just_say_it.saved_server'), raw);
  });

  test('invalid saved data returns null', () async {
    for (final raw in <String>[
      '{invalid-json',
      '[]',
      jsonEncode(<String, Object>{
        'token': 'existing-token',
        'device_id': 'existing-desktop',
        'bluetooth_address': 'invalid',
        'bluetooth_channel': 10,
      }),
    ]) {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'just_say_it.saved_server': raw,
      });

      expect(await SavedServerStore().load(), isNull);
    }
  });
}
