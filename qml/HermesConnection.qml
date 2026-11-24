pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// The bridge process and its private Unix socket. In Cybex OS the bridge was
// a systemd user unit on ws://127.0.0.1:9120; a plugin cannot add units or
// packages, so this singleton starts the bundled bridge itself while a Hermes
// widget exists and stops it when the last one goes (plugin disabled, or the
// shell reloading the plugin's code). Authentication, replay and the remote
// session live in the bridge; this layer owns one socket generation, the
// bridge's restart backoff and bounded reconnects.
Singleton {
    id: root

    // "connecting" | "connected" | "offline" | "disabled"
    property string state: "disabled"
    property string connectionError: ""
    // The next reconnect's delay. It doubles with every failed attempt and
    // starts over only once a link has stayed up (stableTimer) or the person
    // asks (reconnect), never merely because the socket opened.
    property int retrySecs: 2
    property int generation: 0

    // Widgets retain the connection while they exist. Every output has its
    // own widget; the bridge and socket are shared.
    property int consumers: 0
    readonly property bool enabled: consumers > 0
    function retain() { consumers++; }
    function release() { consumers = Math.max(0, consumers - 1); }

    readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || ""
    readonly property string homeDir: Quickshell.env("HOME") || ""
    readonly property string socketPath: runtimeDir !== ""
        ? runtimeDir + "/cybexos-hermes/bridge.sock" : ""
    // Same files as the built-in widget, so conversations and the saved
    // sign-in carry over.
    readonly property string stateDir: homeDir + "/.local/state/hermes-menubar"
    readonly property string bridgeScript: {
        const url = Qt.resolvedUrl("../bridge/hermes_bridge.py").toString();
        return decodeURIComponent(url.replace(/^file:\/\//, ""));
    }
    readonly property string endpoint: socketPath

    // Bridge supervision. A missing python3 or an unusable Python stops the
    // restarts: it cannot fix itself, and the widget says what is missing.
    property bool bridgeListening: false
    property string bridgeProblem: ""
    property bool bridgeFatal: false
    property int bridgeRestartSecs: 2
    property double bridgeStartedAt: 0
    property var bridgeLog: []
    readonly property bool bridgeWanted: enabled && !bridgeFatal && socketPath !== ""
    // Kept for the views that used to report a missing QtWebSockets module.
    readonly property bool websocketsMissing: false
    readonly property bool pythonMissing: bridgeFatal
    readonly property int retryInSecs: retryTimer.running
        ? Math.max(1, Math.ceil(retryTimer.interval / 1000)) : 0

    signal message(string text)
    signal opened()
    signal dropped()

    function friendlyError(value) {
        const text = typeof value === "string" ? value.trim() : "";
        if (text === "")
            return "Hermes bridge is unavailable";
        return text.length > 180 ? text.slice(0, 177) + "…" : text;
    }

    function connect() {
        if (!enabled) {
            disconnect();
            state = "disabled";
            return;
        }
        if (bridgeFatal) {
            state = "offline";
            connectionError = bridgeProblem;
            return;
        }
        if (socketPath === "") {
            state = "offline";
            connectionError = "XDG_RUNTIME_DIR is not set";
            return;
        }
        if (state === "connected" || state === "connecting")
            return;
        if (!bridgeListening && bridgeProcess.running) {
            // Not listening yet: its READY line connects.
            state = "offline";
            return;
        }
        generation++;
        retryTimer.stop();
        state = "connecting";
        socket.connected = false;
        connectTimeout.generation = generation;
        connectTimeout.restart();
        socket.connected = true;
    }

    function disconnect() {
        retryTimer.stop();
        connectTimeout.stop();
        stableTimer.stop();
        const wasLive = state === "connected" || state === "connecting";
        generation++;
        state = enabled ? "offline" : "disabled";
        socket.connected = false;
        if (wasLive)
            dropped();
    }

    function reconnect() {
        disconnect();
        retrySecs = 2;
        connectionError = "";
        // Asked again: a bridge that could not start gets another try.
        if (bridgeFatal) {
            bridgeFatal = false;
            bridgeProblem = "";
        }
        bridgeRestartSecs = 2;
        // Asked now: a restart still waiting out its backoff starts at once.
        bridgeRestart.stop();
        if (enabled && !bridgeProcess.running)
            bridgeProcess.running = true;
        if (enabled)
            connectDelay.restart();
    }

    function scheduleRetry(emitDrop) {
        connectTimeout.stop();
        stableTimer.stop();
        if (emitDrop === true)
            dropped();
        state = enabled ? "offline" : "disabled";
        socket.connected = false;
        if (!enabled)
            return;
        retryTimer.interval = retrySecs * 1000;
        retrySecs = Math.min(60, retrySecs * 2);
        retryTimer.restart();
    }

    function send(text) {
        if (state !== "connected")
            return false;
        socket.write(text + "\n");
        socket.flush();
        return true;
    }

    function noteBridgeLine(line) {
        const text = String(line || "").trim();
        if (text === "")
            return;
        const next = bridgeLog.concat([text]);
        bridgeLog = next.length > 12 ? next.slice(next.length - 12) : next;
    }

    // The most useful line of what the bridge wrote before it stopped.
    function bridgeExitReason() {
        for (let i = bridgeLog.length - 1; i >= 0; i--) {
            const line = bridgeLog[i];
            if (/^(SystemExit|[A-Za-z]*Error|cannot listen|another Hermes bridge|XDG_RUNTIME_DIR|MISSING|PYTHON)/.test(line)
                    || /Error:|error:/.test(line))
                return line.replace(/^[A-Za-z]*Error:\s*/, "");
        }
        return bridgeLog.length > 0 ? bridgeLog[bridgeLog.length - 1] : "";
    }

    onEnabledChanged: {
        if (enabled) {
            bridgeRestartSecs = 2;
            reconnect();
        } else {
            disconnect();
            bridgeRestart.stop();
        }
    }

    onBridgeWantedChanged: {
        if (!bridgeWanted) {
            bridgeRestart.stop();
            bridgeProcess.running = false;
        } else if (!bridgeProcess.running && !bridgeRestart.running) {
            bridgeProcess.running = true;
        }
    }

    // Started only while a widget exists. `sh` checks for python3 first so a
    // missing interpreter is a clear message rather than a silent failure;
    // umask 077 matches the old unit's UMask. stdin stays an open pipe the
    // bridge watches, so it stops with the shell even after a crash.
    Process {
        id: bridgeProcess
        running: false
        stdinEnabled: true
        command: ["sh", "-c",
            "umask 077; "
            + "command -v python3 >/dev/null 2>&1 || { echo 'MISSING python3'; exit 127; }; "
            + "python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 3)' "
            + "|| { echo \"PYTHON $(python3 -c 'import platform; print(platform.python_version())')\"; exit 126; }; "
            + "exec python3 -I -B \"$0\" \"$@\"",
            root.bridgeScript,
            "--remote-only", "--exit-with-stdin",
            "--socket", root.socketPath,
            "--state", root.stateDir + "/conversations.json",
            "--remote-auth-state", root.stateDir + "/remote-webui-auth.json"]

        stdout: SplitParser {
            onRead: line => {
                if (line.startsWith("READY ")) {
                    root.bridgeListening = true;
                    root.bridgeProblem = "";
                    root.retrySecs = 2;
                    retryTimer.stop();
                    connectDelay.restart();
                    return;
                }
                if (line.startsWith("MISSING ")) {
                    root.bridgeFatal = true;
                    root.bridgeProblem = "Hermes needs python3 on PATH";
                    return;
                }
                if (line.startsWith("PYTHON ")) {
                    root.bridgeFatal = true;
                    root.bridgeProblem = "Hermes needs Python 3.11 or newer (found "
                        + line.slice(7).trim() + ")";
                    return;
                }
                root.noteBridgeLine(line);
            }
        }
        stderr: SplitParser {
            onRead: line => root.noteBridgeLine(line)
        }

        onStarted: {
            root.bridgeStartedAt = Date.now();
            root.bridgeLog = [];
        }

        onExited: (exitCode, exitStatus) => {
            root.bridgeListening = false;
            if (root.state === "connected" || root.state === "connecting")
                root.scheduleRetry(true);
            if (root.bridgeFatal) {
                root.connectionError = root.bridgeProblem;
                root.state = root.enabled ? "offline" : "disabled";
                console.warn("hermes: " + root.bridgeProblem);
                return;
            }
            if (!root.bridgeWanted)
                return;
            const reason = root.bridgeExitReason();
            root.bridgeProblem = reason !== ""
                ? "Hermes bridge stopped: " + reason
                : "Hermes bridge stopped (exit " + exitCode + ")";
            root.connectionError = root.friendlyError(root.bridgeProblem);
            console.warn("hermes: " + root.bridgeProblem);
            // Like the old unit: restart after 2 s at first, stretching to
            // five minutes while it keeps failing. A bridge that ran for a
            // minute starts the ladder over.
            if (Date.now() - root.bridgeStartedAt > 60000)
                root.bridgeRestartSecs = 2;
            bridgeRestart.interval = root.bridgeRestartSecs * 1000;
            root.bridgeRestartSecs = Math.min(300, root.bridgeRestartSecs * 2);
            bridgeRestart.restart();
        }
    }

    Timer {
        id: bridgeRestart
        onTriggered: {
            if (root.bridgeWanted && !bridgeProcess.running)
                bridgeProcess.running = true;
        }
    }

    Socket {
        id: socket
        path: root.socketPath
        connected: false

        parser: SplitParser {
            onRead: line => {
                if (root.state === "connected")
                    root.message(line);
            }
        }

        onConnectedChanged: {
            const generation = root.generation;
            if (connected) {
                if (root.state !== "connecting")
                    return;
                connectTimeout.stop();
                root.connectionError = "";
                root.state = "connected";
                stableTimer.generation = generation;
                stableTimer.restart();
                root.opened();
            } else if (root.state === "connected" || root.state === "connecting") {
                root.scheduleRetry(true);
            }
        }

        onError: error => {
            if (root.state !== "connected" && root.state !== "connecting")
                return;
            // 0 refused, 1 closed by peer, 2 not found.
            if (!root.bridgeProcess_running())
                root.connectionError = root.bridgeProblem !== ""
                    ? root.friendlyError(root.bridgeProblem) : "Hermes bridge is not running";
            else if (error === 2 || error === 0)
                root.connectionError = "Hermes bridge is starting…";
            root.scheduleRetry(true);
        }
    }

    function bridgeProcess_running() {
        return bridgeProcess.running;
    }

    Timer {
        id: connectDelay
        interval: 1
        onTriggered: root.connect()
    }

    Timer {
        id: retryTimer
        onTriggered: root.connect()
    }

    Timer {
        id: stableTimer
        interval: 60000
        property int generation: -1
        onTriggered: {
            if (generation === root.generation && root.state === "connected")
                root.retrySecs = 2;
        }
    }

    Timer {
        id: connectTimeout
        interval: 10000
        property int generation: -1
        onTriggered: {
            if (generation !== root.generation || root.state !== "connecting")
                return;
            root.connectionError = "Hermes bridge connection timed out";
            root.scheduleRetry(true);
        }
    }

    Component.onDestruction: {
        socket.connected = false;
        bridgeProcess.running = false;
    }
}
