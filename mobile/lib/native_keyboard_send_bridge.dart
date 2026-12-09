import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android-only explicit IME/Enter submissions, independent of edited text.
///
/// Create one bridge for the editor and set [onSend] to the same guarded send
/// callback used by its button. Enable only while keyboard-send is selected
/// and that editor is focused. Unsupported platforms keep Flutter's callbacks.
class NativeKeyboardSendBridge {
  NativeKeyboardSendBridge({
    this.onSend,
    MethodChannel channel = const MethodChannel('justsayit/keyboard_send'),
  }) : _channel = channel {
    if (isSupported) _channel.setMethodCallHandler(_handleMethodCall);
  }

  final MethodChannel _channel;
  VoidCallback? onSend;
  bool _enabled = false;
  bool _disposed = false;
  Future<void> _updates = Future<void>.value();

  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> setEnabled(bool enabled) {
    if (_disposed || !isSupported) return Future<void>.value();
    _enabled = enabled;
    return _queueEnabled(enabled);
  }

  Future<void> _queueEnabled(bool enabled) {
    // Serialize rapid focus/settings changes so an old enable cannot win.
    _updates = _updates.then((_) async {
      try {
        await _channel.invokeMethod<void>('setEnabled', enabled);
      } on MissingPluginException {
        // The editor's ordinary Flutter submission remains available.
      } on PlatformException catch (error) {
        debugPrint('JustSayIt could not update native keyboard send: $error');
      }
    });
    return _updates;
  }

  Future<void> _handleMethodCall(MethodCall call) async {
    if (call.method == 'submit' && _enabled && !_disposed) onSend?.call();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _enabled = false;
    onSend = null;
    if (!isSupported) return;
    await _queueEnabled(false);
    _channel.setMethodCallHandler(null);
  }
}
