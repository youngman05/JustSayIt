import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'auto_send_text_field.dart';
import 'connection_controller.dart';

const _ink = Color(0xff173e3c);
const _accent = Color(0xff216b62);
const _canvas = Color(0xfff7f7f2);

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
  String? _handledAck;
  String? _lastClearedText;

  ConnectionController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.addListener(_onControllerChanged);
    _textController.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    controller.removeListener(_onControllerChanged);
    _textController.removeListener(_onTextChanged);
    _textController.dispose();
    controller.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    if (mounted) setState(() {});
  }

  void _onControllerChanged() {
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
                  leading: const Icon(Icons.bluetooth),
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
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: _canvas,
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
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 76,
        titleSpacing: 22,
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            DecoratedBox(
              decoration: BoxDecoration(
                color: _ink,
                borderRadius: BorderRadius.all(Radius.circular(12)),
              ),
              child: Padding(
                padding: EdgeInsets.all(9),
                child: Icon(Icons.graphic_eq_rounded,
                    color: Colors.white, size: 22),
              ),
            ),
            SizedBox(width: 11),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text('Just Say It',
                    style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 22,
                        letterSpacing: -0.5)),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          IconButton(
            onPressed: _connectionSettings,
            tooltip: '连接设置',
            icon: const Icon(Icons.tune_rounded),
          ),
          const SizedBox(width: 10),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 28),
          children: <Widget>[
            _StatusBanner(
                controller: controller, onConnect: _connectionSettings),
            const SizedBox(height: 28),
            const Text('把想法，说给电脑。',
                style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
                    color: _ink)),
            const SizedBox(height: 8),
            const Text('用熟悉的输入法表达，确认后轻触发送。',
                style: TextStyle(
                    color: Color(0xff738078), fontSize: 13, height: 1.5)),
            const SizedBox(height: 20),
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: const Color(0xffe1e6dd)),
                boxShadow: const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x06173e3c),
                    blurRadius: 24,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      const Icon(Icons.edit_note_rounded,
                          color: _accent, size: 23),
                      const SizedBox(width: 8),
                      const Text('输入内容',
                          style: TextStyle(
                              fontWeight: FontWeight.w600, color: _ink)),
                      const Spacer(),
                      Text('${_textController.text.characters.length} 字',
                          style: const TextStyle(
                              color: Color(0xff8b958f), fontSize: 12)),
                    ],
                  ),
                  const SizedBox(height: 18),
                  AutoSendTextField(controller: _textController),
                  const SizedBox(height: 14),
                  const Divider(color: Color(0xffedf0e9), height: 1),
                  const SizedBox(height: 12),
                  const Row(
                    children: <Widget>[
                      Icon(Icons.mic_none_rounded,
                          color: Color(0xff8b958f), size: 17),
                      SizedBox(width: 6),
                      Expanded(
                        child: Text('轻触键盘上的麦克风，开始语音输入',
                            style: TextStyle(
                                color: Color(0xff8b958f), fontSize: 11)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: canSend ? _send : null,
              icon: controller.isSending
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.arrow_upward_rounded, size: 20),
              label: Text(controller.isSending ? '正在发送…' : '发送到电脑'),
            ),
            const SizedBox(height: 18),
            Material(
              color: const Color(0xffedf1e9),
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              child: SwitchListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 18),
                  title: const Text('发送后自动回车',
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: _ink)),
                  subtitle: const Text('在电脑上粘贴后按下 Enter',
                      style: TextStyle(fontSize: 11, color: Color(0xff738078))),
                  value: controller.autoEnter,
                  onChanged: controller.setAutoEnter),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: canRestore ? _restoreLastText : null,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                side: const BorderSide(color: Color(0xffd7dfd3)),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
              icon: const Icon(Icons.undo_rounded, size: 19),
              label: const Text('撤回上次输入'),
            ),
            const SizedBox(height: 8),
            Text(
              hasDraft && _lastClearedText != null
                  ? '先清空当前草稿，即可恢复上次内容'
                  : '仅恢复到手机输入框，不会再次发送到电脑',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, color: Color(0xff8b958f)),
            ),
            if (controller.error != null) ...<Widget>[
              const SizedBox(height: 18),
              Text(controller.error!,
                  style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 12)),
            ],
          ],
        ),
      ),
    );
  }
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
        leading: Icon(icon, color: _accent),
        title: Text(title, style: const TextStyle(fontSize: 15, color: _ink)),
        subtitle: subtitle == null
            ? null
            : Text(subtitle!,
                style: const TextStyle(fontSize: 12, color: Color(0xff738078))),
        trailing: const Icon(Icons.chevron_right_rounded, size: 19),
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
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xffe8efe6),
        borderRadius: BorderRadius.circular(22),
      ),
      padding: const EdgeInsets.all(18),
      child: Row(
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.75),
              borderRadius: BorderRadius.circular(15),
            ),
            child: const Icon(Icons.desktop_windows_rounded,
                color: _accent, size: 25),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(Icons.circle, color: color, size: 7),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        paired
                            ? '${controller.server?.name ?? '我的电脑'} · $label'
                            : label,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: _ink,
                            fontSize: 14),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(detail,
                    style: const TextStyle(
                        color: Color(0xff738078), fontSize: 11, height: 1.4)),
              ],
            ),
          ),
          if (!paired) ...<Widget>[
            const SizedBox(width: 6),
            TextButton(
              onPressed: onConnect,
              style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8)),
              child: const Text('连接电脑', style: TextStyle(fontSize: 12)),
            ),
          ],
        ],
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
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
