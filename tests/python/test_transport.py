#!/usr/bin/env python3
"""Security checks for the bridge's private Unix-socket transport.

The built-in bridge listened on TCP 127.0.0.1:9120 without authentication or
an Origin check, so any web page could drive the person's Hermes session.
These tests pin the replacement: a 0600 socket in a 0700 directory, peer UID
checks, one bridge per user, no TCP listener, and exit when the shell goes.
"""

from __future__ import annotations

import asyncio
import contextlib
import json
import os
from pathlib import Path
import socket
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
BRIDGE_DIR = ROOT / "bridge"
sys.path.insert(0, str(BRIDGE_DIR))

from cybexos_hermes import transport  # noqa: E402


async def read_until_closed(reader: asyncio.StreamReader) -> bytes:
    """Whatever the server sent before closing; a reset counts as closed."""
    try:
        return await asyncio.wait_for(reader.read(), timeout=5)
    except ConnectionResetError:
        return b""


async def echo(connection: transport.LineConnection) -> None:
    async for text in connection:
        await connection.send(json.dumps({"echo": json.loads(text)}, ensure_ascii=False))


class TransportTest(unittest.IsolatedAsyncioTestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory(prefix="hermes-transport.")
        self.runtime = Path(self.tmp.name) / "run"
        self.runtime.mkdir(mode=0o700)
        self.path = self.runtime / "cybexos-hermes" / "bridge.sock"

    def tearDown(self) -> None:
        self.tmp.cleanup()

    async def start(self, handler=echo, max_frame: int = 1024 * 1024) -> transport.UnixServer:
        server = transport.UnixServer(self.path, handler, max_frame)
        await server.start(lock_timeout=2)
        self.addAsyncCleanup(server.stop)
        return server

    async def roundtrip(self, payload: object) -> object:
        reader, writer = await asyncio.open_unix_connection(str(self.path))
        try:
            writer.write(json.dumps(payload, ensure_ascii=False).encode() + b"\n")
            await writer.drain()
            line = await asyncio.wait_for(reader.readline(), timeout=5)
            return json.loads(line)
        finally:
            writer.close()
            await writer.wait_closed()

    async def test_socket_and_directory_are_private(self) -> None:
        await self.start()
        status = transport.socket_status(self.path)
        self.assertTrue(status["socket"])
        self.assertEqual(status["mode"], 0o600)
        self.assertEqual(status["directoryMode"], 0o700)
        self.assertEqual(status["uid"], os.getuid())

    async def test_shared_directory_is_tightened(self) -> None:
        directory = self.path.parent
        directory.mkdir(mode=0o755)
        os.chmod(directory, 0o755)
        await self.start()
        self.assertEqual(stat.S_IMODE(directory.stat().st_mode), 0o700)

    async def test_directory_of_another_user_is_refused(self) -> None:
        self.path.parent.mkdir(mode=0o700)
        with mock.patch.object(transport.os, "getuid", return_value=os.getuid() + 1):
            with self.assertRaises(transport.TransportError):
                transport.ensure_private_directory(self.path.parent)

    async def test_non_socket_in_the_way_is_refused(self) -> None:
        self.path.parent.mkdir(mode=0o700)
        self.path.write_text("not a socket")
        with self.assertRaises(transport.TransportError):
            transport.bind_private_socket(self.path)
        self.assertEqual(self.path.read_text(), "not a socket")

    async def test_same_user_roundtrip_keeps_unicode(self) -> None:
        await self.start()
        reply = await self.roundtrip({"text": "héllo ⚕   line\nbreak"})
        self.assertEqual(reply, {"echo": {"text": "héllo ⚕   line\nbreak"}})

    async def test_other_user_is_disconnected(self) -> None:
        server = await self.start()
        with mock.patch.object(transport, "peer_uid", return_value=os.getuid() + 1):
            reader, writer = await asyncio.open_unix_connection(str(self.path))
            writer.write(b'{"jsonrpc":"2.0","id":1,"method":"bridge.hello"}\n')
            with contextlib.suppress(ConnectionError):
                await writer.drain()
            data = await read_until_closed(reader)
            writer.close()
        self.assertEqual(data, b"")
        self.assertEqual(server.rejected, 1)

    async def test_over_long_frame_closes_the_connection(self) -> None:
        await self.start(max_frame=1024)
        reader, writer = await asyncio.open_unix_connection(str(self.path))
        writer.write(b"x" * 4096 + b"\n")
        await writer.drain()
        data = await read_until_closed(reader)
        writer.close()
        self.assertEqual(data, b"")

    async def test_second_bridge_for_the_same_user_is_refused(self) -> None:
        await self.start()
        second = transport.UnixServer(self.path, echo, 1024)
        with self.assertRaises(transport.TransportError):
            await second.start(lock_timeout=0.3)
        # The first one keeps serving.
        self.assertEqual(await self.roundtrip({"a": 1}), {"echo": {"a": 1}})

    async def test_stop_removes_the_socket(self) -> None:
        server = transport.UnixServer(self.path, echo, 1024)
        await server.start(lock_timeout=2)
        await server.stop()
        self.assertFalse(self.path.exists())
        # A replacement can take over at once.
        again = await self.start()
        self.assertIsNotNone(again.server)

    def test_default_path_needs_a_runtime_directory(self) -> None:
        with self.assertRaises(transport.TransportError):
            transport.default_socket_path({})
        self.assertEqual(
            transport.default_socket_path({"XDG_RUNTIME_DIR": "/run/user/7"}),
            Path("/run/user/7/cybexos-hermes/bridge.sock"),
        )


def tcp_listening_inodes() -> set[str]:
    inodes: set[str] = set()
    for table in ("/proc/net/tcp", "/proc/net/tcp6"):
        try:
            lines = Path(table).read_text().splitlines()[1:]
        except OSError:
            continue
        for line in lines:
            fields = line.split()
            if len(fields) > 9 and fields[3] == "0A":  # TCP_LISTEN
                inodes.add(fields[9])
    return inodes


def socket_inodes(pid: int) -> set[str]:
    found: set[str] = set()
    for fd in Path(f"/proc/{pid}/fd").iterdir():
        try:
            target = os.readlink(fd)
        except OSError:
            continue
        if target.startswith("socket:["):
            found.add(target[len("socket:["):-1])
    return found


class BridgeProcessTest(unittest.TestCase):
    """The real bridge executable, as the plugin starts it."""

    def test_bridge_has_no_tcp_listener_and_exits_with_stdin(self) -> None:
        with tempfile.TemporaryDirectory(prefix="hermes-bridge-proc.") as scratch:
            root = Path(scratch)
            runtime = root / "run"
            runtime.mkdir(mode=0o700)
            env = {
                "PATH": os.environ.get("PATH", "/usr/bin:/bin"),
                "HOME": str(root),
                "XDG_RUNTIME_DIR": str(runtime),
                "XDG_STATE_HOME": str(root / "state"),
            }
            process = subprocess.Popen(
                [sys.executable, "-I", "-B", str(BRIDGE_DIR / "hermes_bridge.py"),
                 "--remote-only", "--exit-with-stdin"],
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                env=env, text=True,
            )
            try:
                ready = process.stdout.readline().strip()
                sock_path = runtime / "cybexos-hermes" / "bridge.sock"
                self.assertEqual(ready, f"READY {sock_path}")
                self.assertEqual(stat.S_IMODE(sock_path.stat().st_mode), 0o600)
                self.assertFalse(socket_inodes(process.pid) & tcp_listening_inodes(),
                                 "the bridge must not listen on TCP")

                client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                client.settimeout(10)
                client.connect(str(sock_path))
                client.sendall(b'{"jsonrpc":"2.0","id":1,"method":"bridge.hello","params":{}}\n')
                buffer = b""
                while b"\n" not in buffer:
                    chunk = client.recv(65536)
                    self.assertTrue(chunk, "bridge closed before answering")
                    buffer += chunk
                hello = json.loads(buffer.split(b"\n", 1)[0])
                client.close()
                self.assertEqual(hello["id"], 1)
                self.assertEqual(hello["result"]["server"], "cybexos-hermes-menubar-bridge")
                self.assertFalse(hello["result"]["capabilities"]["localBackend"])

                process.stdin.close()
                deadline = time.monotonic() + 15
                while process.poll() is None and time.monotonic() < deadline:
                    time.sleep(0.1)
                self.assertIsNotNone(process.poll(), "bridge must exit once stdin closes")
                self.assertFalse(sock_path.exists())
            finally:
                if process.poll() is None:
                    process.kill()
                process.wait(timeout=5)
                for stream in (process.stdout, process.stderr):
                    if stream:
                        stream.close()

    def test_missing_runtime_directory_fails_clearly(self) -> None:
        result = subprocess.run(
            [sys.executable, "-I", "-B", str(BRIDGE_DIR / "hermes_bridge.py"), "--remote-only"],
            env={"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": "/nonexistent"},
            capture_output=True, text=True, timeout=30,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("XDG_RUNTIME_DIR", result.stderr)


if __name__ == "__main__":
    unittest.main()
