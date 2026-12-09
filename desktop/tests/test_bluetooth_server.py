import sys
import asyncio
import unittest
from unittest.mock import patch
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parents[1]))

from bluetooth_server import BluetoothPeer, BluetoothServer  # noqa: E402


class BluetoothPeerTests(unittest.TestCase):
    def test_peer_handler_uses_desktop_event_loop(self):
        class FakeConnection:
            closed = False

            def close(self):
                self.closed = True

        async def exercise():
            desktop_loop = asyncio.get_running_loop()
            received_loops = []

            async def on_peer(_peer):
                received_loops.append(asyncio.get_running_loop())

            server = BluetoothServer(
                "02:AA:BB:CC:DD:01", 10, on_peer, loop=desktop_loop,
            )
            connection = FakeConnection()
            await asyncio.wait_for(
                asyncio.to_thread(server._serve_peer, connection, ("phone", 10)), 2,
            )
            self.assertEqual(received_loops, [desktop_loop])
            self.assertTrue(connection.closed)

        asyncio.run(exercise())

    def test_listener_reports_failure_and_closes_failed_socket(self):
        class FakeListener:
            closed = False

            def setsockopt(self, *_args):
                pass

            def bind(self, _address):
                raise OSError("Bluetooth radio is off")

            def close(self):
                self.closed = True

        listener = FakeListener()
        errors = []
        ready = []
        server = BluetoothServer(
            "02:AA:BB:CC:DD:01", 10, lambda _peer: None,
            on_ready=lambda: ready.append(True), on_error=errors.append,
        )
        with patch("bluetooth_server.socket.socket", return_value=listener):
            with self.assertLogs(level="ERROR"):
                server._thread_main()

        self.assertEqual(ready, [])
        self.assertEqual(len(errors), 1)
        self.assertIn("蓝牙服务启动失败", errors[0])
        self.assertTrue(listener.closed)

    def test_listener_reports_ready_only_after_successful_listen(self):
        events = []

        class FakeListener:
            def setsockopt(self, *_args):
                pass

            def bind(self, _address):
                events.append("bound")

            def listen(self, _count):
                events.append("listening")

            def close(self):
                events.append("closed")

        async def on_peer(_peer):
            pass

        def on_ready():
            events.append("ready")
            server._stop_event.set()

        server = BluetoothServer(
            "02:AA:BB:CC:DD:01", 10, on_peer, on_ready=on_ready,
        )
        with patch("bluetooth_server.socket.socket", return_value=FakeListener()):
            server._thread_main()

        self.assertEqual(events, ["bound", "listening", "ready", "closed"])

    def test_accept_address_avoids_windows_getpeername_failure(self):
        class FakeConnection:
            def getpeername(self):
                raise OSError("getsockaddrlen: unknown BT protocol")

        remote = ("AA:BB:CC:DD:EE:FF", 10)
        peer = BluetoothPeer(FakeConnection(), remote)

        self.assertEqual(peer.remote_address, remote)

    def test_direct_peer_creation_tolerates_missing_peer_address(self):
        class FakeConnection:
            def getpeername(self):
                raise OSError("getsockaddrlen: unknown BT protocol")

        peer = BluetoothPeer(FakeConnection())

        self.assertIsNone(peer.remote_address)

    def test_accepted_remote_address_reaches_peer_handler(self):
        class FakeConnection:
            def getpeername(self):
                raise OSError("getsockaddrlen: unknown BT protocol")

            def close(self):
                pass

        received = []

        async def on_peer(peer):
            received.append(peer.remote_address)

        server = BluetoothServer("02:AA:BB:CC:DD:01", 10, on_peer)
        remote = ("AA:BB:CC:DD:EE:FF", 10)
        server._serve_peer(FakeConnection(), remote)

        self.assertEqual(received, [remote])

    def test_close_accepts_websocket_close_keyword_arguments(self):
        class FakeConnection:
            def __init__(self):
                self.closed = False

            def close(self):
                self.closed = True

        connection = FakeConnection()
        peer = BluetoothPeer(connection, ("AA:BB:CC:DD:EE:FF", 10))

        asyncio.run(peer.close(code=1008, reason="invalid token"))

        self.assertTrue(connection.closed)


if __name__ == "__main__":
    unittest.main()
