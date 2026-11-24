// How the plugin owns the bridge and its socket. Replaces Cybex OS's
// t3-hermes-lifecycle.test.cjs, whose Hermes half checked the systemd unit
// and the loopback WebSocket the built-in used.
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { shellDir } = require("./shell.cjs");

const repo = path.resolve(__dirname, "../..");

function read(relative) {
    return fs.readFileSync(path.join(shellDir, relative), "utf8");
}

function blockAfter(source, marker) {
    const at = source.indexOf(marker);
    assert.notEqual(at, -1, `missing ${marker}`);
    const open = source.indexOf("{", at + marker.length - 1);
    let depth = 0;
    for (let i = open; i < source.length; i++) {
        if (source[i] === "{")
            depth++;
        else if (source[i] === "}" && --depth === 0)
            return source.slice(open + 1, i);
    }
    throw new Error(`unbalanced block after ${marker}`);
}

test("the link is wanted only while a Hermes widget exists", () => {
    const connection = read("HermesConnection.qml");
    assert.match(connection, /readonly property bool enabled: consumers > 0/);
    assert.match(connection, /function retain\(\) \{ consumers\+\+; \}/);
    assert.match(connection, /function release\(\) \{ consumers = Math\.max\(0, consumers - 1\); \}/);
    const widget = fs.readFileSync(path.join(repo, "Widget.qml"), "utf8");
    assert.match(widget, /Component\.onCompleted: \{[^}]*HermesConnection\.retain\(\)/);
    assert.match(widget, /Component\.onDestruction: HermesConnection\.release\(\)/);
    for (const file of fs.readdirSync(shellDir).filter(name => name.endsWith(".qml")))
        assert.doesNotMatch(read(file).replace(/\/\/.*$/gm, ""),
            /\b(Settings|Popouts|Activity|FocusModality|T3Theme)\./,
            `${file}: a plugin cannot read the shell's private singletons`);
});

test("the bridge runs only while wanted and follows the shell", () => {
    const connection = read("HermesConnection.qml");
    assert.match(connection,
        /readonly property bool bridgeWanted: enabled && !bridgeFatal && socketPath !== ""/);
    assert.match(blockAfter(connection, "onBridgeWantedChanged: {"),
        /if \(!bridgeWanted\) \{\s*bridgeRestart\.stop\(\);\s*bridgeProcess\.running = false;/);
    assert.match(blockAfter(connection, "Component.onDestruction: {"),
        /bridgeProcess\.running = false;/);
    // It stops with the shell even after a crash: stdin stays an open pipe.
    assert.match(connection, /Process \{\s*id: bridgeProcess\s*running: false\s*stdinEnabled: true/);
    assert.match(connection, /"--exit-with-stdin"/);
    assert.match(connection, /"--remote-only"/);
    assert.doesNotMatch(connection, /systemctl/, "a plugin cannot add a systemd unit");
});

test("the bridge listens on a private Unix socket, never on TCP", () => {
    const connection = read("HermesConnection.qml");
    assert.match(connection, /runtimeDir \+ "\/cybexos-hermes\/bridge\.sock"/);
    assert.match(connection, /"--socket", root\.socketPath/);
    assert.match(connection, /Socket \{\s*id: socket\s*path: root\.socketPath/);
    const code = connection.replace(/\/\/.*$/gm, "");
    assert.doesNotMatch(code, /9120|ws:\/\/|QtWebSockets|WebSocket \{/);
    assert.doesNotMatch(connection, /HERMES_MENUBAR_WS_URL/,
        "no environment override may point the client at a TCP endpoint");
    const bridge = fs.readFileSync(path.join(repo, "bridge/hermes_bridge.py"), "utf8");
    assert.doesNotMatch(bridge, /websockets\.serve|--listen|--port/);
});

test("existing conversations and sign-in carry over from the built-in", () => {
    const connection = read("HermesConnection.qml");
    assert.match(connection, /stateDir: homeDir \+ "\/\.local\/state\/hermes-menubar"/);
    assert.match(connection, /"--state", root\.stateDir \+ "\/conversations\.json"/);
    assert.match(connection, /"--remote-auth-state", root\.stateDir \+ "\/remote-webui-auth\.json"/);
    // The old unit's UMask=0077.
    assert.match(connection, /"umask 077; "/);
});

test("a missing or old Python is reported and not restarted in a loop", () => {
    const connection = read("HermesConnection.qml");
    assert.match(connection, /command -v python3 >\/dev\/null 2>&1 \|\| \{ echo 'MISSING python3'; exit 127; \}/);
    assert.match(connection, /sys\.version_info >= \(3, 11\)/);
    assert.match(connection, /root\.bridgeProblem = "Hermes needs python3 on PATH";/);
    const exited = blockAfter(connection, "onExited: (exitCode, exitStatus) => {");
    assert.match(exited, /if \(root\.bridgeFatal\) \{[\s\S]*?return;\s*\}/);
    // Otherwise like the old unit: 2 s, doubling to five minutes.
    assert.match(exited, /root\.bridgeRestartSecs = Math\.min\(300, root\.bridgeRestartSecs \* 2\);/);
    assert.match(exited, /Date\.now\(\) - root\.bridgeStartedAt > 60000\)\s*root\.bridgeRestartSecs = 2;/);
    assert.match(read("HermesChip.qml"), /if \(Hermes\.pythonMissing\)\s*return "needs Python";/);
});

test("the client resets its backoff only after the link has stayed up", () => {
    const connection = read("HermesConnection.qml");
    const opened = blockAfter(connection, "onConnectedChanged: {");
    assert.doesNotMatch(opened.split("} else if")[0], /retrySecs/,
        "a bridge that accepts and drops must not be retried every two seconds");
    assert.match(opened, /stableTimer\.generation = generation;\s*stableTimer\.restart\(\);/);
    assert.match(connection, /id: stableTimer\s*interval: 60000/);
    for (const fn of ["function disconnect()", "function scheduleRetry(emitDrop)"])
        assert.match(blockAfter(connection, fn), /stableTimer\.stop\(\);/, fn);
    assert.match(blockAfter(connection, "function reconnect()"), /retrySecs = 2;/,
        "an explicit reconnect still starts over");
    // ...and starts the bridge now rather than after a pending restart's backoff.
    assert.match(blockAfter(connection, "function reconnect()"),
        /bridgeRestart\.stop\(\);\s*if \(enabled && !bridgeProcess\.running\)\s*bridgeProcess\.running = true;/);
});

test("frames are one JSON object per line", () => {
    const connection = read("HermesConnection.qml");
    assert.match(blockAfter(connection, "function send(text)"),
        /socket\.write\(text \+ "\\n"\);\s*socket\.flush\(\);/);
    assert.match(connection, /parser: SplitParser \{/);
});
