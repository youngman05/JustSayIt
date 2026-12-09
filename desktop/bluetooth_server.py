"""Small Bluetooth Classic RFCOMM transport for JustSayIt.

The Android client connects to the fixed RFCOMM channel from the QR payload.
Messages use one UTF-8 JSON object per newline. All peer handlers run on the
desktop's event loop so connection state and broadcasts remain serialized.
"""

from __future__ import annotations

import asyncio
import logging
import socket
import threading
from collections.abc import Awaitable, Callable


AF_BTH = getattr(socket, "AF_BTH", 32)
SOCK_STREAM = socket.SOCK_STREAM
BTHPROTO_RFCOMM = getattr(socket, "BTHPROTO_RFCOMM", 3)


def _close_connection(connection: socket.socket) -> None:
    """Unblock any pending read before closing a Bluetooth socket."""
    try:
        connection.shutdown(socket.SHUT_RDWR)
    except (AttributeError, OSError):
        pass
    try:
        connection.close()
    except OSError:
        pass


def find_available_channel(address: str, preferred: int = 10) -> int | None:
    """Find an RFCOMM channel that this desktop can bind."""
    if not 1 <= preferred <= 30:
        preferred = 10
    channels = [*range(preferred, 31), *range(1, preferred)]
    for channel in channels:
        listener: socket.socket | None = None
        try:
            listener = socket.socket(AF_BTH, SOCK_STREAM, BTHPROTO_RFCOMM)
            listener.bind((address, channel))
            return channel
        except OSError:
            continue
        finally:
            if listener is not None:
                try:
                    listener.close()
                except OSError:
                    pass
    return None


class BluetoothPeer:
    """Async line-framed peer backed by a blocking Windows Bluetooth socket."""

    def __init__(
        self,
        connection: socket.socket,
        remote_address: object | None = None,
    ) -> None:
        self._connection = connection
        self._send_lock = threading.Lock()
        # On Windows, getpeername() is not implemented reliably for an
        # accepted AF_BTH/RFCOMM socket and may raise
        # ``getsockaddrlen: unknown BT protocol``.  ``accept()`` already
        # returns the peer address. Keep getpeername() only as a best-effort
        # fallback for callers constructing a peer directly, and do not
        # invoke it for a normal accepted connection.
        if remote_address is None:
            try:
                remote_address = connection.getpeername()
            except (AttributeError, OSError):
                remote_address = None
        self.remote_address = remote_address

    def _read_line(self) -> str:
        chunks = bytearray()
        while True:
            chunk = self._connection.recv(1)
            if not chunk:
                raise ConnectionError("Bluetooth peer closed")
            if chunk == b"\n":
                return bytes(chunks).decode("utf-8")
            chunks.extend(chunk)
            if len(chunks) > 64 * 1024:
                raise ValueError("Bluetooth message is too large")

    async def recv(self) -> str:
        return await asyncio.to_thread(self._read_line)

    async def send(self, value: str) -> None:
        payload = (value + "\n").encode("utf-8")
        await asyncio.to_thread(self._send_bytes, payload)

    def _send_bytes(self, payload: bytes) -> None:
        with self._send_lock:
            self._connection.sendall(payload)

    async def close(self, *_args: object, **_kwargs: object) -> None:
        await asyncio.to_thread(_close_connection, self._connection)

    def __aiter__(self) -> BluetoothPeer:
        return self

    async def __anext__(self) -> str:
        try:
            return await self.recv()
        except (ConnectionError, OSError):
            raise StopAsyncIteration


class BluetoothServer:
    """Thread-hosted RFCOMM listener using the Windows Bluetooth socket API."""

    def __init__(
        self,
        address: str,
        channel: int,
        on_peer: Callable[[BluetoothPeer], Awaitable[None]],
        *,
        loop: asyncio.AbstractEventLoop | None = None,
        on_ready: Callable[[], None] | None = None,
        on_error: Callable[[str], None] | None = None,
    ) -> None:
        self.address = address
        self.channel = channel
        self.on_peer = on_peer
        self._loop = loop
        self._on_ready = on_ready or (lambda: None)
        self._on_error = on_error or (lambda _message: None)
        self._thread: threading.Thread | None = None
        self._listener: socket.socket | None = None
        self._stop_event = threading.Event()
        self._connections: set[socket.socket] = set()
        self._connections_lock = threading.Lock()

    def start(self) -> None:
        if not self.address or (self._thread and self._thread.is_alive()):
            if not self.address:
                self._on_error("未检测到电脑蓝牙，请开启蓝牙后重启桌面端")
            return
        self._stop_event.clear()
        self._thread = threading.Thread(
            target=self._thread_main,
            name="justsayit-bt",
            daemon=True,
        )
        self._thread.start()

    def stop(self) -> None:
        self._stop_event.set()
        listener = self._listener
        self._listener = None
        if listener is not None:
            _close_connection(listener)
        with self._connections_lock:
            connections = list(self._connections)
        for connection in connections:
            _close_connection(connection)
        if self._thread and self._thread.is_alive():
            self._thread.join(timeout=2)

    def _thread_main(self) -> None:
        listener: socket.socket | None = None
        try:
            listener = socket.socket(AF_BTH, SOCK_STREAM, BTHPROTO_RFCOMM)
            listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            listener.bind((self.address, self.channel))
            listener.listen(2)
            self._listener = listener
            logging.info("Bluetooth RFCOMM listening on %s channel %s", self.address, self.channel)
            self._on_ready()
            while not self._stop_event.is_set():
                try:
                    connection, remote = listener.accept()
                except OSError:
                    if not self._stop_event.is_set():
                        logging.exception("Bluetooth accept failed")
                        self._on_error("蓝牙监听已中断，请确认电脑蓝牙已开启并重启桌面端")
                    break
                with self._connections_lock:
                    if self._stop_event.is_set():
                        _close_connection(connection)
                        break
                    self._connections.add(connection)
                threading.Thread(
                    target=self._serve_peer,
                    args=(connection, remote),
                    name="justsayit-bt-peer",
                    daemon=True,
                ).start()
        except OSError as error:
            logging.exception(
                "Bluetooth RFCOMM unavailable on %s channel %s",
                self.address,
                self.channel,
            )
            if not self._stop_event.is_set():
                self._on_error(f"蓝牙服务启动失败：{error}")
        finally:
            self._listener = None
            if listener is not None:
                try:
                    listener.close()
                except OSError:
                    pass

    def _serve_peer(
        self,
        connection: socket.socket,
        remote_address: object | None = None,
    ) -> None:
        try:
            handler = self.on_peer(BluetoothPeer(connection, remote_address))
            if self._loop is None:
                asyncio.run(handler)
            elif self._loop.is_running():
                asyncio.run_coroutine_threadsafe(handler, self._loop).result()
            else:
                handler.close()
        except Exception:
            if not self._stop_event.is_set():
                logging.exception("Bluetooth peer failed")
        finally:
            with self._connections_lock:
                self._connections.discard(connection)
            _close_connection(connection)
