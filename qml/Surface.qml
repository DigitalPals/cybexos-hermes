pragma ComponentBehavior: Bound
import QtQuick

// The popover's layout surface, trimmed from Cybex OS Popovers/Surface.qml.
// In the plugin the shared Ui.KeyboardPanel paints the card (menubar colour,
// border and corners), so this keeps only the padded column and the
// properties the Hermes popover reads.
FocusScope {
    id: root

    property int padding: Theme.panelPadding
    property alias spacing: column.spacing
    default property alias content: column.data

    property color surfaceColor: "transparent"
    property color surfaceBorderColor: "transparent"
    property real availableWidth: 0
    property real availableHeight: 0
    // A menu that hangs below the content (the model picker) without
    // growing the card.
    property real detachedOverflowHeight: 0
    property Item detachedOverflowItem: null

    function handleEscape(): bool {
        return false;
    }

    implicitWidth: availableWidth > 0 ? Math.min(Theme.scaled(408), availableWidth) : Theme.scaled(408)
    implicitHeight: column.implicitHeight + padding * 2

    Column {
        id: column
        x: root.padding
        y: root.padding
        width: Math.max(0, parent.width - root.padding * 2)
        spacing: Theme.scaled(10)
    }
}
