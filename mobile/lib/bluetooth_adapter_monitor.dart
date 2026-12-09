import 'package:flutter/services.dart';

class BluetoothAdapterMonitor {
  static const EventChannel _events =
      EventChannel('justsayit/bluetooth_adapter_events');

  Stream<bool> get stateChanges => _events
      .receiveBroadcastStream()
      .where((dynamic event) => event is Map && event['enabled'] is bool)
      .map<bool>((dynamic event) => event['enabled'] as bool)
      .distinct();
}
