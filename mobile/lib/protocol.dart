import 'dart:convert';

/// The small JSON protocol shared by the Android and desktop MVPs.
enum MessageType {
  hello,
  connected,
  text,
  ack,
  ping,
  pong,
  error,
  syncState,
  syncDisabled,
  unknown,
}

MessageType messageTypeFromJson(Object? value) {
  switch (value) {
    case 'hello':
      return MessageType.hello;
    case 'connected':
      return MessageType.connected;
    case 'text':
      return MessageType.text;
    case 'ack':
      return MessageType.ack;
    case 'ping':
      return MessageType.ping;
    case 'pong':
      return MessageType.pong;
    case 'error':
      return MessageType.error;
    case 'sync_state':
      return MessageType.syncState;
    case 'sync_disabled':
      return MessageType.syncDisabled;
    default:
      return MessageType.unknown;
  }
}

String messageTypeToJson(MessageType type) {
  switch (type) {
    case MessageType.hello:
      return 'hello';
    case MessageType.connected:
      return 'connected';
    case MessageType.text:
      return 'text';
    case MessageType.ack:
      return 'ack';
    case MessageType.ping:
      return 'ping';
    case MessageType.pong:
      return 'pong';
    case MessageType.error:
      return 'error';
    case MessageType.syncState:
      return 'sync_state';
    case MessageType.syncDisabled:
      return 'sync_disabled';
    case MessageType.unknown:
      return 'unknown';
  }
}

class ProtocolMessage {
  const ProtocolMessage(this.type, this.data);

  final MessageType type;
  final Map<String, dynamic> data;

  String? get messageId => (data['message_id'] ?? data['id']) as String?;

  bool get clearInput => data['clear_input'] == true;

  String? get errorMessage =>
      data['message'] as String? ?? data['error'] as String?;

  static ProtocolMessage? tryParse(Object? raw) {
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      return ProtocolMessage(messageTypeFromJson(map['type']), map);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }
}

Map<String, dynamic> helloMessage({
  required String deviceId,
  required String token,
}) {
  return <String, dynamic>{
    'type': messageTypeToJson(MessageType.hello),
    'protocol': 1,
    'device_id': deviceId,
    'token': token,
  };
}

Map<String, dynamic> textMessage({
  required String messageId,
  required String content,
  required bool autoEnter,
}) {
  return <String, dynamic>{
    'type': messageTypeToJson(MessageType.text),
    'message_id': messageId,
    'content': content,
    'auto_enter': autoEnter,
    'send_mode': 'submit',
  };
}

Map<String, dynamic> pingMessage() => <String, dynamic>{
      'type': messageTypeToJson(MessageType.ping),
      'timestamp': DateTime.now().millisecondsSinceEpoch,
    };
