import QtQuick

// A menubar pill, trimmed from Cybex OS Bar/BarChip.qml for the plugin bar
// API: hover fill, press feedback, a tooltip through the bar facade, and a
// click signal. The widget decides what a click opens.
Rectangle {
    id: root

    default property alias content: content.data

    // The plugin bar facade (Ui.PluginBarApi), for its tooltip.
    property var bar: null
    property bool held: false
    property string shape: "pill"
    readonly property bool inner: shape === "inner"
    property real pillHeight: inner ? Theme.chipInnerHeight : Theme.chipHeight
    property real hPadding: 7
    property real spacing: 5
    property real leftPadding: hPadding
    property real rightPadding: hPadding
    property color restFill: "transparent"
    property color hoverFill: Theme.barChipHover
    property color idleColor: Theme.barIcon
    property color hoverColor: Theme.barTextHi
    property bool pressFeedback: true
    property string tooltip: ""
    property int tooltipAlign: 0

    readonly property bool hovered: mouse.containsMouse
    readonly property color fg: held || hovered ? hoverColor : idleColor

    signal clicked()
    signal rightClicked()

    readonly property real naturalWidth: content.implicitWidth + leftPadding + rightPadding
    implicitHeight: pillHeight
    implicitWidth: naturalWidth
    radius: Theme.chipRadius
    color: held || hovered ? hoverFill : restFill
    scale: pressFeedback && mouse.pressed && !Theme.reducedMotion ? 0.96 : 1

    Behavior on scale {
        NumberAnimation {
            duration: Theme.pressDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.springCurve
        }
    }

    Behavior on color {
        ColorAnimation { duration: Theme.chipFadeDuration }
    }

    Behavior on implicitWidth {
        NumberAnimation {
            duration: Theme.expandDuration
            easing.type: Easing.BezierSpline
            easing.bezierCurve: Theme.springCurve
        }
    }

    Row {
        id: content
        anchors.verticalCenter: parent.verticalCenter
        x: root.leftPadding
        spacing: root.spacing
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        onEntered: {
            if (root.bar && root.tooltip !== "" && !root.held)
                root.bar.showTooltip(root, root.tooltip);
        }
        onExited: {
            if (root.bar)
                root.bar.hideTooltip(root);
        }
        onClicked: event => {
            if (root.bar)
                root.bar.hideTooltip(root);
            if (event.button === Qt.RightButton)
                root.rightClicked();
            else
                root.clicked();
        }
    }

    onTooltipChanged: {
        if (bar && mouse.containsMouse && tooltip !== "" && !held)
            bar.showTooltip(root, tooltip);
    }
}
