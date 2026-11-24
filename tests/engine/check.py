#!/usr/bin/env python3
"""Load the plugin in the real Cybex OS Quickshell host, headless.

Usage, from a Cybex OS checkout's development shell (it provides qs, sway,
grim and dbus-run-session):

    nix develop /path/to/CybexOS --command \\
        python3 tests/engine/check.py --cybexos /path/to/CybexOS [--shots DIR]

It validates the manifest with the shell's own user-plugins.py, installs a
copy of this package into a throwaway home, enables it, and runs a copy of the
shell's QML tree with tests/engine/shell.qml on a private headless sway (two
outputs). The check passes when a widget draws on every output, the bundled
bridge starts and its socket connects, the popover opens, and the session log
has no QML errors. Nothing outside the temporary directory is touched; the
checkout is only read.
"""

from __future__ import annotations

import argparse
from contextlib import ExitStack
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import socket
import tempfile
import threading
import time
import importlib.util

PLUGIN = Path(__file__).resolve().parents[2]
PLUGIN_ID = "digitalpals.hermes"
QML_ERRORS = re.compile(
    r"(?:Type|Reference|Range|Syntax)Error|Binding loop|is not a type|"
    r"Cannot assign|Failed to load configuration|module \".*\" is not installed|"
    r"Unable to assign|Could not prepare plugin code|QML .* failed")


def dbus_session() -> list[str]:
    """dbus-run-session, with the dev shell's config when /etc has none."""
    config = os.environ.get("CYBEXOS_DBUS_SESSION_CONFIG")
    return ["dbus-run-session", *(["--config-file", config] if config else []), "--"]


def live_group_members(pgid: int) -> list[int]:
    try:
        os.killpg(pgid, 0)
    except ProcessLookupError:
        return []
    members = []
    for stat_file in Path("/proc").glob("[0-9]*/stat"):
        try:
            state, _, group = stat_file.read_text().rsplit(")", 1)[1].split()[:3]
        except (OSError, ValueError):
            continue
        if int(group) == pgid and state != "Z":
            members.append(int(stat_file.parent.name))
    return members


def end_session(process: subprocess.Popen) -> None:
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    process.wait()
    deadline = time.monotonic() + 3
    while members := live_group_members(process.pid):
        if time.monotonic() > deadline:
            raise RuntimeError(f"session processes survived SIGKILL: {members}")
        time.sleep(0.05)


def load_fake_webui():
    """The fake Hermes WebUI from the bridge's remote-runtime test."""
    path = PLUGIN / "tests/python/hermes-remote-runtime.py"
    spec = importlib.util.spec_from_file_location("hermes_engine_fake_webui", path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


def sign_in(socket_path: Path, url: str, password: str, result: dict) -> None:
    """Sign in through the bridge socket, as the widget's form does."""
    deadline = time.monotonic() + 40
    while time.monotonic() < deadline:
        try:
            client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            client.settimeout(15)
            client.connect(str(socket_path))
            break
        except OSError:
            client.close()
            time.sleep(0.2)
    else:
        result["error"] = "bridge socket never appeared"
        return
    with client:
        frame = {"jsonrpc": "2.0", "id": "engine-login", "method": "remote.login",
                 "params": {"url": url, "password": password}}
        client.sendall(json.dumps(frame).encode() + b"\n")
        buffer = b""
        while True:
            chunk = client.recv(65536)
            if not chunk:
                result["error"] = "bridge closed the socket"
                return
            buffer += chunk
            while b"\n" in buffer:
                line, buffer = buffer.split(b"\n", 1)
                reply = json.loads(line)
                if reply.get("id") == "engine-login":
                    result["reply"] = reply
                    return


def copy_package(destination: Path) -> None:
    ignore = shutil.ignore_patterns(".git", "__pycache__", "*.pyc")
    shutil.copytree(PLUGIN, destination, ignore=ignore)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--cybexos", required=True, type=Path,
                        help="a Cybex OS checkout (read only)")
    parser.add_argument("--shots", type=Path, default=None,
                        help="save bar.png and popover.png here")
    parser.add_argument("--timeout", type=float, default=60)
    parser.add_argument("--signed-in", action="store_true",
                        help="sign in to a fake Hermes WebUI with two conversations")
    args = parser.parse_args()
    shell = args.cybexos.resolve() / "desktop/quickshell"
    helper = shell / "scripts/user-plugins.py"
    for tool in ("qs", "sway", "dbus-run-session"):
        if not shutil.which(tool):
            print(f"{tool} is required (run inside the Cybex OS dev shell)", file=sys.stderr)
            return 2

    # A short base: Quickshell's IPC socket and the bridge socket live under
    # XDG_RUNTIME_DIR and must fit the 108-byte Unix socket path limit.
    with tempfile.TemporaryDirectory(prefix="cxh-", dir="/tmp") as temporary, ExitStack() as stack:
        base = Path(temporary)
        env = dict(os.environ, HOME=str(base / "home"),
                   XDG_CONFIG_HOME=str(base / "config"), XDG_DATA_HOME=str(base / "data"),
                   XDG_STATE_HOME=str(base / "state"), XDG_RUNTIME_DIR=str(base / "run"),
                   QT_QPA_PLATFORM="wayland", QT_QUICK_BACKEND="software",
                   WLR_BACKENDS="headless", WLR_RENDERER="pixman",
                   WLR_LIBINPUT_NO_DEVICES="1", WLR_HEADLESS_OUTPUTS="2")
        for key in ("CYBEXOS_USER_CONFIG_ROOT", "CYBEXOS_PLUGIN_ROOT", "WAYLAND_DISPLAY",
                    "DISPLAY", "HERMES_WEBUI_ORIGIN"):
            env.pop(key, None)
        (base / "run").mkdir(mode=0o700)
        (base / "home").mkdir()
        packages = base / "data/cybexos/plugins"
        packages.mkdir(parents=True)
        copy_package(packages / PLUGIN_ID)

        def cli(*command: str) -> subprocess.CompletedProcess:
            return subprocess.run(["python3", str(helper), *command], env=env,
                                  text=True, capture_output=True, check=True)

        listing = json.loads(cli("list").stdout)
        item = next(p for p in listing["plugins"] if p["id"] == PLUGIN_ID)
        if item.get("error"):
            print(f"manifest rejected: {item['error']}", file=sys.stderr)
            return 1
        cli("enable", PLUGIN_ID, "--section", "right", "--width", "160")
        print(f"Manifest valid; {PLUGIN_ID} {item['version']} enabled")

        sway_config = base / "sway.conf"
        sway_config.write_text("output HEADLESS-1 mode 1280x720\noutput HEADLESS-2 mode 1280x720\n")
        sway_binary = base / "sway"
        shutil.copyfile(shutil.which("sway"), sway_binary)
        sway_binary.chmod(0o700)
        compositor_log = stack.enter_context((base / "sway.log").open("w+"))
        compositor = subprocess.Popen([*dbus_session(), str(sway_binary), "-c",
                                       str(sway_config)], env=env, stdout=compositor_log,
                                      stderr=subprocess.STDOUT, start_new_session=True)
        stack.callback(end_session, compositor)
        deadline = time.monotonic() + 10
        sockets: list[Path] = []
        while time.monotonic() < deadline and compositor.poll() is None:
            sockets = [p for p in (base / "run").glob("wayland-*") if p.is_socket()]
            if sockets:
                break
            time.sleep(0.05)
        if not sockets:
            compositor_log.seek(0)
            print("headless compositor did not start:\n" + compositor_log.read(), file=sys.stderr)
            return 2
        env["WAYLAND_DISPLAY"] = sockets[0].name

        runtime = base / "shell"
        shutil.copytree(shell, runtime)
        shutil.copy2(Path(__file__).with_name("shell.qml"), runtime / "shell.qml")
        shots = args.shots.resolve() if args.shots else None
        if shots:
            shots.mkdir(parents=True, exist_ok=True)
        run_env = dict(env, OMARCHY_PATH=str(runtime / "compat/omarchy"),
                       HERMES_ENGINE_SHOTS=str(shots or ""),
                       HERMES_ENGINE_SIGNED_IN="1" if args.signed_in else "")
        login: dict = {}
        if args.signed_in:
            fake = load_fake_webui()
            fake.FAKE.create_session("Plan the plugin split", [
                {"role": "user", "content": "Which widgets leave the shell?"},
                {"role": "assistant", "content": "Hermes, T3 Code, Model Usage, Fusebox, "
                 "Remote Server and GitHub become plugins."}])
            fake.FAKE.create_session("Release notes", [
                {"role": "user", "content": "Draft the notes for the next beta."}])
            server = stack.enter_context(fake.RunningServer())
            threading.Thread(target=sign_in, daemon=True, args=(
                base / "run/cybexos-hermes/bridge.sock", server.url,
                fake.FAKE.password, login)).start()
        process = subprocess.Popen([*dbus_session(), "qs", "--no-color", "-p",
                                    str(runtime)], env=run_env, stdout=subprocess.PIPE,
                                   stderr=subprocess.STDOUT, text=True, start_new_session=True)
        try:
            output, _ = process.communicate(timeout=args.timeout)
        except subprocess.TimeoutExpired:
            os.killpg(process.pid, signal.SIGTERM)
            output, _ = process.communicate(timeout=5)
            output += "\n[timed out]"
        finally:
            end_session(process)

        socket_dir = base / "run/cybexos-hermes"
        leftover = [p.name for p in socket_dir.iterdir()] if socket_dir.exists() else []
        # The bridge watches its stdin and stops with the shell.
        time.sleep(1)
        bridges = [pid for pid in os.listdir("/proc") if pid.isdigit()
                   and "hermes_bridge.py" in _cmdline(pid) and str(base) in _cmdline(pid)]

        plugin_lines = [line for line in output.splitlines()
                        if "hermes" in line.lower() or "digitalpals" in line or QML_ERRORS.search(line)]
        print("\n".join(plugin_lines[-60:]))
        errors = [line for line in output.splitlines() if QML_ERRORS.search(line)]
        passed = "HERMES_ENGINE pass" in output and not errors
        if errors:
            print("\nQML errors:\n" + "\n".join(errors[:40]), file=sys.stderr)
        if "HERMES_ENGINE pass" not in output:
            print("\nFull log tail:\n" + "\n".join(output.splitlines()[-80:]), file=sys.stderr)
        if bridges:
            print(f"bridge processes survived the session: {bridges}", file=sys.stderr)
            passed = False
        print(f"socket directory after the session: {leftover}")
        if args.signed_in:
            reply = login.get("reply", {})
            print(f"sign-in through the socket: {reply.get('result', {}).get('state') or login}")
            if reply.get("result", {}).get("state") != "connected":
                passed = False
        print("PASS" if passed else "FAIL")
        return 0 if passed else 1


def _cmdline(pid: str) -> str:
    try:
        return Path(f"/proc/{pid}/cmdline").read_bytes().replace(b"\0", b" ").decode(errors="replace")
    except OSError:
        return ""


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    raise SystemExit(main())
