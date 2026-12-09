import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'auto_send_text_field.dart';
import 'connection_controller.dart';
import 'native_keyboard_send_bridge.dart';

const _ink = Color(0xff202d29);
const _accent = Color(0xff236957);
const _canvas = Color(0xfff4f3ee);
const _muted = Color(0xff78817b);
const _line = Color(0xffe4e7df);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = ConnectionController();
  await controller.initialize();
  runApp(JustSayItApp(controller: controller));
}

class JustSayItApp extends StatelessWidget {
  const JustSayItApp({super.key, required this.controller});

  final ConnectionController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Just Say It',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: _accent,
          primary: _accent,
          surface: Colors.white,
        ),
        scaffoldBackgroundColor: _canvas,
        useMaterial3: true,
        textTheme: const TextTheme(
          bodyMedium: TextStyle(color: _ink),
          bodySmall: TextStyle(color: _muted),
        ),
        switchTheme: SwitchThemeData(
          trackOutlineColor: WidgetStateProperty.resolveWith((states) =>
              states.contains(WidgetState.selected)
                  ? Colors.transparent
                  : const Color(0xffbac4ba)),
          thumbIcon: WidgetStateProperty.resolveWith((states) => Icon(
              states.contains(WidgetState.selected)
                  ? Icons.check_rounded
                  : Icons.remove_rounded,
              size: 15)),
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: _canvas,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(30))),
        ),
        snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          backgroundColor: _ink,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: _canvas,
          foregroundColor: _ink,
          surfaceTintColor: Colors.transparent,
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(56),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            textStyle:
                const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ),
      ),
      home: HomeScreen(controller: controller),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.controller});

  final ConnectionController controller;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _textController = TextEditingController();
  final _editorFocus = FocusNode();
  late final NativeKeyboardSendBridge _keyboardBridge;
  bool _nativeKeyboardEnabled = false;
  String? _handledAck;
  String? _lastClearedText;

  ConnectionController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _keyboardBridge = NativeKeyboardSendBridge(onSend: () {
      if (mounted &&
          controller.keyboardSend &&
          _editorFocus.hasFocus &&
          controller.isConnected &&
          controller.syncEnabled) {
        _send();
      }
    });
    controller.addListener(_onControllerChanged);
    _textController.addListener(_onTextChanged);
    _editorFocus.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    controller.removeListener(_onControllerChanged);
    _textController.removeListener(_onTextChanged);
    _textController.dispose();
    _editorFocus.removeListener(_onTextChanged);
    unawaited(_keyboardBridge.dispose());
    _editorFocus.dispose();
    controller.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    _syncKeyboardBridge();
    if (mounted) setState(() {});
  }

  void _syncKeyboardBridge() {
    final enabled = controller.keyboardSend && _editorFocus.hasFocus;
    if (enabled == _nativeKeyboardEnabled) return;
    _nativeKeyboardEnabled = enabled;
    unawaited(_keyboardBridge.setEnabled(enabled));
  }

  void _onControllerChanged() {
    _syncKeyboardBridge();
    final ack = controller.lastAckedMessageId;
    if (ack != null && ack != _handledAck) {
      _handledAck = ack;
      if (controller.lastAckedContent != null &&
          _textController.text == controller.lastAckedContent) {
        _lastClearedText = _textController.text;
        _textController.clear();
      }
    }
    if (mounted) setState(() {});
  }

  void _restoreLastText() {
    final text = _lastClearedText;
    if (text == null || _textController.text.isNotEmpty) return;
    _lastClearedText = null;
    _textController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  Future<void> _scan() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => ScannerScreen(
          onScanned: (value) async {
            try {
              await controller.pairFromQr(value);
              if (mounted) Navigator.of(context).pop();
            } catch (error) {
              if (!mounted) return;
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text('$error')));
              rethrow;
            }
          },
        ),
      ),
    );
  }

  Future<void> _chooseBluetooth() async {
    if (controller.server == null) return;
    try {
      final devices = await controller.pairedBluetoothDevices();
      if (!mounted) return;
      if (devices.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('请先在手机系统设置中与电脑完成蓝牙配对')),
        );
        return;
      }
      final address = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.fromLTRB(24, 0, 24, 16),
                child: Text('选择已配对的电脑',
                    style:
                        TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
              ),
              ...devices.map(
                (device) => ListTile(
                  leading: const Icon(Icons.bluetooth_rounded, color: _accent),
                  title: Text(device['name'] ?? '未知设备'),
                  onTap: () =>
                      Navigator.of(sheetContext).pop(device['address']),
                ),
              ),
            ],
          ),
        ),
      );
      if (address != null && address.isNotEmpty) {
        await controller.selectBluetoothDevice(address);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('读取蓝牙设备失败：$error')));
      }
    }
  }

  Future<void> _connectionSettings() async {
    _editorFocus.unfocus();
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: _canvas,
      isScrollControlled: true,
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
      builder: (sheetContext) => SafeArea(
        child: AnimatedBuilder(
          animation: controller,
          builder: (context, _) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Padding(
                  padding: EdgeInsets.fromLTRB(8, 0, 8, 4),
                  child: Text('连接设置',
                      style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          color: _ink)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 20),
                  child: Text(
                    controller.server == null
                        ? '首次扫描电脑二维码，之后通过蓝牙自动连接。'
                        : '${controller.server?.name ?? '我的电脑'} · 蓝牙连接',
                    style: const TextStyle(color: Color(0xff65726c)),
                  ),
                ),
                _ConnectionAction(
                  icon: Icons.qr_code_scanner_rounded,
                  title: controller.server == null ? '扫描电脑二维码' : '重新扫码配对',
                  subtitle: '扫描一次，保存这台电脑',
                  onTap: () => Navigator.of(sheetContext).pop('scan'),
                ),
                if (controller.server != null) ...<Widget>[
                  _ConnectionAction(
                    icon: Icons.refresh_rounded,
                    title: '重新连接',
                    subtitle: '通过蓝牙连接已保存的电脑',
                    onTap: () => Navigator.of(sheetContext).pop('reconnect'),
                  ),
                  _ConnectionAction(
                    icon: Icons.bluetooth_rounded,
                    title: '选择蓝牙设备',
                    subtitle: '更改已配对电脑的蓝牙设备',
                    onTap: () => Navigator.of(sheetContext).pop('bluetooth'),
                  ),
                  _ConnectionAction(
                    icon: Icons.link_off_rounded,
                    title: '断开连接',
                    onTap: () => Navigator.of(sheetContext).pop('disconnect'),
                  ),
                  _ConnectionAction(
                    icon: Icons.delete_outline_rounded,
                    title: '清除配对',
                    subtitle: '下次使用需要重新扫码',
                    onTap: () => Navigator.of(sheetContext).pop('clear'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'scan':
        await _scan();
      case 'reconnect':
        await controller.connect();
      case 'bluetooth':
        await _chooseBluetooth();
      case 'disconnect':
        await controller.disconnect();
      case 'clear':
        await controller.clearPairing();
      default:
        break;
    }
  }

  void _send() {
    if (controller.isSending || _textController.text.trim().isEmpty) return;
    if (!controller.sendText(_textController.text)) {
      final message = controller.server == null ? '请先连接电脑' : '当前未连接或电脑已暂停接收输入';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasDraft = _textController.text.isNotEmpty;
    final canRestore = !hasDraft && _lastClearedText != null;
    final canSend = controller.isConnected &&
        controller.syncEnabled &&
        !controller.isSending &&
        _textController.text.trim().isNotEmpty;
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        toolbarHeight: keyboardVisible ? 52 : 72,
        titleSpacing: 20,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const _BrandMark(),
            const SizedBox(width: 10),
            const Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('Just Say It',
                    style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 21,
                        letterSpacing: -0.7)),
              ),
            ),
            if (keyboardVisible) ...<Widget>[
              const SizedBox(width: 10),
              Icon(Icons.circle,
                  size: 7, color: controller.isConnected ? _accent : _muted),
            ],
          ],
        ),
        actions: <Widget>[
          IconButton.outlined(
            onPressed: _connectionSettings,
            tooltip: '连接设置',
            style: IconButton.styleFrom(
              side: const BorderSide(color: _line),
              backgroundColor: Colors.white.withValues(alpha: 0.7),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            icon: const Icon(Icons.tune_rounded, size: 21),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(builder: (context, constraints) {
          final textScale = MediaQuery.textScalerOf(context).scale(17) / 17;
          final compact =
              keyboardVisible || constraints.maxHeight < 600 || textScale > 1.3;
          final veryShort = constraints.maxHeight < 220;
          final lineHeight = MediaQuery.textScalerOf(context).scale(17) * 1.55;
          final available = constraints.maxHeight -
              (keyboardVisible ? (veryShort ? 32 : 106) : 260) -
              (textScale > 1.3 ? 60 : 0);
          final maxLines = (available / lineHeight).floor().clamp(1, 8);
          final minLines = (compact ? 2 : 5).clamp(1, maxLines);
          final options = <Widget>[
            const SizedBox(height: 22),
            const Text('发送偏好',
                style: TextStyle(
                    fontSize: 12,
                    letterSpacing: 1,
                    color: _muted,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Expanded(
                    child: _SendOptionCard(
                      icon: Icons.keyboard_rounded,
                      title: '键盘确认即发送',
                      subtitle: '手机确认键发送文字',
                      value: controller.keyboardSend,
                      onChanged: controller.setKeyboardSend,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _SendOptionCard(
                      icon: Icons.keyboard_return_rounded,
                      title: '发送后自动回车',
                      subtitle: '电脑粘贴后按 Enter',
                      value: controller.autoEnter,
                      onChanged: controller.setAutoEnter,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: canRestore ? _restoreLastText : null,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                side: const BorderSide(color: _line),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
              icon: const Icon(Icons.undo_rounded, size: 18),
              label: const Text('撤回上次输入'),
            ),
            const SizedBox(height: 9),
            Text(
              hasDraft && _lastClearedText != null
                  ? '先清空当前草稿，即可恢复上次内容'
                  : '仅恢复手机草稿，不影响电脑上的内容',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, color: _muted, height: 1.5),
            ),
            if (controller.error != null) ...<Widget>[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                    color: const Color(0xffffefea),
                    borderRadius: BorderRadius.circular(14)),
                child: Text(controller.error!,
                    style: const TextStyle(
                        color: Color(0xff994b38), fontSize: 12, height: 1.5)),
              ),
            ],
            const SizedBox(height: 24),
          ];
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (!compact) ...<Widget>[
                  const SizedBox(height: 16),
                  const Text('想到，就说出来。',
                      style: TextStyle(
                          fontSize: 30,
                          height: 1.25,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1.1,
                          color: _ink)),
                  const SizedBox(height: 8),
                  const Text('从手机到电脑，让表达更顺手。',
                      style:
                          TextStyle(color: _muted, fontSize: 13, height: 1.5)),
                  const SizedBox(height: 24),
                ],
                if (!keyboardVisible && !veryShort) ...<Widget>[
                  _StatusBanner(
                      controller: controller, onConnect: _connectionSettings),
                  const SizedBox(height: 16),
                ],
                Container(
                  key: const ValueKey('input-card'),
                  padding: EdgeInsets.all(veryShort ? 12 : 18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(26),
                    border: Border.all(
                        color: _editorFocus.hasFocus
                            ? _accent.withValues(alpha: 0.35)
                            : _line),
                    boxShadow: const <BoxShadow>[
                      BoxShadow(
                          color: Color(0x08212f29),
                          blurRadius: 28,
                          offset: Offset(0, 10)),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (!veryShort) ...<Widget>[
                        Row(
                          children: <Widget>[
                            const Icon(Icons.notes_rounded,
                                color: _accent, size: 19),
                            const SizedBox(width: 7),
                            const Expanded(
                              child: Text('输入内容',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: _ink)),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                  '${_textController.text.characters.length} 字',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: _muted, fontSize: 11)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                      ],
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Expanded(
                            child: AutoSendTextField(
                              controller: _textController,
                              focusNode: _editorFocus,
                              keyboardSend: controller.keyboardSend,
                              onSend: canSend ? _send : null,
                              minLines: minLines,
                              maxLines: maxLines,
                            ),
                          ),
                          const SizedBox(width: 12),
                          _SendButton(
                            sending: controller.isSending,
                            onPressed: canSend ? _send : null,
                          ),
                        ],
                      ),
                      if (!compact) ...<Widget>[
                        const SizedBox(height: 18),
                        const Divider(height: 1, color: _line),
                        const SizedBox(height: 12),
                        const Row(
                          children: <Widget>[
                            Icon(Icons.mic_none_rounded,
                                color: _muted, size: 16),
                            SizedBox(width: 6),
                            Expanded(
                              child: Text('用键盘麦克风说话，也可以直接打字',
                                  style:
                                      TextStyle(fontSize: 11, color: _muted)),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    key: const ValueKey('send-preferences'),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: options,
                    ),
                  ),
                ),
              ],
            ),
          );
        }),
      ),
    );
  }
}

class _BrandMark extends StatelessWidget {
  const _BrandMark();

  @override
  Widget build(BuildContext context) => Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: _accent,
          borderRadius: BorderRadius.circular(11),
        ),
        child: const Icon(Icons.graphic_eq_rounded,
            size: 22, color: Color(0xffe7f5cc)),
      );
}

class _SendButton extends StatelessWidget {
  const _SendButton({required this.sending, this.onPressed});

  final bool sending;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final largeText = MediaQuery.textScalerOf(context).scale(13) > 20;
    return Tooltip(
      message: '发送到电脑',
      child: SizedBox(
        width: 64,
        height: 112,
        child: FilledButton(
          key: const ValueKey('send-to-computer'),
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            disabledBackgroundColor: const Color(0xffe2e9e3),
            disabledForegroundColor: const Color(0xff8a9c91),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
            minimumSize: Size.zero,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          ),
          child: Semantics(
            label: sending ? '正在发送到电脑' : '发送到电脑',
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                if (sending)
                  const SizedBox(
                    width: 23,
                    height: 23,
                    child: CircularProgressIndicator(
                        color: Colors.white, strokeWidth: 2),
                  )
                else
                  const Icon(Icons.arrow_upward_rounded, size: 27),
                if (!largeText) ...<Widget>[
                  const SizedBox(height: 10),
                  Text(sending ? '发送中' : '发送',
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w600)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SendOptionCard extends StatelessWidget {
  const _SendOptionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Material(
        color: value ? const Color(0xffe9efe5) : const Color(0xffeeefea),
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 12, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(icon, color: _accent, size: 20),
                  const Spacer(),
                  Semantics(
                    label: title,
                    child: Switch(
                      value: value,
                      onChanged: onChanged,
                    ),
                  ),
                ],
              ),
              Text(title,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w700, color: _ink)),
              const SizedBox(height: 4),
              Text(subtitle,
                  style: const TextStyle(
                      fontSize: 11, color: _muted, height: 1.4)),
            ],
          ),
        ),
      );
}

class _ConnectionAction extends StatelessWidget {
  const _ConnectionAction({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        leading: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
              color: const Color(0xffe9ede4),
              borderRadius: BorderRadius.circular(13)),
          child: Icon(icon, color: _accent, size: 21),
        ),
        title: Text(title, style: const TextStyle(fontSize: 15, color: _ink)),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!,
                style: const TextStyle(fontSize: 12, color: Color(0xff738078))),
        trailing:
            const Icon(Icons.chevron_right_rounded, size: 19, color: _muted),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        onTap: onTap,
      );
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.controller, required this.onConnect});

  final ConnectionController controller;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (controller.status) {
      ConnectionStatus.connected => ('已连接', const Color(0xff3b8a6b)),
      ConnectionStatus.connecting => ('连接中…', const Color(0xffa77934)),
      ConnectionStatus.reconnecting => ('等待重连…', const Color(0xffa77934)),
      ConnectionStatus.disconnected => ('未连接', const Color(0xff8b958f)),
    };
    final paired = controller.server != null;
    final detail = controller.isConnected
        ? (controller.syncEnabled ? '蓝牙已就绪，随时开始输入' : '电脑端已暂停接收输入')
        : paired
            ? '打开电脑端，等待蓝牙连接'
            : '首次使用，先连接你的电脑';
    return Material(
      color: const Color(0xffe9ede4),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onConnect,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: <Widget>[
              const Icon(Icons.desktop_windows_rounded,
                  color: _accent, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(paired ? controller.server?.name ?? '我的电脑' : '连接你的电脑',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: _ink)),
                    const SizedBox(height: 3),
                    Text(detail,
                        style: const TextStyle(
                            fontSize: 10, color: _muted, height: 1.4)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (paired)
                Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                  Icon(Icons.circle, size: 6, color: color),
                  const SizedBox(width: 5),
                  Text(label,
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: color)),
                ])
              else
                TextButton(
                  onPressed: onConnect,
                  style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8)),
                  child: const Text('连接电脑', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key, required this.onScanned});

  final Future<void> Function(String value) onScanned;

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  bool _handled = false;

  Future<void> _handleCapture(BarcodeCapture capture) async {
    if (_handled) return;
    final values =
        capture.barcodes.map((barcode) => barcode.rawValue).whereType<String>();
    final value = values.isEmpty ? null : values.first;
    if (value == null || value.isEmpty) return;
    _handled = true;
    try {
      await widget.onScanned(value);
    } catch (_) {
      // Keep the scanner available after an invalid or unsupported QR code.
      _handled = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('扫描电脑二维码')),
      body: MobileScanner(
        onDetect: _handleCapture,
        overlayBuilder: (context, constraints) => IgnorePointer(
          child: SafeArea(
            child: Column(
              children: <Widget>[
                const SizedBox(height: 28),
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 24),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                  decoration: BoxDecoration(
                    color: _ink.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: const Text('打开电脑端，将二维码放入框内',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white, fontSize: 13)),
                ),
                const Spacer(),
                Container(
                  width: (constraints.maxWidth * 0.72).clamp(180, 300),
                  height: (constraints.maxWidth * 0.72).clamp(180, 300),
                  decoration: BoxDecoration(
                    border:
                        Border.all(color: const Color(0xffd5edb4), width: 3),
                    borderRadius: BorderRadius.circular(28),
                  ),
                ),
                const Spacer(),
                Container(
                  margin: const EdgeInsets.fromLTRB(24, 20, 24, 30),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: _ink.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Icons.bluetooth_rounded,
                          color: Color(0xffd5edb4), size: 19),
                      SizedBox(width: 8),
                      Flexible(
                          child: Text('只需扫描一次，下次蓝牙自动连接',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  height: 1.5))),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        errorBuilder: (context, error, child) {
          final details = error.errorDetails;
          final diagnostic = <String>[
            '错误类型：${details?.code ?? error.errorCode.name}',
            '原因：${details?.message ?? error.errorCode.message}',
            if (details?.details != null) '系统详情：${details!.details}',
          ].join('\n');

          return ColoredBox(
            color: Colors.black,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: SingleChildScrollView(
                    child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const Icon(Icons.camera_alt_outlined,
                        color: Colors.white, size: 40),
                    const SizedBox(height: 16),
                    const Text('扫码相机启动失败',
                        style: TextStyle(color: Colors.white, fontSize: 18)),
                    const SizedBox(height: 12),
                    SelectableText(diagnostic,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white70)),
                    const SizedBox(height: 20),
                    FilledButton.tonal(
                      onPressed: () => Navigator.of(context).maybePop(),
                      child: const Text('返回后重试'),
                    ),
                  ],
                )),
              ),
            ),
          );
        },
      ),
    );
  }
}
