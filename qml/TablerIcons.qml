pragma Singleton
import QtQuick

// The plugin bundles the subset of Tabler 3.48.0 (MIT) the shell ships, so it
// does not depend on the shell's private assets. Same family name: when the
// shell has already loaded its copy, Qt uses one of the identical faces.
QtObject {
    readonly property FontLoader outline: FontLoader {
        source: "assets/tabler/outline.ttf"
    }
    readonly property bool ready: outline.status === FontLoader.Ready
}
