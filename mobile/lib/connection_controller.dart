import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';

import 'bluetooth_adapter_monitor.dart';
import 'bluetooth_transport.dart';
import 'protocol.dart';
import 'saved_server.dart';

enum ConnectionStatus { disconnected, connecting, connected, reconnecting }

class ConnectionController extends ChangeNotifier with WidgetsBindingObserver {
  ConnectionController({
    SavedServerStore? store,
    Stream<bool>? bluetoothStateChanges,
    BluetoothTransport Function()? transportFactory,
  })  : _store = store ?? SavedServerStore(),
        _bluetoothStateChanges =
            bluetoothStateChanges ?? BluetoothAdapterMonitor().stateChanges,
        _transportFactory = transportFactory ?? BluetoothTransport.new;

  final SavedServerStore _store;
  final Stream<bool> _bluetoothStateChanges;
  final BluetoothTransport Function() _transportFactory;
  BluetoothTransport? _bluetooth;
  Timer? _heartbeatTimer;
  Timer? _handshakeTimer;
  Timer? _ackTimer;
  Timer? _reconnectTimer;
  StreamSubscription<bool>? _bluetoothStateSubscription;
  SavedServer? _server;
  ConnectionStatus _status = ConnectionStatus.disconnected;
  DateTime? _lastPongAt;
  int _reconnectAttempt = 0;
  int _messageSequence = 0;
  int _connectionGeneration = 0;
  bool _manualDisconnect = false;
  bool _autoEnter = true;
  bool _keyboardSend = false;
  bool _syncEnabled = true;
  bool _bluetoothEnabled = false;
  bool _connectInProgress = false;
  bool _connectRequested = false;
  bool _disposed = false;
  String? _error;
  String? _lastAckedMessageId;
  String? _lastAckedContent;
  String? _pendingMessageId;
  String? _pendingContent;
  String? _connectingHost;

  ConnectionStatus get status => _status;
  SavedServer? get server => _server;
  bool get autoEnter => _autoEnter;
  bool get keyboardSend => _keyboardSend;
  bool get syncEnabled => _syncEnabled;
  bool get isSending => _pendingMessageId != null;
  String? get error => _error;
  String? get lastAckedMessageId => _lastAckedMessageId;
  String? get lastAckedContent => _lastAckedContent;
  String? get connectingHost => _connectingHost;
  bool get isConnected => _status == ConnectionStatus.connected;

  Future<void> initialize() async {
    _server = await _store.load();
    _autoEnter = await _store.loadAutoEnter();
    _keyboardSend = await _store.loadKeyboardSend();
    if (_disposed) return;
    WidgetsBinding.instance.addObserver(this);
    _bluetoothStateSubscription = _bluetoothStateChanges.listen(
      _onBluetoothStateChanged,
      onError: (Object error) =>
          debugPrint('JustSayIt bluetooth state monitor failed: $error'),
    );
    notifyListeners();
    if (_server != null) unawaited(connect());
  }

  void setAutoEnter(bool value) {
    if (_autoEnter == value) return;
    _autoEnter = value;
    notifyListeners();
    unawaited(_store.saveAutoEnter(value).catchError((Object error) {
      debugPrint('JustSayIt could not save auto-enter setting: $error');
    }));
  }

  void setKeyboardSend(bool value) {
    if (_keyboardSend == value) return;
    _keyboardSend = value;
    notifyListeners();
    unawaited(_store.saveKeyboardSend(value).catchError((Object error) {
      debugPrint('JustSayIt could not save keyboard-send setting: $error');
    }));
  }

  Future<void> pairFromQr(String raw) async {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('二维码内容不是有效 JSON');
    }
    final server =
        SavedServer.fromQrPayload(Map<String, dynamic>.from(decoded));
    await disconnect();
    await _store.save(server);
    _server = server;
    await connect();
  }

  Future<List<Map<String, String>>> pairedBluetoothDevices() async {
    // A temporary transport here must not close an active connection.
    final bluetooth = _transportFactory();
    await bluetooth.requestPermissions();
    return bluetooth.pairedDevices();
  }

  Future<void> selectBluetoothDevice(String address) async {
    final server = _server;
    if (server == null) return;
    final next = server.withBluetoothAddress(address);
    await disconnect();
    await _store.save(next);
    _server = next;
    await connect();
  }

  Future<void> connect() async {
    if (_disposed) return;
    final server = _server;
    if (server == null) {
      _error = '请在连接设置中扫描电脑二维码';
      notifyListeners();
      return;
    }
    _manualDisconnect = false;
    if (_connectInProgress) {
      _connectRequested = true;
      return;
    }
    _connectInProgress = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    final generation = ++_connectionGeneration;
    try {
      await _closeSocket();
      if (_disposed || generation != _connectionGeneration) return;
      _error = null;
      _connectingHost = server.name ?? '我的电脑';
      _status = _reconnectAttempt == 0
          ? ConnectionStatus.connecting
          : ConnectionStatus.reconnecting;
      notifyListeners();
      final bluetooth = _transportFactory();
      _bluetooth = bluetooth;
      bool current() =>
          !_disposed &&
          generation == _connectionGeneration &&
          identical(_bluetooth, bluetooth);
      await bluetooth.requestPermissions();
      if (!current()) return;
      await bluetooth.connect(
        address: server.bluetoothAddress,
        channel: server.bluetoothChannel,
        onData: (data) {
          if (current()) _onData(data);
        },
        onError: (error) {
          if (current()) _onSocketClosed('蓝牙连接错误：$error');
        },
        onDone: () {
          if (current()) _onSocketClosed('蓝牙连接已断开');
        },
      );
      if (!current()) return;
      _handshakeTimer = Timer(const Duration(seconds: 10), () {
        if (current()) _onSocketClosed('电脑未完成配对验证，请检查电脑端是否已打开');
      });
      _send(helloMessage(deviceId: server.deviceId, token: server.token));
      _lastPongAt = DateTime.now();
      _startHeartbeat();
    } catch (error) {
      if (!_disposed && generation == _connectionGeneration) {
        _onSocketClosed('蓝牙连接失败：$error');
      }
    } finally {
      _connectInProgress = false;
      if (_connectRequested && !_manualDisconnect && !_disposed) {
        _connectRequested = false;
        unawaited(connect());
      }
    }
  }

  Future<void> disconnect() async {
    _manualDisconnect = true;
    _connectRequested = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempt = 0;
    _connectionGeneration++;
    await _closeSocket();
    if (_disposed) return;
    _status = ConnectionStatus.disconnected;
    _error = null;
    notifyListeners();
  }

  void _onBluetoothStateChanged(bool enabled) {
    final wasEnabled = _bluetoothEnabled;
    _bluetoothEnabled = enabled;
    if (!enabled && _bluetooth != null) {
      _onSocketClosed('手机蓝牙已关闭，开启后会自动连接');
      return;
    }
    if (wasEnabled ||
        !enabled ||
        _server == null ||
        isConnected ||
        _manualDisconnect) {
      return;
    }
    _reconnectAttempt = 0;
    unawaited(connect());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _server != null &&
        !isConnected &&
        !_manualDisconnect) {
      unawaited(connect());
    }
  }

  Future<void> clearPairing() async {
    await disconnect();
    await _store.clear();
    _server = null;
    notifyListeners();
  }

  bool sendText(String content) {
    final text = content.trim();
    if (text.isEmpty || !isConnected || !_syncEnabled || isSending) {
      return false;
    }
    final id = '${DateTime.now().microsecondsSinceEpoch}-${_messageSequence++}';
    _pendingMessageId = id;
    _pendingContent = content;
    _error = null;
    _ackTimer = Timer(const Duration(seconds: 15), () {
      _clearPending();
      _error = '未收到电脑回执，草稿已保留。请确认电脑状态后再决定是否重试。';
      notifyListeners();
    });
    notifyListeners();
    _send(textMessage(messageId: id, content: text, autoEnter: _autoEnter));
    return true;
  }

  void _onData(Object? raw) {
    final message = ProtocolMessage.tryParse(raw);
    if (message == null) return;
    switch (message.type) {
      case MessageType.connected:
        _handshakeTimer?.cancel();
        _handshakeTimer = null;
        _connectingHost = null;
        _reconnectAttempt = 0;
        _error = null;
        _syncEnabled = message.data['sync_enabled'] != false;
        _status = ConnectionStatus.connected;
        notifyListeners();
        break;
      case MessageType.pong:
        _lastPongAt = DateTime.now();
        final enabled = message.data['sync_enabled'] != false;
        if (_syncEnabled != enabled) {
          _syncEnabled = enabled;
          notifyListeners();
        }
        break;
      case MessageType.ack:
        final id = message.messageId;
        if (_pendingMessageId == null || id != _pendingMessageId) {
          break;
        }
        final content = _pendingContent;
        final pendingId = _pendingMessageId;
        _clearPending();
        if (message.data['ok'] == false) {
          _error = '电脑未能输入该文本，草稿已保留';
        } else if (message.clearInput && content != null) {
          _lastAckedMessageId = pendingId;
          _lastAckedContent = content;
        }
        notifyListeners();
        break;
      case MessageType.syncState:
        _syncEnabled = message.data['enabled'] != false;
        notifyListeners();
        break;
      case MessageType.syncDisabled:
        _syncEnabled = false;
        _clearPending();
        notifyListeners();
        break;
      case MessageType.error:
        final detail = message.errorMessage;
        if (detail == 'invalid_token' || detail == 'auth_required') {
          unawaited(disconnect().then((_) {
            if (_disposed) return;
            _error = '配对信息已失效，请在连接设置中重新扫码';
            notifyListeners();
          }));
        } else {
          _clearPending();
          _error = detail ?? '电脑端返回错误';
          notifyListeners();
        }
        break;
      default:
        break;
    }
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      final lastPong = _lastPongAt;
      if (lastPong != null &&
          DateTime.now().difference(lastPong) > const Duration(seconds: 30)) {
        _onSocketClosed('蓝牙连接无响应，正在重新连接');
        return;
      }
      _send(pingMessage());
    });
  }

  void _onSocketClosed(String reason) {
    if (_disposed) return;
    unawaited(_closeSocket());
    _status = _manualDisconnect
        ? ConnectionStatus.disconnected
        : ConnectionStatus.reconnecting;
    _error = _manualDisconnect ? null : reason;
    notifyListeners();
    if (!_manualDisconnect) _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_reconnectTimer?.isActive == true ||
        _server == null ||
        _manualDisconnect ||
        _disposed) {
      return;
    }
    const delays = <int>[3, 6, 12];
    final seconds = delays[_reconnectAttempt.clamp(0, delays.length - 1)];
    _reconnectAttempt++;
    _reconnectTimer = Timer(Duration(seconds: seconds), () {
      _reconnectTimer = null;
      unawaited(connect());
    });
  }

  void _send(Map<String, dynamic> message) {
    final bluetooth = _bluetooth;
    if (bluetooth != null) unawaited(_sendBluetooth(bluetooth, message));
  }

  Future<void> _sendBluetooth(
    BluetoothTransport bluetooth,
    Map<String, dynamic> message,
  ) async {
    try {
      await bluetooth.send(message);
    } catch (error) {
      if (identical(_bluetooth, bluetooth)) {
        _onSocketClosed('蓝牙发送失败：$error');
      }
    }
  }

  void _clearPending() {
    _ackTimer?.cancel();
    _ackTimer = null;
    _pendingMessageId = null;
    _pendingContent = null;
  }

  Future<void> _closeSocket() async {
    _handshakeTimer?.cancel();
    _handshakeTimer = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _clearPending();
    final bluetooth = _bluetooth;
    _bluetooth = null;
    _connectingHost = null;
    if (bluetooth != null) {
      try {
        await bluetooth.close().timeout(const Duration(seconds: 2));
      } on Object catch (error) {
        debugPrint('JustSayIt bluetooth close ignored: $error');
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _manualDisconnect = true;
    _connectionGeneration++;
    _reconnectTimer?.cancel();
    _bluetoothStateSubscription?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_closeSocket());
    super.dispose();
  }
}
