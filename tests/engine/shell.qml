import QtQuick
import Quickshell
import Quickshell.Io
import "Common"
import "Bar"

// Engine check for the Hermes plugin, run by tests/engine/check.py inside a
// copy of the Cybex OS shell tree. It hosts the installed plugin through the
// shell's own UserWidgets/UserPlugins on a minimal bar, waits for the bundled
// bridge to start and the socket to connect, opens the popover, and takes a
// screenshot of each state.
ShellRoot {
    id: root
    property int attempts: 0
    property int stage: 0
    property bool finished: false
    property string shots: Quickshell.env("HERMES_ENGINE_SHOTS") || ""
    readonly property bool signedIn: Quickshell.env("HERMES_ENGINE_SIGNED_IN") === "1"

    function done(ok, detail) {
        if (finished)
            return;
        finished = true;
        console.warn("HERMES_ENGINE " + (ok ? "pass " : "fail ") + detail);
        Quickshell.execDetached(["bash", "-c",
            "sleep 0.3; kill -TERM -- \"$1\"", "bash", String(Quickshell.processId)]);
    }

    function hosts() {
        return UserPlugins.widgetHosts.filter(h => h.descriptor.id === "digitalpals.hermes"
            && h.ready && h.widget);
    }

    function shoot(name) {
        if (shots === "")
            return;
        Quickshell.execDetached(["grim", shots + "/" + name + ".png"]);
    }

    Variants {
        model: Quickshell.screens
        PanelWindow {
            id: screenBar
            required property var modelData
            screen: modelData
            anchors { top: true; left: true; right: true }
            implicitHeight: 36
            color: "#201e1b"
            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                UserWidgets { section: "right"; screenName: screenBar.modelData.name; availableWidth: 640 }
            }
        }
    }

    Timer {
        interval: 200
        repeat: true
        running: !root.finished
        onTriggered: {
            if (++root.attempts > 200) {
                const h = root.hosts();
                root.done(false, "timeout at stage " + root.stage
                    + " hosts=" + h.length
                    + " state=" + (h.length ? h[0].widget.connectionState : "-")
                    + " error=" + (h.length ? h[0].widget.connectionError : "-")
                    + " pluginError=" + UserPlugins.error
                    + " hostErrors=" + JSON.stringify(UserPlugins.widgetHosts.map(x => x.error)));
                return;
            }
            const all = root.hosts();
            if (all.length === 0)
                return;
            const widget = all[0].widget;
            if (root.stage === 0) {
                // One widget per output, sharing one bridge.
                if (all.length !== Quickshell.screens.length)
                    return;
                if (widget.width <= 0 || widget.height <= 0) {
                    root.done(false, "widget has no size");
                    return;
                }
                root.stage = 1;
            } else if (root.stage === 1) {
                if (widget.connectionState !== "connected" || !widget.bridgeReady)
                    return;
                // check.py signs in through the socket; wait for the chip.
                if (root.signedIn && /sign in|checking|starting/.test(widget.chipLabel))
                    return;
                console.warn("HERMES_ENGINE chip label: " + widget.chipLabel);
                root.shoot("bar");
                widget.open();
                root.stage = 2;
            } else if (root.stage === 2) {
                if (!widget.popoverShown)
                    return;
                root.stage = 3;
                root.attempts = Math.min(root.attempts, 180);
                settle.start();
            }
        }
    }

    // Let the popover lay out and the bridge answer its first probes.
    Timer {
        id: settle
        interval: 2500
        onTriggered: {
            root.shoot("popover");
            const widget = root.hosts()[0].widget;
            const label = widget.chipLabel;
            if (widget.connectionState !== "connected") {
                root.done(false, "connection dropped: " + widget.connectionError);
                return;
            }
            root.done(true, "screens=" + Quickshell.screens.length + " label=" + label);
        }
    }
}
