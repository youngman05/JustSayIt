import 'package:flutter_test/flutter_test.dart';

import 'package:just_say_it_mobile/protocol.dart';

void main() {
  test('builds the authenticated hello message', () {
    final message = helloMessage(deviceId: 'test-device', token: 'test-token');

    expect(message['type'], 'hello');
    expect(message['device_id'], 'test-device');
    expect(message['token'], 'test-token');
  });
}
