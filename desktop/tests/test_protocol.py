import json
import sys
import tempfile
import asyncio
import socket
import unittest
from unittest.mock import patch
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parents[1]))

from app import (  # noqa: E402
    PROTOCOL_VERSION,
    _json_message,
    build_qr_payload,
    DesktopConfig,
    DesktopServer,
    load_desktop_config,
)
from bluetooth_server import BluetoothPeer, find_available_channel  # noqa: E402


class ProtocolTests(unittest.TestCase):
    def test_existing_wifi_config_preserves_bluetooth_pairing_identity(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            config_path = Path(temporary_directory) / "desktop.json"
            config_path.write_text(json.dumps({
                "port": 9528,
                "device_id": "existing-desktop",
                "token": "existing-token",
                "bluetooth_address": "02:AA:BB:CC:DD:01",
                "bluetooth_channel": 10,
            }), encoding="utf-8")
            with patch("app.find_available_channel", return_value=11) as find_channel:
                config = load_desktop_config(config_path=config_path)
            saved = json.loads(config_path.read_text(encoding="utf-8"))

        self.assertEqual(config.device_id, "existing-desktop")
        self.assertEqual(config.token, "existing-token")
        self.assertEqual(config.bluetooth_address, "02:AA:BB:CC:DD:01")
        self.assertEqual(config.bluetooth_channel, 10)
        find_channel.assert_not_called()
        self.assertNotIn("port", saved)

    def test_desktop_identity_survives_restarts(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            config_path = Path(temporary_directory) / "desktop.json"
            with patch("app.get_bluetooth_address", return_value=None):
                first = load_desktop_config(config_path=config_path)
                second = load_desktop_config(config_path=config_path)

        self.assertEqual(second.device_id, first.device_id)
        self.assertEqual(second.token, first.token)

    def test_bluetooth_channel_selection_skips_channels_in_use(self):
        class FakeSocket:
            def bind(self, address):
                if address[1] in (10, 11):
                    raise OSError("channel in use")

            def close(self):
                pass

        with patch("bluetooth_server.socket.socket", side_effect=lambda *_args: FakeSocket()):
            self.assertEqual(find_available_channel("02:AA:BB:CC:DD:01"), 12)

    def test_qr_payload_contains_only_bluetooth_pairing_information(self):
        payload = build_qr_payload(
            device_id="device-1",
            name="DESKTOP",
            token="secret-token",
            bluetooth_address="02:AA:BB:CC:DD:01",
        )
        self.assertEqual(payload["v"], PROTOCOL_VERSION)
        self.assertEqual(payload["type"], "just_say_it")
        self.assertEqual(payload["token"], "secret-token")
        self.assertEqual(payload["bluetooth_address"], "02:AA:BB:CC:DD:01")
        self.assertEqual(payload["bluetooth_channel"], 10)
        self.assertTrue({"ip", "ips", "host", "port"}.isdisjoint(payload))

    def test_json_message_rejects_non_object(self):
        self.assertEqual(_json_message(json.dumps({"type": "ping"})), {"type": "ping"})
        self.assertIsNone(_json_message("[]"))
        self.assertIsNone(_json_message("not-json"))

    def test_qr_payload_rejects_missing_bluetooth_radio(self):
        with self.assertRaisesRegex(ValueError, "蓝牙"):
            build_qr_payload(
                device_id="device-1", name="DESKTOP", token="token",
                bluetooth_address="",
            )

    def test_missing_bluetooth_radio_reports_error_without_ready_state(self):
        statuses = []
        with patch("app.get_bluetooth_address", return_value=None):
            server = DesktopServer(DesktopConfig(token="token"), on_status=statuses.append)
        server.start()
        try:
            import time
            deadline = time.monotonic() + 2
            while not statuses and time.monotonic() < deadline:
                time.sleep(0.01)
            self.assertTrue(statuses)
            self.assertIn("未检测到电脑蓝牙", statuses[-1])
            self.assertFalse(server.ready)
        finally:
            server.stop()
        self.assertFalse(server._thread.is_alive())

    def test_bluetooth_stream_authentication_sync_ack_and_shutdown(self):
        async def exercise():
            service_socket, phone_socket = socket.socketpair()
            phone_socket.settimeout(2)
            server = DesktopServer(DesktopConfig(
                token="pairing-token", bluetooth_address="02:AA:BB:CC:DD:01",
            ))
            peer = BluetoothPeer(service_socket, ("AA:BB:CC:DD:EE:FF", 10))
            handler = asyncio.create_task(server._handle_client(peer))
            phone_reader = phone_socket.makefile("rb")

            async def send(value):
                await asyncio.to_thread(
                    phone_socket.sendall, (json.dumps(value) + "\n").encode("utf-8"),
                )

            async def receive():
                line = await asyncio.wait_for(asyncio.to_thread(phone_reader.readline), 3)
                return json.loads(line)

            try:
                await send({"type": "hello", "token": "pairing-token"})
                self.assertEqual((await receive())["type"], "connected")
                self.assertEqual(len(server._clients), 1)

                server.sync_enabled = False
                await server._broadcast_sync_state()
                state = await receive()
                self.assertEqual(state["type"], "sync_state")
                self.assertFalse(state["enabled"])

                await send({"type": "text", "id": "blocked", "content": "不能发送"})
                self.assertEqual((await receive())["type"], "sync_disabled")

                server.sync_enabled = True
                with patch("app.paste_text", return_value=True) as paste:
                    await send({
                        "type": "text", "id": "sent", "content": "蓝牙输入", "auto_enter": True,
                    })
                    ack = await receive()
                    paste.assert_called_once_with("蓝牙输入", auto_enter=True)
                self.assertEqual(ack["id"], "sent")
                self.assertTrue(ack["ok"])
                self.assertTrue(ack["clear_input"])

                await server._close_clients()
                await asyncio.wait_for(handler, 2)
                self.assertEqual(server._clients, set())
            finally:
                service_socket.close()
                phone_reader.close()
                phone_socket.close()
                if not handler.done():
                    handler.cancel()

        asyncio.run(exercise())

    def test_server_ack_uses_message_id_and_only_clears_successful_submit(self):
        class FakeWebSocket:
            def __init__(self):
                self.sent = []

            async def send(self, value):
                self.sent.append(json.loads(value))

        async def exercise():
            server = DesktopServer(DesktopConfig(token="token"))
            websocket = FakeWebSocket()
            with patch("app.paste_text", return_value=True):
                await server._handle_message(
                    websocket,
                    {
                        "type": "text",
                        "message_id": "m-1",
                        "content": "你好",
                        "send_mode": "submit",
                    },
                )
            self.assertEqual(websocket.sent[-1]["message_id"], "m-1")
            self.assertTrue(websocket.sent[-1]["clear_input"])

            server.sync_enabled = False
            await server._handle_message(
                websocket,
                {"type": "text", "message_id": "m-2", "content": "x"},
            )
            self.assertEqual(websocket.sent[-1]["type"], "sync_disabled")

        import asyncio

        asyncio.run(exercise())


if __name__ == "__main__":
    unittest.main()
