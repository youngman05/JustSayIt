# JustSayIt 协议

两端仅使用 Bluetooth Classic RFCOMM。每条消息都是 UTF-8 JSON 对象，并以换行符 `\n` 分帧；单条文本正文限制为 16 KiB。

## 二维码

```json
{
  "v": 1,
  "type": "just_say_it",
  "device_id": "随机设备 ID",
  "name": "DESKTOP",
  "os": "windows",
  "token": "持久化配对 Token",
  "bluetooth_address": "02:AA:BB:CC:DD:01",
  "bluetooth_channel": 10
}
```

设备 ID、Token、蓝牙地址和通道为必需字段。手机兼容旧二维码，忽略其中的 IP/端口；旧保存数据中有效的蓝牙配对会保留并迁移。缺少蓝牙信息的二维码不能配对。

使用前需先在 Windows 与 Android 系统设置中完成经典蓝牙配对。默认 RFCOMM 通道为 `10`，首次启动可寻找可用通道，已有配对通道跨重启保持。Windows 固定通道服务未注册 SDP UUID，Android 使用固定通道 API。

连接顺序：保存二维码配对信息 → 直接连接蓝牙地址和 RFCOMM 通道 → hello/Token 握手 → 收到 connected。连接失败后自动重试；认证失效时停止重试并提示重新扫码。

## 握手

手机建立连接后必须先发送：

```json
{"type":"hello","protocol":1,"device_id":"手机设备 ID","token":"二维码中的 Token"}
```

桌面端验证成功后发送 `connected`。失败则返回 `error` 并关闭连接。桌面端同时兼容 `auth` 作为调试客户端的握手类型。

## 文本同步

```json
{
  "type": "text",
  "message_id": "客户端生成的消息 ID",
  "content": "要粘贴的文本",
  "send_mode": "submit",
  "auto_enter": true
}
```

`send_mode` 支持 `submit`、`shadow` 和 `commit`。MVP 先使用 `submit`；`commit` 只按 Enter，`shadow` 用于后续的增量输入。

桌面端处理完成后返回：

```json
{"type":"ack","id":"消息 ID","ok":true,"clear_input":true}
```

桌面回执同时带 `id` 和 `message_id`。手机只处理与当前发送 ID 匹配的回执；失败或无回执时保留草稿，不自动重发。成功且 `clear_input=true` 时，只有仍与发送原文相同的草稿才会清空。撤回在手机本地处理，不产生协议消息。

## 心跳

```json
{"type":"ping"}
{"type":"pong","sync_enabled":true}
```

客户端每 15 秒发送一次 ping，连续 30 秒没有 pong 就重连。
