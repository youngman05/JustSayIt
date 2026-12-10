# JustSayIt Android 客户端

Flutter Android 客户端通过二维码保存电脑连接凭据，使用 Bluetooth Classic RFCOMM 直连 Windows。首次使用前，在系统设置中完成手机与电脑的蓝牙配对，再从 App 右上角“连接设置”扫描电脑二维码。之后启动时自动连接，断线后重试。

安装包及双端使用说明见 [项目 README](../README.md) 和 [Releases](https://github.com/youngman05/JustSayIt/releases/latest)。当前已发布的应用版本为 `0.3.0+3`，Android 包名为 `com.justsayit.app`，包含下述界面重设计与键盘发送改进。公开 APK 可覆盖升级 0.2.0，保留有效配对与已有设置。

## 输入与撤回

手机界面采用暖白背景、森林绿主按钮与白色输入卡，减少卡片堆叠。输入框右侧为固定 `64×112` 的“发送到电脑”按钮；输入内容增加时文本框按可用空间增长，按钮保持固定尺寸。

两个并排开关独立保存设置：

- **键盘确认即发送**：默认关闭，键盘保留多行换行。开启时请求输入法使用发送（send）动作，响应明确的 send 或 done（确定）提交，把文字发送到电脑光标所在输入框。Android 同时兼容明确的换行／Enter 按键动作；粘贴或语音文本中的换行不会触发发送。
- **发送后自动回车**：默认开启，控制电脑粘贴后是否模拟一次 Enter，与手机键盘是否触发发送无关。

语音停顿、识别文字更新及 composing（组词）状态变化都不发送。键盘发送取决于输入法是否发出明确提交动作；也可直接点击旁边的发送按钮。

收到与本次发送 ID 匹配的成功 ACK，且草稿仍与发送原文一致时，才清空文本框。失败或超时保留草稿，不自动重发。“撤回上次输入”一次性恢复本次打开 App 期间最近被清空的完整原文，仅写入手机文本框；当前草稿非空时禁用，避免覆盖。

## 开发与构建

准备 Flutter SDK（当前锁文件要求 Flutter >=3.44.0、Dart >=3.13.0）、Android SDK 和与工程 Gradle/Android 插件兼容的 JDK，先运行 `flutter doctor` 检查环境。在本目录执行：

```powershell
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

APK 生成在 `build/app/outputs/flutter-apk/app-release.apk`。`android/local.properties` 中的 SDK 路径由本机 Flutter 工具生成，不提交到 Git。

当前 release 使用本机 debug 签名，仓库不包含签名密钥。不同机器构建的 APK 不保证可覆盖安装已有版本；正式分发应配置独立 release 签名。为避免已发现的 release 扫码初始化问题，当前关闭 R8 和资源压缩。

## 权限与连接

release 使用蓝牙与扫码相机权限，显式移除传递依赖带来的 `INTERNET` 和 `ACCESS_NETWORK_STATE`，无需 Wi-Fi。debug/profile 构建可保留 Flutter 开发工具所需网络权限。语音识别由手机输入法负责，其联网行为取决于输入法。

旧配对数据中的有效 Token、电脑 ID 和蓝牙信息会迁移保留。App 重启后重连已完成真机验证；系统蓝牙关闭再开启的独立场景尚待现场验收。通信格式见 [protocol.md](../protocol.md)。
