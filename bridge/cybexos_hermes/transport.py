"""Private Unix-socket transport between Quickshell and the bridge.

The built-in widget used a loopback WebSocket on 127.0.0.1:9120 without
authentication or an Origin check, so any web page open in a browser could
reach ``ws://127.0.0.1:9120/ws`` and act on the person's Hermes session. The
plugin replaces it with a Unix socket that only its owner can open:

* the socket lives in a private directory under ``$XDG_RUNTIME_DIR`` (mode
  0700, owned by the user), and the socket itself is mode 0600;
* every accepted connection is checked with ``SO_PEERCRED`` and closed unless
  the peer runs as the same user;
* browsers cannot open Unix sockets at all, so there is no Origin to check.

Frames are the same JSON-RPC 2.0 objects as before, one per line (UTF-8,
``\\n``-terminated). ``json.dumps`` escapes every control character inside
strings, so a frame never contains a raw newline.

Only the standard library is used: Cybex OS always has ``python3`` on PATH,
but not ``python3-websockets``.
"""

from __future__ import annotations

import asyncio
from contextlib import suppress
import errno
import fcntl
import logging
import os
from pathlib import Path
import socket
import stat
import struct
import time
from typing import Any, AsyncIterator, Awaitable, Callable

LOG = logging.getLogger("hermes-bridge.transport")

SOCKET_DIRECTORY = "cybexos-hermes"
SOCKET_NAME = "bridge.sock"
LOCK_NAME = "bridge.lock"


class ConnectionClosed(Exception):
    """The shell side of a line connection has gone away."""


class TransportError(RuntimeError):
    """The private socket cannot be prepared safely."""


def default_socket_path(environ: dict[str, str] | None = None) -> Path:
    env = os.environ if environ is None else environ
    runtime = env.get("XDG_RUNTIME_DIR", "").strip()
    if not runtime:
        raise TransportError(
            "XDG_RUNTIME_DIR is not set; the Hermes bridge needs a private runtime directory"
        )
    return Path(runtime) / SOCKET_DIRECTORY / SOCKET_NAME


def ensure_private_directory(directory: Path) -> None:
    """Create ``directory`` 0700, or accept it only if it is already private."""
    try:
        directory.mkdir(mode=0o700)
    except FileExistsError:
        pass
    info = directory.lstat()
    if not stat.S_ISDIR(info.st_mode):
        raise TransportError(f"{directory} is not a directory")
    if info.st_uid != os.getuid():
        raise TransportError(f"{directory} belongs to another user")
    if stat.S_IMODE(info.st_mode) & 0o077:
        # Ours, but readable by others: tighten it rather than refuse.
        os.chmod(directory, 0o700)


class InstanceLock:
    """One bridge per user and socket path.

    A replacement bridge (a code reload, or a second shell for the same user)
    waits briefly for the previous one to finish shutting down instead of
    deleting a socket that is still being served.
    """

    def __init__(self, path: Path) -> None:
        self.path = path
        self.fd: int | None = None

    def acquire(self, timeout: float = 20.0) -> None:
        fd = os.open(self.path, os.O_RDWR | os.O_CREAT | os.O_CLOEXEC, 0o600)
        deadline = time.monotonic() + max(0.0, timeout)
        while True:
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except OSError as exc:
                if exc.errno not in (errno.EAGAIN, errno.EACCES):
                    os.close(fd)
                    raise
                if time.monotonic() >= deadline:
                    os.close(fd)
                    raise TransportError(
                        "another Hermes bridge is already running for this user"
                    ) from None
                time.sleep(0.2)
        os.ftruncate(fd, 0)
        os.write(fd, f"{os.getpid()}\n".encode())
        self.fd = fd

    def release(self) -> None:
        if self.fd is not None:
            with suppress(OSError):
                fcntl.flock(self.fd, fcntl.LOCK_UN)
            with suppress(OSError):
                os.close(self.fd)
            self.fd = None


def bind_private_socket(path: Path) -> socket.socket:
    """Bind a listening Unix socket at ``path`` that only its owner can use."""
    ensure_private_directory(path.parent)
    with suppress(FileNotFoundError):
        info = path.lstat()
        if not stat.S_ISSOCK(info.st_mode):
            raise TransportError(f"{path} exists and is not a socket")
        path.unlink()
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    previous = os.umask(0o177)
    try:
        sock.bind(str(path))
    except BaseException:
        sock.close()
        raise
    finally:
        os.umask(previous)
    os.chmod(path, 0o600)
    sock.listen(16)
    sock.setblocking(False)
    return sock


def peer_uid(sock: socket.socket | None) -> int | None:
    if sock is None:
        return None
    try:
        raw = sock.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, struct.calcsize("3i"))
    except OSError:
        return None
    _pid, uid, _gid = struct.unpack("3i", raw)
    return uid


class LineConnection:
    """One shell connection: newline-delimited text frames in both directions.

    It offers the small part of the ``websockets`` connection interface that
    the bridge used (``send``, ``close``, async iteration), so the bridge's
    request handling is unchanged.
    """

    def __init__(self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
        self.reader = reader
        self.writer = writer
        self.closed = False

    async def send(self, text: str) -> None:
        if self.closed or self.writer.is_closing():
            raise ConnectionClosed()
        try:
            self.writer.write(text.encode("utf-8") + b"\n")
            await self.writer.drain()
        except (ConnectionError, OSError) as exc:
            self.closed = True
            raise ConnectionClosed() from exc

    async def close(self, code: int | None = None, reason: str = "") -> None:
        del code, reason  # A line stream has no close frame.
        if self.closed and self.writer.is_closing():
            return
        self.closed = True
        self.writer.close()
        with suppress(Exception):
            await self.writer.wait_closed()

    def __aiter__(self) -> AsyncIterator[str]:
        return self._frames()

    async def _frames(self) -> AsyncIterator[str]:
        while not self.closed:
            try:
                line = await self.reader.readline()
            except asyncio.LimitOverrunError:
                LOG.warning("shell frame exceeded the size limit; closing connection")
                break
            except ValueError:
                # StreamReader reports an over-long line as ValueError.
                LOG.warning("shell frame exceeded the size limit; closing connection")
                break
            except (ConnectionError, OSError):
                break
            if not line:
                break
            if not line.endswith(b"\n"):
                break
            text = line[:-1].decode("utf-8", errors="replace").strip()
            if text:
                yield text
        self.closed = True


Handler = Callable[[LineConnection], Awaitable[None]]


class UnixServer:
    """Serve ``handler`` on a private Unix socket for the owning user only."""

    def __init__(self, path: Path, handler: Handler, max_frame: int) -> None:
        self.path = path
        self.handler = handler
        self.max_frame = max_frame
        self.lock = InstanceLock(path.with_name(LOCK_NAME))
        self.server: asyncio.base_events.Server | None = None
        self.rejected = 0

    async def start(self, lock_timeout: float = 20.0) -> None:
        ensure_private_directory(self.path.parent)
        await asyncio.to_thread(self.lock.acquire, lock_timeout)
        try:
            sock = bind_private_socket(self.path)
            self.server = await asyncio.start_unix_server(
                self._accept, sock=sock, limit=self.max_frame + 1
            )
        except BaseException:
            self.lock.release()
            raise

    async def _accept(self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
        uid = peer_uid(writer.get_extra_info("socket"))
        if uid != os.getuid():
            self.rejected += 1
            LOG.warning("rejected a Hermes bridge connection from uid %s", uid)
            writer.close()
            with suppress(Exception):
                await writer.wait_closed()
            return
        connection = LineConnection(reader, writer)
        try:
            await self.handler(connection)
        finally:
            await connection.close()

    async def stop(self) -> None:
        try:
            if self.server is not None:
                self.server.close()
                with suppress(Exception):
                    await asyncio.wait_for(self.server.wait_closed(), timeout=5)
                self.server = None
            with suppress(FileNotFoundError):
                info = self.path.lstat()
                if stat.S_ISSOCK(info.st_mode):
                    self.path.unlink()
        finally:
            self.lock.release()


async def watch_parent_stdin(stop: asyncio.Event) -> None:
    """Stop once stdin reaches end-of-file.

    The plugin starts the bridge with a stdin pipe it never writes to. When
    the shell exits (or crashes), the pipe closes and the bridge follows it
    instead of lingering after the session.
    """
    loop = asyncio.get_running_loop()
    reader = asyncio.StreamReader()
    try:
        await loop.connect_read_pipe(
            lambda: asyncio.StreamReaderProtocol(reader), os.fdopen(os.dup(0), "rb", 0)
        )
    except (OSError, ValueError) as exc:
        LOG.debug("not watching stdin: %s", exc)
        return
    while True:
        chunk = await reader.read(4096)
        if not chunk:
            break
    LOG.info("shell closed the bridge's stdin; stopping")
    stop.set()


def socket_status(path: Path) -> dict[str, Any]:
    """Describe the socket's ownership and mode (used by tests and --check)."""
    info = path.lstat()
    parent = path.parent.lstat()
    return {
        "socket": stat.S_ISSOCK(info.st_mode),
        "mode": stat.S_IMODE(info.st_mode),
        "directoryMode": stat.S_IMODE(parent.st_mode),
        "uid": info.st_uid,
    }
