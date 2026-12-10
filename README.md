# JustSayIt

用手机语音输入，在 Windows 电脑上直接打字。手机使用你已安装的系统输入法，JustSayIt 通过蓝牙把编辑好的文字发送到电脑当前光标位置。

当前已发布版本 **0.3.0**，支持 **Android + Windows**，使用 Bluetooth Classic RFCOMM，无需 Wi-Fi。新版包含下述手机界面与键盘发送改进，变更记录见 [CHANGELOG.md](CHANGELOG.md)。

- **连接一次，之后自动连接**：首次在系统中完成蓝牙配对，再扫描电脑二维码保存连接凭据。
- **并排输入与发送**：暖白与森林绿界面，输入框右侧放置固定 `64×112` 的发送按钮，输入框增长时按钮尺寸保持不变。
- **键盘确认即发送**：开启后可用手机键盘的发送或确定动作提交文字，默认关闭并记住设置。
- **发送后自动回车**：点击“发送到电脑”后粘贴文字，可选择同时模拟一次 Enter；开关默认开启并记住设置。
- **撤回上次输入**：电脑回执成功后清空手机文本框，点击撤回可把最近一次清空的原文恢复到手机。
- **保留草稿**：发送失败或回执超时保留文字；等待回执期间禁止重复发送。

## 手机端界面

手机端主界面，展示电脑连接状态、文本输入与发送偏好设置。

<p align="center">
  <img src="docs/images/mobile-home.jpg" alt="JustSayIt 手机端主界面：电脑连接状态、文本输入框、发送按钮与发送偏好设置" width="360">
</p>

## 下载与安装

在 [Releases](https://github.com/youngman05/JustSayIt/releases/latest) 下载：

| 文件 | 用途 |
| --- | --- |
| `JustSayIt-Android.apk` | Android 安装包 |
| `JustSayIt-Windows-x64.zip` | Windows 桌面端，解压后运行 |
| `SHA256SUMS.txt` | 安装包 SHA-256 校验值 |

**Windows**：解压完整压缩包，双击其中的 `JustSayIt.exe`。请保留同目录中的依赖文件。关闭窗口即停止连接服务。

**Android**：把 APK 复制到手机后点击安装；按系统提示允许当前文件管理器安装应用。也可以把下载的 APK 放到源码根目录，通过已授权的 USB 调试连接安装：

```powershell
.\install-to-phone.ps1
```

脚本需要 Android SDK Platform-Tools，并且只连接一台已授权的手机。安装包作为 Release 附件提供，不存入源码 Git 历史。

0.3.0 更新 Android 客户端，可覆盖安装官方发布的 0.2.0 APK。Windows 桌面端沿用 0.2.0 的安装包，已安装的电脑端可继续使用。

## 首次连接

1. 开启手机和电脑蓝牙，在两端系统设置中完成蓝牙配对。
2. 打开 Windows 桌面端，等待显示“蓝牙等待连接”。
3. 打开手机 App，在右上角“连接设置”中选择“扫描电脑二维码”，扫描桌面窗口二维码并授予所需权限。
4. 连接成功后，把电脑光标放进目标输入框，在手机输入文字并点击“发送到电脑”。

之后打开两端应用即可自动连接，断线会自动重试。二维码保留在连接设置中，用于首次连接、更换电脑或配对信息失效时重新配置。有效的旧蓝牙配对会在升级时保留。

手机界面采用暖白背景、森林绿发送按钮与白色输入卡，减少卡片堆叠。固定 `64×112` 的发送按钮与输入框并排；输入文字增加时文本框按可用空间增长，按钮保持固定尺寸。

两个并排开关分别控制独立动作，设置都会保存：

- **键盘确认即发送**：默认关闭，键盘保留多行换行。开启后，App 请求输入法显示发送动作，响应输入法明确发出的发送（send）或确定（done）动作，将文字发到电脑当前光标处。
- **发送后自动回车**：默认开启，控制电脑粘贴文字后是否模拟一次 Enter；Enter 在目标软件中可能表示发送，也可能表示换行。

语音停顿、识别文字更新及输入法 composing（组词）状态变化都不会触发发送。键盘发送依赖输入法发出明确提交动作；Android 也兼容明确的换行／Enter 按键动作；文字里的换行不作为发送信号。手动点击“发送到电脑”始终可用。

“撤回上次输入”只恢复手机文本框，不改变电脑上已经输入的内容，也不会再次发送。仅保留本次打开 App 期间最近一条成功发送后被清空的原文；为避免覆盖新草稿，文本框有内容时不可撤回，恢复一次后记录被消耗。

## 从源码运行与构建

### Windows 桌面端

需要 Windows、可用的蓝牙适配器，以及包含 Tkinter 的 Python 3.10 或更高版本。

在仓库根目录运行：

```powershell
python -m pip install -r desktop/requirements.txt
python desktop/app.py
```

构建无终端桌面应用并创建桌面快捷方式：

```powershell
.\desktop\build-desktop.ps1
```

产物位于 `desktop/dist/JustSayIt/`。之后可双击桌面“Just Say It”快捷方式，或运行根目录 `start-desktop.bat`。单独为已解压的程序创建快捷方式时，可指定实际路径：

```powershell
.\desktop\install-desktop-shortcut.ps1 -ExePath 'D:\Apps\JustSayIt\JustSayIt.exe'
```

### Android 客户端

安装 Flutter SDK、Android SDK，以及与工程 Gradle/Android 插件兼容的 JDK。当前依赖锁文件要求 Flutter >=3.44.0、Dart >=3.13.0。先用 `flutter doctor` 检查工具链；本机 SDK 路径由 Flutter 生成到 `mobile/android/local.properties`，无需提交。

```powershell
cd mobile
flutter pub get
flutter build apk --release
```

产物位于 `mobile/build/app/outputs/flutter-apk/app-release.apk`。详细说明见 [手机端 README](mobile/README.md)。

当前个人使用版的 release 构建仍使用本机 Android debug 签名，未提供签名密钥。不同机器生成的 APK 不保证可覆盖安装已有版本；正式分发前应配置并妥善保管独立的 release 签名。release 暂时关闭 R8/资源压缩，以避免已发现的扫码初始化问题。

### 验证

在仓库根目录验证桌面逻辑：

```powershell
python -m unittest discover -s desktop/tests -v
```

在 `mobile/` 目录验证手机端：

```powershell
flutter analyze
flutter test
```

0.2.0 已通过 16 项 Python 测试、37 项 Flutter 测试及 Flutter 静态分析，并完成 Windows/Android 构建。真机已验证蓝牙认证、文本与回车、回执清空、撤回恢复及 App 重启后重连；系统蓝牙关闭再开启的独立场景尚待现场验收。

0.3.0 已通过 55 项 Flutter 测试、Flutter 静态分析、Dart 格式检查及 16 项 Python 测试。新版界面与键盘展开后的发送按钮可见性已做真机检查；完整真机键盘提交动作尚待现场验收。

## 排查连接问题

- 确认两端系统蓝牙已配对且开启，电脑端显示“蓝牙等待连接”，再在手机连接设置中点“重新连接”。
- 配对信息失效时重新扫码；二维码含连接凭据，请只在自己的设备间使用。
- 如果桌面端提示通道被占用，关闭重复的 JustSayIt 实例后重启；已保存的蓝牙通道不会自动更换。
- 确认电脑焦点位于目标输入框。桌面回执表示输入操作已执行，不代表目标软件已接受或发出消息。

桌面配置与诊断日志位于 `%LOCALAPPDATA%\JustSayIt\`，其中 `desktop.json` 含配对凭据，不应公开分享。

## 工程结构

```text
desktop/                 Windows Python 桌面端及单元测试
mobile/                  Flutter Android 客户端及测试
protocol.md              蓝牙 JSON 通信协议
install-to-phone.ps1     USB 调试安装脚本
start-desktop.bat        桌面端启动入口
CHANGELOG.md             版本变更记录
```

当前只支持 Android 与 Windows。release APK 使用蓝牙和扫码相机权限，不申请 Internet 权限；语音识别由手机输入法完成，其联网行为取决于所使用的输入法。

## 参考项目

本项目的使用场景与早期方案参考了 [Voicing](https://github.com/kevinlasnh/Voicing)（MIT，Copyright © 2026 kevinlasnh）。JustSayIt 的功能、协议和构建说明以本仓库文档为准。
