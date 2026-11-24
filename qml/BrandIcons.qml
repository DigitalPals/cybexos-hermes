pragma Singleton
import QtQuick
import Quickshell

// The provider marks the model picker shows, bundled with the plugin (see
// assets/brands/NOTICE.md). An allow-list keeps provider data from becoming
// an arbitrary asset path.
Singleton {
    id: root

    readonly property var names: ["claude", "github", "kimi", "openai"]

    function key(value) {
        return String(value ?? "").trim().toLowerCase();
    }

    function has(value) {
        return names.indexOf(key(value)) >= 0;
    }

    function source(value) {
        const name = key(value);
        return has(name) ? Qt.resolvedUrl("assets/brands/" + name + ".svg") : "";
    }

    function highlightSource(value) {
        const name = key(value);
        return has(name) ? Qt.resolvedUrl("assets/brands/" + name + "-white.svg") : "";
    }
}
