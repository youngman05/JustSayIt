"""JustSayIt Windows desktop MVP.

The process owns a Bluetooth RFCOMM server and a Tkinter status window. Text is
inserted with the clipboard so Unicode and Chinese input do not depend on
keyboard layout.
"""

from __future__ import annotations

import argparse
import asyncio
import csv
import json
import logging
import os
import secrets
import socket
import subprocess
import tempfile
import threading
import time
import uuid
from dataclasses import dataclass
from logging.handlers import RotatingFileHandler
from pathlib import Path
from typing import Any, Callable

import qrcode

from bluetooth_server import BluetoothServer, find_available_channel


APP_NAME = "JustSayIt"
PROTOCOL_VERSION = 1
DEFAULT_BLUETOOTH_CHANNEL = 10
MAX_TEXT_BYTES = 16 * 1024
AUTO_ENTER_DELAY = 0.35
CLIPBOARD_RESTORE_DELAY = 0.12

def get_bluetooth_address() -> str | None:
    """Return the local Bluetooth radio address reported by Windows."""
    try:
        completed = subprocess.run(
            ["getmac", "/v", "/fo", "csv", "/nh"],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=3,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return None

    for row in csv.reader(completed.stdout.splitlines()):
        if len(row) < 3:
            continue
        adapter_text = " ".join(row[:2]).lower()
        raw_address = row[2].strip().replace("-", ":")
        if "bluetooth" not in adapter_text or raw_address.count(":") != 5:
            continue
        parts = raw_address.split(":")
        if all(len(part) == 2 and all(char in "0123456789abcdefABCDEF" for char in part)
               for part in parts):
            return raw_address.upper()
    return None


def _new_device_id() -> str:
    return uuid.uuid4().hex


def _new_pairing_token() -> str:
    return secrets.token_urlsafe(24)


def get_config_directory() -> Path:
    """Return the per-user configuration directory."""
    local_app_data = os.environ.get("LOCALAPPDATA")
    if local_app_data:
        return Path(local_app_data) / APP_NAME
    return Path.home() / ".local" / "share" / APP_NAME


def load_desktop_config(
    *,
    token: str = "",
    config_path: Path | None = None,
) -> DesktopConfig:
    """Load a stable desktop identity and persist it on first launch."""
    path = config_path or get_config_directory() / "desktop.json"
    saved: dict[str, Any] = {}
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
        if isinstance(value, dict):
            saved = value
    except FileNotFoundError:
        pass
    except (OSError, json.JSONDecodeError):
        logging.warning("无法读取桌面配置，将重新生成本机配对信息", exc_info=True)

    try:
        saved_channel = int(saved.get("bluetooth_channel", DEFAULT_BLUETOOTH_CHANNEL))
        if not 1 <= saved_channel <= 30:
            saved_channel = DEFAULT_BLUETOOTH_CHANNEL
    except (TypeError, ValueError):
        saved_channel = DEFAULT_BLUETOOTH_CHANNEL

    config = DesktopConfig(
        bluetooth_channel=saved_channel,
        device_id=str(saved.get("device_id", "")),
        device_name=str(saved.get("device_name", "")),
        token=token or str(saved.get("token", "")),
        bluetooth_address=str(saved.get("bluetooth_address", "")),
    )
    # Once paired, the phone reconnects to this exact RFCOMM channel. Keep it
    # stable across restarts rather than silently invalidating its saved pairing
    # when another instance still occupies the channel.
    if config.bluetooth_address and "bluetooth_channel" not in saved:
        selected_channel = find_available_channel(
            config.bluetooth_address,
            config.bluetooth_channel,
        )
        if selected_channel is not None:
            if selected_channel != config.bluetooth_channel:
                logging.warning(
                    "RFCOMM 通道 %s 已被占用，JustSayIt 改用通道 %s",
                    config.bluetooth_channel,
                    selected_channel,
                )
            config.bluetooth_channel = selected_channel
    if not token:
        save_desktop_config(config, path)
    return config


def save_desktop_config(config: DesktopConfig, path: Path | None = None) -> None:
    """Atomically save pairing identity outside the application folder."""
    destination = path or get_config_directory() / "desktop.json"
    temporary_path: Path | None = None
    try:
        destination.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile(
            mode="w",
            encoding="utf-8",
            dir=destination.parent,
            prefix=f"{destination.name}.",
            suffix=".tmp",
            delete=False,
        ) as temporary_file:
            temporary_path = Path(temporary_file.name)
            json.dump(
                {
                    "device_id": config.device_id,
                    "device_name": config.device_name,
                    "token": config.token,
                    "bluetooth_address": config.bluetooth_address,
                    "bluetooth_channel": config.bluetooth_channel,
                },
                temporary_file,
                ensure_ascii=False,
                indent=2,
            )
            temporary_file.write("\n")
        os.replace(temporary_path, destination)
    except OSError:
        logging.exception("无法保存桌面配对信息；下次启动可能需要重新配对")
        if temporary_path is not None:
            try:
                temporary_path.unlink(missing_ok=True)
            except OSError:
                logging.debug("无法清理临时桌面配置文件", exc_info=True)


def configure_logging() -> Path:
    """Write diagnostics to a rotating log for windowed desktop builds."""
    log_path = get_config_directory() / "desktop.log"
    log_path.parent.mkdir(parents=True, exist_ok=True)
    handler = RotatingFileHandler(
        log_path,
        maxBytes=1_000_000,
        backupCount=3,
        encoding="utf-8",
    )
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s [%(levelname)s] %(message)s",
        handlers=[handler],
        force=True,
    )
    return log_path


def build_qr_payload(
    *,
    device_id: str,
    name: str,
    token: str,
    bluetooth_address: str,
    bluetooth_channel: int = DEFAULT_BLUETOOTH_CHANNEL,
) -> dict[str, Any]:
    if not bluetooth_address or not 1 <= bluetooth_channel <= 30:
        raise ValueError("二维码需要有效的蓝牙地址和通道")
    payload: dict[str, Any] = {
        "v": PROTOCOL_VERSION,
        "type": "just_say_it",
        "device_id": device_id,
        "name": name,
        "os": "windows",
        "token": token,
    }
    payload["bluetooth_address"] = bluetooth_address
    payload["bluetooth_channel"] = bluetooth_channel
    return payload


def _json_message(raw: Any) -> dict[str, Any] | None:
    if not isinstance(raw, str):
        return None
    try:
        value = json.loads(raw)
    except json.JSONDecodeError:
        return None
    return value if isinstance(value, dict) else None


def _message_bytes(value: str) -> int:
    return len(value.encode("utf-8"))


def paste_text(text: str, *, auto_enter: bool = False) -> bool:
    """Paste Unicode text into the currently focused Windows control."""
    if not text:
        return False

    import pyautogui
    import pyperclip

    old_clipboard: str | None
    try:
        old_clipboard = pyperclip.paste()
    except Exception:
        old_clipboard = None

    try:
        pyperclip.copy(text)
        pyautogui.hotkey("ctrl", "v", interval=0.02)
        if auto_enter:
            time.sleep(AUTO_ENTER_DELAY)
            pyautogui.press("enter")
        return True
    finally:
        time.sleep(CLIPBOARD_RESTORE_DELAY)
        if old_clipboard is not None:
            try:
                pyperclip.copy(old_clipboard)
            except Exception:
                logging.exception("无法恢复原剪贴板内容")


def press_enter() -> bool:
    import pyautogui

    pyautogui.press("enter")
    return True


@dataclass
class DesktopConfig:
    bluetooth_channel: int = DEFAULT_BLUETOOTH_CHANNEL
    device_id: str = ""
    device_name: str = ""
    token: str = ""
    bluetooth_address: str = ""

    def __post_init__(self) -> None:
        self.device_id = self.device_id or _new_device_id()
        self.device_name = self.device_name or socket.gethostname() or APP_NAME
        self.token = self.token or _new_pairing_token()
        self.bluetooth_address = self.bluetooth_address or get_bluetooth_address() or ""


class DesktopServer:
    """Bluetooth protocol service with one event loop for all clients."""

    def __init__(
        self,
        config: DesktopConfig,
        *,
        on_status: Callable[[str], None] | None = None,
    ) -> None:
        self.config = config
        self.on_status = on_status or (lambda _status: None)
        self.sync_enabled = True
        self.running = True
        self._thread: threading.Thread | None = None
        self._loop: asyncio.AbstractEventLoop | None = None
        self._stop_event = threading.Event()
        self._ready_event = threading.Event()
        self._clients: set[Any] = set()
        self._bluetooth_server: BluetoothServer | None = None

    @property
    def ready(self) -> bool:
        return self._ready_event.is_set()

    def start(self) -> None:
        if self._thread and self._thread.is_alive():
            return
        self.running = True
        self._stop_event.clear()
        self._ready_event.clear()
        self._thread = threading.Thread(
            target=self._thread_main,
            name="justsayit-service",
            daemon=True,
        )
        self._thread.start()

    def stop(self) -> None:
        self.running = False
        self._ready_event.clear()
        self._stop_event.set()
        if self._thread and self._thread.is_alive():
            self._thread.join(timeout=4)

    def set_sync_enabled(self, enabled: bool) -> None:
        self.sync_enabled = bool(enabled)
        loop = self._loop
        if loop and loop.is_running():
            asyncio.run_coroutine_threadsafe(self._broadcast_sync_state(), loop)

    def _on_bluetooth_ready(self) -> None:
        if not self.running:
            return
        self._ready_event.set()
        self.on_status(f"蓝牙等待连接 · RFCOMM {self.config.bluetooth_channel}")

    def _on_bluetooth_error(self, message: str) -> None:
        self._ready_event.clear()
        if self.running:
            self.on_status(message)

    def _thread_main(self) -> None:
        try:
            asyncio.run(self._run())
        except Exception:
            logging.exception("蓝牙服务异常退出")
            self._on_bluetooth_error("蓝牙服务异常退出，请重启桌面端")

    async def _run(self) -> None:
        self._loop = asyncio.get_running_loop()
        try:
            self._bluetooth_server = BluetoothServer(
                self.config.bluetooth_address,
                self.config.bluetooth_channel,
                self._handle_client,
                loop=self._loop,
                on_ready=self._on_bluetooth_ready,
                on_error=self._on_bluetooth_error,
            )
            self._bluetooth_server.start()
            await asyncio.get_running_loop().run_in_executor(
                None, self._stop_event.wait
            )
        finally:
            self._ready_event.clear()
            if self._bluetooth_server is not None:
                self._bluetooth_server.stop()
                self._bluetooth_server = None
            await self._close_clients()
            self._loop = None

    async def _close_clients(self) -> None:
        clients = list(self._clients)
        self._clients.clear()
        if clients:
            await asyncio.gather(
                *(client.close(code=1001, reason="server shutdown") for client in clients),
                return_exceptions=True,
            )

    async def _send(self, websocket: Any, value: dict[str, Any]) -> None:
        await websocket.send(json.dumps(value, ensure_ascii=False))

    async def _handle_client(self, websocket: Any) -> None:
        remote = getattr(websocket, "remote_address", None)
        authenticated = False
        try:
            raw_auth = await asyncio.wait_for(websocket.recv(), timeout=5)
            auth = _json_message(raw_auth)
            if not auth or auth.get("type") not in {"auth", "hello"}:
                await self._send(websocket, {"type": "error", "message": "auth_required"})
                await websocket.close(code=1008, reason="auth required")
                return
            supplied_token = str(auth.get("token", ""))
            if not secrets.compare_digest(supplied_token, self.config.token):
                await self._send(websocket, {"type": "error", "message": "invalid_token"})
                await websocket.close(code=1008, reason="invalid token")
                return

            authenticated = True
            self._clients.add(websocket)
            await self._send(
                websocket,
                {
                    "type": "connected",
                    "message": "Connected to JustSayIt",
                    "sync_enabled": self.sync_enabled,
                    "device_id": self.config.device_id,
                    "name": self.config.device_name,
                    "os": "windows",
                },
            )
            self.on_status(f"手机已连接: {remote[0] if remote else 'unknown'}")

            async for raw_message in websocket:
                message = _json_message(raw_message)
                if message is None:
                    await self._send(websocket, {"type": "error", "message": "invalid_json"})
                    continue
                await self._handle_message(websocket, message)
        except (
            asyncio.TimeoutError,
            ConnectionError,
            OSError,
        ):
            pass
        except Exception:
            logging.exception("客户端处理失败: %s", remote)
        finally:
            if authenticated:
                self._clients.discard(websocket)
                if self.running and self.ready:
                    self.on_status(
                        f"手机已断开 · 蓝牙等待连接（{len(self._clients)} 台在线）"
                        if self._clients
                        else "手机已断开 · 蓝牙等待连接"
                    )

    async def _handle_message(self, websocket: Any, message: dict[str, Any]) -> None:
        message_type = message.get("type")
        if message_type == "ping":
            await self._send(
                websocket,
                {"type": "pong", "sync_enabled": self.sync_enabled},
            )
            return

        if message_type != "text":
            await self._send(websocket, {"type": "error", "message": "unsupported_type"})
            return

        message_id = str(message.get("message_id", message.get("id", "")))
        send_mode = str(message.get("send_mode", "submit"))
        auto_enter = bool(message.get("auto_enter", False))
        content = str(message.get("content", ""))

        if _message_bytes(content) > MAX_TEXT_BYTES:
            await self._send(
                websocket,
                {"type": "ack", "id": message_id, "message_id": message_id,
                 "ok": False, "clear_input": False,
                 "message": "text_too_long"},
            )
            return
        if not self.sync_enabled:
            await self._send(
                websocket,
                {"type": "sync_disabled", "sync_enabled": False, "message": "Sync disabled"},
            )
            return

        success = False
        try:
            if send_mode == "commit":
                success = await asyncio.to_thread(press_enter) if auto_enter else True
            elif send_mode in {"submit", "shadow"}:
                success = await asyncio.to_thread(paste_text, content, auto_enter=auto_enter)
            else:
                raise ValueError("unsupported_send_mode")
        except Exception as exc:
            logging.exception("输入注入失败")
            await self._send(
                websocket,
                {"type": "ack", "id": message_id, "message_id": message_id,
                 "ok": False, "clear_input": False,
                 "message": str(exc)},
            )
            return

        await self._send(
            websocket,
            {
                "type": "ack",
                "id": message_id,
                "message_id": message_id,
                "ok": success,
                "clear_input": success and send_mode == "submit",
            },
        )

    async def _broadcast_sync_state(self) -> None:
        if not self._clients:
            return
        message = {
            "type": "sync_state",
            "sync_enabled": self.sync_enabled,
            "enabled": self.sync_enabled,
        }
        await asyncio.gather(
            *(self._send(client, message) for client in list(self._clients)),
            return_exceptions=True,
        )


class DesktopWindow:
    def __init__(self, server: DesktopServer, config: DesktopConfig) -> None:
        import tkinter as tk
        from tkinter import messagebox

        self.tk = tk
        self.messagebox = messagebox
        self.server = server
        self.config = config
        self.root = tk.Tk()
        self.root.title(APP_NAME)
        self.root.geometry("420x600")
        self.root.minsize(380, 560)
        self.root.protocol("WM_DELETE_WINDOW", self.close)
        self.status_var = tk.StringVar(value="正在启动蓝牙服务...")
        self.sync_var = tk.BooleanVar(value=True)
        self.qr_photo = None

        tk.Label(self.root, text=APP_NAME, font=("Segoe UI", 20, "bold")).pack(pady=(18, 4))
        tk.Label(
            self.root,
            text="手机说话，文字出现在电脑当前光标位置",
            fg="#555555",
        ).pack()
        self.qr_label = tk.Label(self.root, bd=1, relief="solid", bg="white")
        self.qr_label.pack(padx=24, pady=18)
        tk.Label(self.root, textvariable=self.status_var, fg="#1f6f43").pack(pady=4)
        tk.Label(
            self.root,
            text="首次使用请先在系统中配对蓝牙，再用手机扫描二维码；之后自动连接。",
            wraplength=350,
            justify="center",
            fg="#555555",
        ).pack(pady=(2, 12))
        tk.Checkbutton(
            self.root,
            text="允许同步输入",
            variable=self.sync_var,
            command=self._toggle_sync,
        ).pack()
        tk.Label(
            self.root,
            text=(
                f"蓝牙: {config.bluetooth_address or '未检测到'}    RFCOMM 通道: {config.bluetooth_channel}"
            ),
            wraplength=370,
            justify="center",
            fg="#777777",
        ).pack(pady=12)
        tk.Button(self.root, text="刷新二维码", command=self.refresh_qr).pack(pady=4)
        tk.Label(
            self.root,
            text="安全提示：只有持有此二维码 Token 的客户端可以连接。",
            wraplength=350,
            justify="center",
            fg="#777777",
        ).pack(pady=(16, 0))

        self.server.on_status = self._set_status
        self.refresh_qr()
        self.server.start()

    def _set_status(self, status: str) -> None:
        try:
            self.root.after(0, lambda: self.status_var.set(status))
        except (self.tk.TclError, RuntimeError):
            # A worker may report its final status while the window closes.
            pass

    def _toggle_sync(self) -> None:
        self.server.set_sync_enabled(self.sync_var.get())

    def refresh_qr(self) -> None:
        if not self.config.bluetooth_address:
            self.qr_label.configure(
                image="",
                text="未检测到电脑蓝牙\n请开启蓝牙后重启桌面端",
                width=34,
                height=12,
            )
            return
        payload = build_qr_payload(
            device_id=self.config.device_id,
            name=self.config.device_name,
            token=self.config.token,
            bluetooth_address=self.config.bluetooth_address,
            bluetooth_channel=self.config.bluetooth_channel,
        )
        image = qrcode.make(json.dumps(payload, ensure_ascii=False, separators=(",", ":")))
        image = image.resize((300, 300))
        from PIL import ImageTk

        self.qr_photo = ImageTk.PhotoImage(image)
        self.qr_label.configure(image=self.qr_photo)

    def close(self) -> None:
        self.server.stop()
        self.root.destroy()

    def run(self) -> None:
        self.root.mainloop()


def run_check(token: str = "") -> None:
    config = load_desktop_config(token=token)
    payload = build_qr_payload(
        device_id=config.device_id,
        name=config.device_name,
        token=config.token,
        bluetooth_address=config.bluetooth_address,
        bluetooth_channel=config.bluetooth_channel,
    )
    print(json.dumps(payload, ensure_ascii=False, indent=2))


def main() -> None:
    parser = argparse.ArgumentParser(description="JustSayIt desktop bridge")
    parser.add_argument("--token", default="", help=argparse.SUPPRESS)
    parser.add_argument("--check", action="store_true", help="只检查并打印二维码 payload")
    args = parser.parse_args()

    if args.check:
        run_check(args.token)
        return

    log_path = configure_logging()
    try:
        config = load_desktop_config(token=args.token)
        window = DesktopWindow(DesktopServer(config), config)
        window.run()
    except Exception as exc:
        logging.exception("桌面应用启动失败")
        try:
            import tkinter as tk
            from tkinter import messagebox

            root = tk.Tk()
            root.withdraw()
            messagebox.showerror(
                APP_NAME,
                f"JustSayIt 启动失败：{exc}\n\n诊断日志：{log_path}",
                parent=root,
            )
            root.destroy()
        except Exception:
            logging.exception("无法显示启动错误对话框")


if __name__ == "__main__":
    main()
